import Foundation
import Testing
@testable import OrphneOpenUI

// TONAL: a lane with notes (a bass, a lead) can take a key and a scale from
// its Lane statement, and has three faders of its own: transpose, octave and glide. A program never edits a note.

/// The demo canvas with a bass lane that has notes, and the written word m9 over it.
@MainActor
private func tonalCanvas() -> CanvasDescription {
    var canvas = ToyInstrument.demoCanvas
    canvas.lanes.append(.init(name: "bass", family: "bass", tonal: .init(key: "C", scale: "pentMin", lowOctave: 2, octaves: 2)))
    canvas.marks.append(SummonRequest(id: "m9", word: "", span: BeatSpan(from: 5, to: 6), lane: "bass").mark)
    return canvas
}

private let tonalProgram = """
    root = Patch([hats, kick, bass], [], [], [], [])
    hats = Lane("hat", "free", 0)
    kick = Lane("kick", "free", 0)
    bass = Lane("bass", "free", 0)
    """

@MainActor @Suite struct TonalGateTests {
    let gate = Gate()

    func check(_ patch: String) -> GateResult {
        let canvas = tonalCanvas()
        let targets = Dictionary(uniqueKeysWithValues: canvas.lanes.map { ($0.name, ToyEngine.targets(family: $0.family)) })
        return gate.check(patch, base: tonalProgram, canvas: Gate.Canvas(description: canvas, targets: targets))
    }

    @Test func aKeyAndAScaleAreForALaneWithNotes() {
        #expect(check(#"bass = Lane("bass", "free", 0, 0, "C", "minor")"#).passed)
        #expect(check(#"bass = Lane("bass", "free", 0, 0, "Eb")"#).passed, "a key alone")
        let onKick = check(#"kick = Lane("kick", "free", 0, 0, "C", "minor")"#)
        #expect(onKick.failedStep == .values)
        #expect(onKick.messages == ["kick: \"kick\" has no notes: a key or a scale means nothing on it [tonal]"])
        // A scale the library does not have never reaches the values: the compiler names the choices.
        let bogus = check(#"bass = Lane("bass", "free", 0, 0, "C", "lydian")"#)
        #expect(!bogus.passed)
        #expect(bogus.messages.joined().contains("\"pentMin\""), "\(bogus.messages)")
        let badKey = check(#"bass = Lane("bass", "free", 0, 0, "H")"#)
        #expect(!badKey.passed)
    }

    @Test func aSwitchFlipsTheScaleWithNoModelCall() throws {
        let canvas = tonalCanvas()
        let toy = ToyInstrument(canvas: canvas, strokes: ToyInstrument.demoStrokes)
        let store = try ProgramStore(program: tonalProgram, api: toy, section: UUID())
        let result = store.submit("""
            $minor = true
            bass = Lane("bass", "free", 0, 0, "C", $minor ? "minor" : "major")
            mode = Toggle("Minor", $minor)
            root = Patch([hats, kick, bass], [], [], [], [mode])
            """, author: .onDevice)
        #expect(result.passed, "\(result.messages)")
        #expect(store.config.lanes.first { $0.name == "bass" }?.scale == .minor)
        #expect(store.config.lanes.first { $0.name == "bass" }?.key == .c)
        #expect(store.config.lanes.first { $0.name == "hat" }?.scale == nil, "another lane has none")
        // The flip is a value: the same program text, recompiled, with nothing written by anyone.
        let text = store.program
        #expect(store.setValue(.bool(false), for: "$minor"))
        store.applyPendingMove()
        #expect(store.program == text)
        #expect(store.config.lanes.first { $0.name == "bass" }?.scale == .major)
        // A config saved before lanes had a key decodes, and one without a key saves no key.
        let plain = FreehandConfig.Lane(id: "hats", name: "hat")
        let json = String(decoding: try JSONEncoder().encode(plain), as: UTF8.self)
        #expect(!json.contains("key") && !json.contains("scale"))
        #expect(try JSONDecoder().decode(FreehandConfig.Lane.self, from: Data(json.utf8)) == plain)
    }

    @Test func theTonalFadersAreForALaneWithNotes() {
        func fader(_ target: String, on lane: String?) -> GateResult {
            check("""
                $v = 0
                f = Fader("F", "\(target)", $v\(lane.map { ", \($0)" } ?? ""))
                root = Patch([hats, kick, bass], [], [], [], [f])
                """)
        }
        for target in ["transpose", "octave", "glide"] {
            #expect(fader(target, on: "bass").passed, "\(target) on the bass")
            let onHat = fader(target, on: "hats")
            #expect(onHat.codes == ["target"], "\(target) on the hats: \(onHat.messages)")
            #expect(fader(target, on: nil).passed, "\(target) with no lane moves every lane with notes")
        }
        #expect(fader("transpose", on: "hats").messages == ["f: \"transpose\" does not apply to \"hat\": it has no notes [target]"])
        // With no lane that has notes there is nothing for it to move.
        let drums = gate.check("""
            $v = 0
            f = Fader("F", "transpose", $v)
            root = Patch([hats, kick], [indigo], [], [], [f])
            """, base: Programs.a, canvas: demoCanvas)
        #expect(drums.codes == ["target"], "\(drums.messages)")
    }

    @Test func aTransposeFaderLandsOnWholeSteps() throws {
        let toy = ToyInstrument(canvas: tonalCanvas(), strokes: ToyInstrument.demoStrokes)
        let store = try ProgramStore(program: tonalProgram, api: toy, section: UUID())
        #expect(store.submit("""
            $up = 0
            $slide = 0
            f = Fader("Up", "transpose", $up, bass)
            g = Fader("Glide", "glide", $slide, bass)
            root = Patch([hats, kick, bass], [], [], [], [f, g])
            """, author: .onDevice).passed)
        #expect(ControlRange.of(.transpose) == -12...12)
        #expect(ControlRange.of(.octave) == -2...2)
        #expect(ControlRange.of(.glide) == 0...1)
        store.setValue(.number(2.4), for: "$up")
        #expect(store.value(of: "$up") == .number(2), "whole semitones")
        store.setValue(.number(-40), for: "$up")
        #expect(store.value(of: "$up") == .number(-12), "held within its travel")
        store.setValue(.number(0.3), for: "$slide")
        #expect(store.value(of: "$slide") == .number(0.3), "a glide is not stepped")
    }
}

@MainActor @Suite struct TonalSummonTests {
    /// The bass lane's own tonal controls, as an instrument with a bass reports them.
    static let own: [CanvasControl] = [
        CanvasControl(.transpose, lane: "bass", value: 0), CanvasControl(.octave, lane: "bass", value: 0),
        CanvasControl(.glide, lane: "bass", value: 0.25),
    ]

    func make() throws -> (pipeline: MarkPipeline, store: ProgramStore) {
        let toy = ToyInstrument(canvas: tonalCanvas(), strokes: ToyInstrument.demoStrokes)
        let api = CanvasToy(toy, own: Self.own)
        let store = try ProgramStore(program: tonalProgram, api: api, section: UUID())
        return (MarkPipeline(store: store, api: api, emit: { _ in }), store)
    }

    func request(_ written: String, lane: String?) -> SummonRequest {
        let read = SummonLexicon.read(phrase: written)!
        return SummonRequest(id: "m9", word: read.word, value: read.value, span: BeatSpan(from: 5, to: 6), lane: lane)
    }

    @Test func theWordsAreInTheTable() {
        func main(_ word: String) -> ControlTarget? { SummonLexicon.match(word).map(SummonLexicon.main) }
        #expect(main("transpose") == .transpose)
        #expect(main("octave") == .octave)
        #expect(main("pitch") == .transpose)
        #expect(main("glide") == .glide)
        #expect(main("slide") == .glide)
        #expect(main("Transposed") == .transpose)
        #expect(SummonLexicon.label(for: .transpose) == "Transpose")
        #expect(SummonLexicon.resting(.transpose) == 0 && SummonLexicon.resting(.octave) == 0 && SummonLexicon.resting(.glide) == 0)
    }

    @Test func aNumberOnACountedControlIsItsSteps() {
        func value(_ written: String, _ target: ControlTarget) -> (Double, Bool)? {
            SummonLexicon.read(phrase: written)?.value.map { let r = $0.resolved(for: target); return (r.value, r.clamped) }
        }
        #expect(value("transpose 2", .transpose)! == (2, false))
        #expect(value("transpose -2", .transpose)! == (-2, false))
        #expect(value("transpose \u{2212}5", .transpose)! == (-5, false), "a real minus sign")
        #expect(value("transpose 7", .transpose)! == (7, false))
        #expect(value("transpose 19", .transpose)! == (12, true))
        #expect(value("octave 1", .octave)! == (1, false))
        #expect(value("octave -1", .octave)! == (-1, false))
        #expect(value("octave 5", .octave)! == (2, true))
        #expect(value("glide 25", .glide)! == (0.25, false), "a glide is a percentage, as every other fader")
        #expect(SummonValue.percentText(2, of: .transpose) == "+2")
        #expect(SummonValue.percentText(-1, of: .octave) == "-1")
        #expect(SummonValue.percentText(0, of: .transpose) == "0")
        // A minus sign changes nothing for a percentage, and a hyphen inside a phrase is not a sign of a later number.
        #expect(SummonLexicon.read(phrase: "reverb -55")?.value?.resolved(for: .room).value == 0.55)
        #expect(SummonLexicon.read(phrase: "re-verb 55")?.value?.isNegative != true)
    }

    @Test func transpose2OnTheBassIsOneStep() async throws {
        let (pipeline, store) = try make()
        let before = store.program
        #expect(await pipeline.summon(request("transpose 2", lane: "bass")) == .onDevice(reason: nil))
        #expect(store.program.contains("""
            $transpose9 = 2
            $octave9 = 0
            p9 = Panel(["m9"], "transpose", [Fader("Transpose", "transpose", $transpose9, bass), Fader("Octave", "octave", $octave9, bass)])
            """), "\(store.program)")
        #expect(store.config.controls.map(\.kind) == [.fader(target: .transpose, lane: "bass"), .fader(target: .octave, lane: "bass")])
        #expect(store.config.controls.map(\.value) == [2, 0])
        let patch = try #require(pipeline.lastSummon)
        #expect(patch.summary == "\"transpose 2\" → Transpose +2 on bass · with Octave")
        #expect(patch.set == .init(target: .transpose, variable: "$transpose9", value: 2, from: 0, clamped: false, written: "2"))
        #expect(store.undo())
        #expect(store.program == before)
    }

    @Test func octaveAndGlide() async throws {
        let (down, downStore) = try make()
        #expect(await down.summon(request("octave -1", lane: "bass")) == .onDevice(reason: nil))
        #expect(downStore.value(of: "$octave9") == .number(-1))
        #expect(down.lastSummon?.summary == "\"octave -1\" → Octave -1 on bass · with Transpose")
        #expect(downStore.config.controls.first?.kind == .fader(target: .octave, lane: "bass"), "the word's own control is first")

        let (glide, glideStore) = try make()
        #expect(await glide.summon(request("glide", lane: "bass")) == .onDevice(reason: nil))
        #expect(glideStore.value(of: "$glide9") == .number(0.25), "it starts where the lane's glide stands")
        #expect(glideStore.config.controls.map(\.kind) == [.fader(target: .glide, lane: "bass")])
    }

    @Test func theWordsSummonNothingOnALaneWithoutNotes() async throws {
        let (pipeline, store) = try make()
        let before = store.program
        for written in ["transpose 2", "octave", "glide"] {
            let outcome = await pipeline.summon(request(written, lane: "hat"))
            #expect(outcome != .onDevice(reason: nil), "\(written) on the hats: \(outcome)")
            #expect(store.program == before, "\(written)")
        }
    }
}

// MARKS ON A LEAD'S LINE: a lead's marks are held lines, so a wave over one is a vibrato (its speed a fader of the
// lane's), and a circle and a line read along the line.

/// The tonal canvas with a lead as well, and a wave (m10) and a circle (m11) drawn over its line.
@MainActor
private func leadCanvas() -> CanvasDescription {
    var canvas = tonalCanvas()
    canvas.lanes.append(.init(name: "lead", family: "lead", tonal: .init(key: "C", scale: "pentMin", lowOctave: 4, octaves: 2)))
    canvas.marks.append(.init(id: "m10", kind: .wave, span: BeatSpan(from: 2, to: 4), lanes: ["lead"]))
    canvas.marks.append(.init(id: "m11", kind: .circle, span: BeatSpan(from: 1, to: 1.5), lanes: ["lead"]))
    canvas.marks.append(.init(id: "m12", kind: .wave, span: BeatSpan(from: 2, to: 4), lanes: ["bass"]))
    canvas.marks.append(SummonRequest(id: "m13", word: "", span: BeatSpan(from: 5, to: 6), lane: "lead").mark)
    return canvas
}

private let leadProgram = """
    root = Patch([hats, kick, bass, lead], [], [], [], [])
    hats = Lane("hat", "free", 0)
    kick = Lane("kick", "free", 0)
    bass = Lane("bass", "free", 0)
    lead = Lane("lead", "free", 0)
    """

@MainActor @Suite struct LeadMarkTests {
    let gate = Gate()

    func mark(_ id: String) -> CanvasDescription.DrawnMark { leadCanvas().marks.first { $0.id == id }! }

    func check(_ patch: String) -> GateResult {
        let canvas = leadCanvas()
        let targets = Dictionary(uniqueKeysWithValues: canvas.lanes.map { ($0.name, ToyEngine.targets(family: $0.family)) })
        return gate.check(patch, base: leadProgram, canvas: Gate.Canvas(description: canvas, targets: targets))
    }

    /// A circle has no reading of its own (Dec 16), over a lead's line as anywhere.
    @Test func aCircleOverALeadsLineHasNoReading() throws {
        let circle = MarkRequest(mark: mark("m11"), geometry: .circle(dashes: []), confidence: 0.9)
        #expect(W0Templates.patch(for: circle, program: leadProgram, canvas: leadCanvas()) == nil)
    }

    @Test func aVibratoAndItsRateAreForALeadOnly() {
        func feel(on lane: String, mark: String = "m10") -> GateResult {
            check("""
                $v = 0.4
                r1 = Feel(["\(mark)"], "vibrato", \(lane), 2, 4, "vibrato", $v)
                root = Patch([hats, kick, bass, lead], [], [], [r1], [])
                """)
        }
        #expect(feel(on: "lead").passed)
        // The bass has notes, but they are hits: no line to wave.
        #expect(feel(on: "bass", mark: "m12").messages == ["r1: \"vibrato\" does not apply to \"bass\": only a lead's line has a pitch to wave [tonal]"])
        #expect(feel(on: "hats").codes.contains("tonal"))
        func rate(on lane: String?) -> GateResult {
            check("""
                $r = 3
                f = Fader("Rate", "vibratoRate", $r\(lane.map { ", \($0)" } ?? ""))
                root = Patch([hats, kick, bass, lead], [], [], [], [f])
                """)
        }
        #expect(rate(on: "lead").passed)
        #expect(rate(on: nil).passed)
        #expect(rate(on: "bass").codes == ["target"], "\(rate(on: "bass").messages)")
        #expect(rate(on: "hats").codes == ["target"])
        #expect(ControlRange.of(.vibratoRate) == 1...8)
    }

    /// The wave brings its rate with it: a fader pinned over the wave, starting at the waves drawn, whole waves a
    /// beat. It is the reading's own: scribbling the wave out takes it and both variables away.
}
