import Foundation
import Testing
@testable import OrphneOpenUI

// A drag is a tick every few milliseconds on the main actor. The program passed the whole gate when it went
// live; a move changes values only, so it is worked out the cheapest way that gives the same config
// (`ProgramStore.MovePath`). These tests hold each way to the gate's own answer.

@Suite(.serialized) struct DragPathTests {
    /// The 59-statement program of the gate's timing test, live on a toy.
    @MainActor static func big() throws -> (store: ProgramStore, toy: ToyInstrument) {
        let toy = ToyInstrument(canvas: GatePerformanceTests.canvas.description, strokes: ToyInstrument.demoStrokes)
        return (try ProgramStore(program: GatePerformanceTests.base, api: toy, section: UUID()), toy)
    }

    /// The Build line of `LineReadingTests`: one fader, and a ramp and a roll that compute with it.
    @MainActor static func build() async throws -> (store: ProgramStore, toy: ToyInstrument, log: EventLog, pipeline: MarkPipeline) {
        let toy = ToyInstrument(canvas: LineReadingTests.canvas(LineReadingTests.build).description, strokes: ToyInstrument.demoStrokes)
        let store = try ProgramStore(program: Programs.a, api: toy, section: UUID())
        let log = EventLog()
        let pipeline = MarkPipeline(store: store, api: toy, emit: log.record)
        let saved = LineReadingTests.savedBuild
        let applied = store.submit(saved, author: .onDevice, mark: "m9", at: .nextBeat)
        try #require(applied.passed)
        log.record(.patchStarted(mark: "m9", title: "Build", author: .onDevice, base: Programs.a))
        for statement in ProgramText.statements(in: saved) {
            log.record(.statementComplete(name: statement.name, text: statement.text, issues: []))
        }
        log.record(.applied(version: store.current.id, moment: .nextBeat))
        return (store, toy, log, pipeline)
    }

    @MainActor static func gated(_ store: ProgramStore, _ toy: ToyInstrument) -> FreehandConfig? {
        Gate().check(store.program, base: nil, state: store.state, api: toy, section: store.section).config
    }

    @MainActor @Test func aBoundVariableIsSetInPlace_andTheConfigIsTheGates() throws {
        let (store, toy) = try Self.big()
        let text = store.program
        // A roll's rate (whole steps, 1 to 8), a feel's amount, a fader, a pinned fader and a switch.
        let moves: [(String, [ProgramState.Value])] = [
            ("$n5", [.number(1), .number(2.6), .number(8), .number(11), .number(-2)]),
            ("$n1", [.number(0), .number(0.37), .number(1), .number(1.4)]),
            ("$f7", [.number(0.05), .number(0.93), .number(2)]),
            ("$f2", [.number(0.61), .number(0)]),
            ("$sw4", [.bool(true), .bool(false)]),
        ]
        for (variable, values) in moves {
            for value in values {
                #expect(store.setValue(value, for: variable))
                #expect(store.lastMove == .direct, "\(variable)")
                #expect(store.config == Self.gated(store, toy), "\(variable) = \(value)")
                #expect(toy.live == store.config || toy.controlMoves.last != nil)
            }
        }
        #expect(store.program == text && store.versions.count == 1)
        #expect(store.value(of: "$n5") == .number(1), "held to the rate's travel")
        #expect(toy.history.count == 1, "nothing was applied again: bound places are told through setControl")
    }

    @MainActor @Test func aVariableOtherStatementsComputeWithIsEvaluatedOnce_andTheConfigIsTheGates() async throws {
        // A switch in a ternary.
        let (big, bigToy) = try Self.big()
        for value in [true, false, true] {
            #expect(big.setValue(.bool(value), for: "$sw1"))
            #expect(big.lastMove == .evaluated)
            #expect(big.config == Self.gated(big, bigToy))
            #expect(bigToy.live == big.config)
        }
        // A fader in arithmetic, across its travel.
        let (store, toy, _, _) = try await Self.build()
        let text = store.program
        for step in 0...20 {
            let value = Double(step) / 20
            #expect(store.setValue(.number(value), for: "$build"))
            if step > 0 { #expect(store.lastMove == .evaluated) }
            #expect(store.config == Self.gated(store, toy), "$build = \(value)")
            #expect(toy.live == store.config)
        }
        #expect(store.program == text && store.versions.count == 2)
    }

    @MainActor @Test func aDragTickCostsAFractionOfAGateCheck() async throws {
        let (store, toy) = try Self.big()
        _ = store.setValue(.number(0.4), for: "$f7")   // the parse is kept from here on
        func median(_ runs: Int, _ body: (Int) -> Void) -> Double {
            var times = (0..<runs).map { run in GatePerformanceTests.measure { body(run) }.cpu }
            times.sort()
            return times[runs / 2]
        }
        let check = median(15) { _ in _ = Self.gated(store, toy) }
        let direct = median(60) { run in _ = store.setValue(.number(0.1 + Double(run % 50) / 100), for: "$f7") }
        #expect(store.lastMove == .direct)
        let evaluated = median(60) { run in _ = store.setValue(.bool(run % 2 == 0), for: "$sw1") }
        #expect(store.lastMove == .evaluated)
        print(String(format: "drag tick, 59 statements: gate check %.2f ms · bound %.3f ms · computed %.2f ms", check, direct, evaluated))
        // Ratios, not milliseconds: they hold whatever else the machine is doing.
        #expect(direct * 20 <= check, "bound \(direct) ms against a check of \(check) ms")
        #expect(evaluated * 4 <= check, "computed \(evaluated) ms against a check of \(check) ms")
    }

    /// The test waits for the move that is waiting, never for a length of time, so a busy machine cannot fail it.
    @MainActor @Test(.timeLimit(.minutes(10))) func withAnIntervalADragAppliesTheFirstAndTheLast_andAPatchOrUndoDropsTheOneWaiting() async throws {
        let (store, toy, _, pipeline) = try await Self.build()
        // Long enough that the ten moves below fall inside it, however busy the machine.
        store.applyInterval = .seconds(2)
        let before = toy.history.count
        for step in 1...10 { #expect(store.setValue(.number(Double(step) / 10), for: "$build")) }
        #expect(toy.history.count == before + 1, "the first at once")
        #expect(store.config.ops.map(\.action).last == .stutter(rate: 4), "the store is never behind")
        #expect(toy.live != store.config)
        let last = try #require(store.pendingApply, "the last is waiting")
        await last.value
        #expect(toy.history.count == before + 2, "and the last")
        #expect(toy.live == store.config)

        // Asked for now.
        #expect(store.setValue(.number(0.2), for: "$build"))
        #expect(store.setValue(.number(0.3), for: "$build"))
        let waiting = store.pendingApply
        store.applyPendingMove()
        #expect(toy.live == store.config)
        let flushed = toy.history.count
        await waiting?.value
        #expect(store.pendingApply == nil && toy.history.count == flushed, "nothing late after it")

        // An undo applies its own config: the move that was waiting must not land on top of it.
        #expect(store.setValue(.number(0.8), for: "$build"))
        #expect(store.setValue(.number(0.9), for: "$build"))
        let dropped = store.pendingApply
        #expect(pipeline.undo())
        let undone = toy.history.count
        await dropped?.value
        #expect(store.pendingApply == nil && toy.history.count == undone)
        #expect(toy.live == store.config && store.program == Programs.a)
    }

    // MARK: The card follows the control

    @MainActor @Test func theCardTurnsToAControlsLines_andEveryOneShowsWhatItComesTo_whileTheTextStaysAsWritten() async throws {
        let (store, _, log, pipeline) = try await Self.build()
        // Another mark since: the card is showing its lines, not Build's.
        await pipeline.run(Requests.roll)
        var code = CodeViewState.replay(log.events)
        #expect(!code.rows.contains { $0.name == "$build" })

        let follow = try #require(code.follow("$build", in: store.program))
        log.record(follow)
        code.apply(follow)
        #expect(code.rows.map(\.name) == ["$build", "build", "r9", "r9_hats"])
        #expect(code.rows.allSatisfy { $0.isFollowing && $0.status == .passed && $0.change == .unchanged })
        #expect(code.title == "$build" && code.author == nil)
        #expect(code.phase.label == "you · 3 lines follow · no model call")
        #expect(code.follow("$build", in: store.program) == nil, "once per hold")

        let text = code.rows.map(\.text)
        for (value, fader, kick, hats) in [(0.0, "0.00", "1.00", 1), (0.65, "0.65", "0.48", 3), (1.0, "1.00", "0.20", 4)] {
            #expect(store.setValue(.number(value), for: "$build"))
            let move = PipelineEvent.controlMoved(variable: "$build", value: .number(value))
            log.record(move)
            code.apply(move)
            let values = try #require(code.evaluations(in: store.config))
            log.record(values)
            code.apply(values)
            #expect(code.rows.map(\.text) == text, "the program text is frozen")
            #expect(code.rows.map(\.annotation) == ["▸ \(format(value)) (you)", "▸ \(fader)", "▸ \(kick)", "▸ ×\(hats)"])
        }
        #expect(store.versions.count == 3)
        let saved = try jsonBytes(log.events)
        #expect(try CodeViewState.replay(JSONDecoder().decode([PipelineEvent].self, from: saved)) == code)

        // The next mark is a new story.
        code.apply(.patchStarted(mark: "m6", title: "X", author: .onDevice, base: store.program))
        #expect(code.following == nil && code.rows.allSatisfy { !$0.isFollowing })
    }

    @MainActor @Test func whenTheCardAlreadyShowsThoseLinesItKeepsThem_andMarksTheOnesThatFollow() async throws {
        let (store, _, log, _) = try await Self.build()
        var code = CodeViewState.replay(log.events)
        let before = code.rows
        let follow = try #require(code.follow("$build", in: store.program))
        code.apply(follow)
        #expect(code.rows.map(\.id) == before.map(\.id) && code.rows.map(\.change) == before.map(\.change), "the patch's own rows, + and all")
        #expect(code.rows.filter(\.isFollowing).map(\.name).sorted() == ["$build", "build", "r9", "r9_hats"])
        #expect(code.rows.first { $0.name == "root" }?.isFollowing == false)
        #expect(code.title != "$build" && code.phase.label == "you · 3 lines follow · no model call")
        #expect(store.setValue(.number(0.3), for: "$build"))
        code.apply(.controlMoved(variable: "$build", value: .number(0.3)))
        code.apply(try #require(code.evaluations(in: store.config)))
        #expect(code.rows.first { $0.name == "build" }?.annotation == "▸ 0.30", "the fader's own line has a value while it is held")
        #expect(code.rows.first { $0.name == "r9_hats" }?.annotation == "▸ ×2")
    }

    @MainActor @Test func aRollsOwnFaderIsOneLineThatFollows() async throws {
        let (store, toy) = try toyStore()
        let log = EventLog()
        let pipeline = MarkPipeline(store: store, api: toy, emit: log.record)
        await pipeline.run(Requests.roll)
        await pipeline.run(Requests.writtenRoll("m6"))
        var code = CodeViewState.replay(log.events)
        let roll = try #require(store.controls.first { $0.id == "r7" })
        code.apply(try #require(code.follow(roll.variable, in: store.program)))
        #expect(code.rows.map(\.name) == [roll.variable, roll.id])
        #expect(code.phase.label == "you · 1 line follows · no model call")
        #expect(store.setValue(.number(5), for: roll.variable))
        #expect(store.lastMove == .direct)
        code.apply(.controlMoved(variable: roll.variable, value: .number(5)))
        code.apply(try #require(code.evaluations(in: store.config)))
        #expect(code.rows.map(\.annotation) == ["▸ 5 (you)", "▸ ×5"])
    }
}
