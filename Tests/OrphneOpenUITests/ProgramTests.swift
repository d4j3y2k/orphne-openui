import Foundation
import Testing
@testable import OrphneOpenUI

// The example programs A, B and C pass the gate and compile to golden configs.

@Suite struct ProgramTests {
    @Test(arguments: [("program-a", Programs.a), ("program-b", Programs.b), ("program-c", Programs.c), ("program-roll", Programs.roll)])
    func programPassesAndCompilesToItsGoldenConfig(name: String, program: String) throws {
        let result = Gate().check(program, base: nil, canvas: demoCanvas)
        #expect(result.passed, "\(result.messages)")
        let config = try #require(result.config)
        if let committed = try Golden.committed(name, rewriteWith: config) {
            #expect(try Golden.json(config) == committed)
            // And the committed JSON decodes back to the same config.
            #expect(try JSONDecoder().decode(FreehandConfig.self, from: Data(committed.utf8)) == config)
        }
    }

    /// One program text, two golden configs: the Build fader at rest and fully up. Nothing but `$build` differs
    /// between them, and no model is involved in getting from one to the other.
    @Test(arguments: [("program-build", 0.0), ("program-build-full", 1.0)])
    func theBuildPatchCompilesToItsGoldenConfigAtEachEndOfTheFader(name: String, build: Double) throws {
        let result = Gate().check(Programs.build, base: nil, state: ["$build": .number(build)], canvas: demoCanvas)
        #expect(result.passed, "\(result.messages)")
        let config = try #require(result.config)
        if let committed = try Golden.committed(name, rewriteWith: config) {
            #expect(try Golden.json(config) == committed)
        }
    }

    @Test func oneVariableDrivesThreeThingsOnTwoLanes() throws {
        func config(_ build: Double) throws -> FreehandConfig {
            try #require(Gate().check(Programs.build, base: nil, state: ["$build": .number(build)], canvas: demoCanvas).config)
        }
        let rest = try config(0), half = try config(0.5), full = try config(1)
        // The fader itself: a high-pass filter on the hats, over the span of the line.
        #expect(rest.controls == [.init(id: "build", label: "Build", kind: .fader(target: .hpf, lane: "hat"), value: 0,
                                        span: BeatSpan(from: 6, to: 8), variable: "$build")])
        #expect(full.controls.first?.value == 1)
        // The roll on the hats: @Round(1 + 3 * $build).
        #expect([rest, half, full].map { $0.ops.last?.action } == [.stutter(rate: 1), .stutter(rate: 3), .stutter(rate: 4)])
        // The kick, the other way: 1 - 0.8 * $build.
        func duck(_ config: FreehandConfig) -> Double? {
            if case .ramp(.level, 1, let end)? = config.ops.first?.action { end } else { nil }
        }
        #expect(rest.ops.first?.lane == "kick")
        #expect(duck(rest) == 1)
        #expect(abs((duck(half) ?? 0) - 0.6) < 1e-9 && abs((duck(full) ?? 0) - 0.2) < 1e-9)
        // And a ternary on the same variable rewires an ink.
        #expect([rest, half, full].map { $0.inks[0].target } == [.open, .open, .drive])
        // At rest the fader changes nothing a reading does: rate 1 is as drawn, and the kick stays at full level.
        #expect(rest.lanes == full.lanes)
    }

    @Test func programAIsTwoFreeLanesAndOneEffectInk() throws {
        let config = try #require(Gate().check(Programs.a, base: nil, canvas: demoCanvas).config)
        #expect(config.lanes == [
            .init(id: "hats", name: "hat", grid: .free, snap: 0, swingMs: 0),
            .init(id: "kick", name: "kick", grid: .free, snap: 0, swingMs: 0),
        ])
        #expect(config.inks.map(\.target) == [.open])
        #expect(config.inks.map(\.hold) == [.step])
        #expect(config.ops.isEmpty && config.controls.isEmpty && config.slices.isEmpty)
    }

    @Test func programCsControlsCarryTheirVariableSpanAndValue() throws {
        let config = try #require(Gate().check(Programs.c, base: nil, canvas: demoCanvas).config)
        #expect(config.controls == [
            .init(id: "swingBar2", label: "Swing bar 2", kind: .fader(target: .swing, lane: "hat"), value: 30,
                  span: BeatSpan(from: 4, to: 8), variable: "$swing"),
            .init(id: "lazy", label: "Quiet hits later", kind: .fader(target: .late, lane: nil), value: 0.5, span: nil, variable: "$late"),
        ])
    }

    /// The performer's values are kept beside the program: the same text compiles with them, held in range.
    @Test func performerStateOverridesTheDeclaredDefaults() throws {
        let gate = Gate()
        let moved = try #require(gate.check(Programs.c, base: nil, state: ["$swing": .number(55), "$late": .number(7)], canvas: demoCanvas).config)
        #expect(moved.controls.map(\.value) == [55, 1])
        // A value of the wrong type, or for a variable the program no longer has, is ignored.
        let stale = try #require(gate.check(Programs.c, base: nil, state: ["$swing": .bool(true), "$gone": .number(3)], canvas: demoCanvas).config)
        #expect(stale.controls.map(\.value) == [30, 0.5])
    }

    @Test func aReadingCompilesToAnOperation() throws {
        let config = try #require(Gate().check(Programs.roll, base: nil, canvas: demoCanvas).config)
        #expect(config.ops == [
            FreehandOp(id: "r7", marks: ["m7"], says: "roll the last beat", lane: "hat", span: BeatSpan(from: 7, to: 8),
                       action: .stutter(rate: 3), variable: "$roll"),
        ])
    }

    /// The prompt's two examples are checked by the gate, so the prompt never teaches something it rejects.
    @Test func thePromptExamplesPassTheGate() throws {
        let options = try JSONSerialization.jsonObject(with: Data(contentsOf: PackagePaths.promptFolder.appendingPathComponent("prompt-options.json")))
        let examples = try #require((options as? [String: Any])?["examples"] as? [[String]])
        #expect(examples.count == 4)
        // The first line of each example is its caption.
        let whole = examples[0].dropFirst().joined(separator: "\n")
        let gate = Gate()
        #expect(ProgramText.statements(in: whole) == ProgramText.statements(in: Programs.roll))
        let first = gate.check(whole, base: nil, canvas: demoCanvas)
        #expect(first.passed, "\(first.messages)")
        // Each later example is a patch to the program before it.
        let second = gate.check(examples[1].dropFirst().joined(separator: "\n"), base: first.program, canvas: demoCanvas)
        #expect(second.passed, "\(second.messages)")
        #expect(second.config?.ops.map(\.id) == ["r7", "r3"])
        let third = gate.check(examples[2].dropFirst().joined(separator: "\n"), base: second.program, canvas: demoCanvas)
        #expect(third.passed, "\(third.messages)")
        #expect(third.config?.ops.map(\.id) == ["r7", "r3", "r4"])
        #expect(third.config?.controls.map(\.id) == ["build"])
        // The prompt says a new control starts where it changes nothing: the Build example obeys it.
        #expect(third.config?.ops.last?.action == .ramp(target: .level, start: 1, end: 1))
        // The word example: its mark is a word written over the hats, and its panel is what `SummonRules` asks for.
        var canvas = demoCanvas
        let word = SummonRequest(id: "m9", word: "dreamy", span: BeatSpan(from: 5, to: 6), lane: "hat")
        canvas.description.marks.append(word.mark)
        let text = examples[3].dropFirst().joined(separator: "\n")
        let fourth = gate.check(text, base: third.program, canvas: canvas)
        #expect(fourth.passed, "\(fourth.messages)")
        #expect(fourth.config?.panels.map(\.controls) == [["wash9", "tail9", "long9", "p9.4"]])
        #expect(fourth.config?.controls.filter { $0.panel == "p9" }.map(\.value) == [0.6, 0.56, 0.7, 0.7])
        #expect(SummonRules.issues(in: ProgramText.statements(in: text), request: word, panel: "p9", suffix: "9",
                                   program: ProgramText.statements(in: third.program ?? "")).isEmpty)
    }
}
