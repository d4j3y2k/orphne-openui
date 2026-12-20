import CoreGraphics
import Foundation
import Testing
@testable import OrphneOpenUI

// The live code view replays recorded event streams. Each test runs the real pipeline against a recorded
// transport, records its events, then checks the rows the view model shows at chosen points of the replay.

@MainActor
@Suite struct CodeViewStateTests {
    /// Runs a mark through the pipeline and returns its events. With the patient timing, unless a test is about the
    /// timing: a busy machine never takes its writer for a slow one.
    func record(_ request: MarkRequest = Requests.roll, replies: [[String]]?, timing: MarkPipeline.Timing = .patient, delay: Duration = .zero) async throws -> [PipelineEvent] {
        let (store, toy) = try toyStore()
        let log = EventLog()
        let transport = replies.map { RecordedTransport(modelName: "gpt-5.6-terra", replies: $0, delay: delay) }
        await MarkPipeline(store: store, api: toy, transport: transport, timing: timing, emit: log.record).run(request)
        return log.events
    }

    /// The rows as short lines: gutter, text, status.
    func lines(_ state: CodeViewState) -> [String] {
        state.rows.map { "\($0.change.gutter) \($0.text) \($0.status.glyph)" + ($0.status == .ghost ? "(ghost)" : "") }
    }

    /// The state after the events up to and including the first one `stop` accepts.
    func replay(_ events: [PipelineEvent], through stop: (PipelineEvent) -> Bool) -> CodeViewState {
        var state = CodeViewState()
        for event in events {
            state.apply(event)
            if stop(event) { break }
        }
        return state
    }

    static let upgrade = MarkPipelineTests.upgrade

    /// Clean: `·` while the patch streams, ✓ when the gate passes, then live.
    @Test func aCleanPatch() async throws {
        let events = try await record(replies: [pieces(Self.upgrade, size: 16)])

        // The template's patch is there at once, whole, written on the iPad.
        let w0 = replay(events) { if case .applied = $0 { true } else { false } }
        #expect(w0.header == "roll · hat · beats 7–8 · on iPad · ✓ live · next beat")
        #expect(lines(w0) == [
            "+ $roll = 3 ✓",
            #"+ r7 = Stutter(["m7"], "roll these hits", hats, 7, 8, $roll) ✓"#,
            "~ root = Patch(… reads: [+r7] …) ✓",
        ])

        // Mid-stream: the model's line is being written over the template's, grey, with a caret.
        var seen = 0
        let writing = replay(events) { event in
            if case .chunk = event { seen += 1 }
            return seen == 2
        }
        #expect(writing.header == "roll · hat · beats 7–8 · gpt-5.6-terra · writing…")
        #expect(writing.rows.map(\.status) == [.passed, .writing, .passed])
        #expect(writing.rows[1].text.hasPrefix(#"r7 = Stutter(["m7"], "roll in"#) && !writing.rows[1].text.contains("hats"))

        // The statement is whole: `·`, shown as a change to the line it refines.
        let parsed = replay(Array(events.dropLast(2))) { _ in false }
        #expect(parsed.rows[1].status == .parsed && parsed.rows[1].change == .changed)
        #expect(parsed.rows[1].before == #"r7 = Stutter(["m7"], "roll these hits", hats, 7, 8, $roll)"#)

        let done = CodeViewState.replay(events)
        #expect(done.header == "roll · hat · beats 7–8 · gpt-5.6-terra · ✓ live · next bar")
        #expect(lines(done) == [
            "+ $roll = 3 ✓",
            #"~ r7 = Stutter(["m7"], "roll into the turnaround", hats, 7, 8, $roll) ✓"#,
            "~ root = Patch(…) ✓",
        ])
    }

    /// A bad enum: ✗ with its reason as soon as that statement is whole, while the rest still streams.
    @Test func aBadEnumShowsAtOnce() async throws {
        let wrong = "indigo = Ink(\"indigo\", \"loudness\", 0, 1)\n" + Self.upgrade
        let events = try await record(replies: [pieces(wrong, size: 16), [#"indigo = Ink("indigo", "lpf", 0, 1)"#]])
        var model = false
        let early = replay(events) { event in
            if case .patchStarted(_, _, .model, _) = event { model = true }
            if model, case .statementComplete("indigo", _, _) = event { return true }
            return false
        }
        let indigo = try #require(early.rows.first { $0.name == "indigo" })
        #expect(indigo.status == .failed && indigo.change == .changed)
        #expect(indigo.reasons.count == 1 && indigo.reasons[0].contains("loudness"), "\(indigo.reasons)")
        #expect(early.phase == .writing)

        // The repair: the rejected line becomes a ghost that keeps its reason, and the fix is `~ ✓`.
        let done = CodeViewState.replay(events)
        #expect(done.phase == .applied(version: 2, moment: .nextBar))
        #expect(lines(done) == [
            "+ $roll = 3 ✓",
            #"~ r7 = Stutter(["m7"], "roll into the turnaround", hats, 7, 8, $roll) ✓"#,
            "~ root = Patch(…) ✓",
            #"~ indigo = Ink("indigo", "lpf", 0, 1) ✓"#,
            #"~ indigo = Ink("indigo", "loudness", 0, 1)  (ghost)"#,
        ])
        #expect(done.rows.last?.reasons == indigo.reasons)
        let repairing = replay(events) { if case .repairStarted = $0 { true } else { false } }
        #expect(repairing.header.hasSuffix("↻ repair 1…"))
    }

    /// An orphan: its row turns ✗ only after the stream ends, when the patch is checked as one piece. The other
    /// rows stay `·`, because a patch is all or nothing.
    @Test func anOrphanShowsAfterTheStreamEnds() async throws {
        let orphan = Self.upgrade + "\n" + #"echo = Fader("Echo", "delay", $echo, hats)"# + "\n$echo = 0"
        let events = try await record(replies: [pieces(orphan, size: 16)])
        let streamed = replay(events) { if case .statementComplete("$echo", _, _) = $0 { true } else { false } }
        #expect(streamed.rows.first { $0.name == "echo" }?.status == .parsed)

        let checked = replay(events) { event in
            if case .gateResult(false, _, _) = event { true } else { false }
        }
        #expect(checked.phase == .notApplied)
        let echo = try #require(checked.rows.first { $0.name == "echo" })
        #expect(echo.status == .failed && echo.reasons.first?.contains("root") == true)
        #expect(checked.rows.first { $0.name == "r7" }?.status == .parsed)

        // Both tries failed: the header says whose reading is playing, and the writer's lines are ghosts.
        let done = CodeViewState.replay(events)
        #expect(done.header == "roll · hat · beats 7–8 · gpt-5.6-terra · used the on-iPad reading")
        #expect(done.rows.prefix(3).map(\.status) == [.passed, .passed, .passed])
        #expect(done.rows[1].text.contains("roll these hits"))
        #expect(done.rows.dropFirst(3).allSatisfy { $0.status == .ghost })
    }

    /// The fallback after a slow writer, and a final rejection when there is no on-device reading to keep. (The
    /// writer would take an hour to start; the stall time is 120 ms here, on the device's own clock. Were the writer
    /// waited for, the time limit would end the test.)
    @Test(.timeLimit(.minutes(10))) func theFallbackAndAFinalRejection() async throws {
        let slow = try await record(replies: [pieces(Self.upgrade)], timing: .init(stall: .milliseconds(120)), delay: .seconds(3600))
        let late = CodeViewState.replay(slow)
        #expect(late.phase == .usedOnDevice(reason: "the writer took too long"))
        #expect(lines(late) == [
            "+ $roll = 3 ✓",
            #"+ r7 = Stutter(["m7"], "roll these hits", hats, 7, 8, $roll) ✓"#,
            "~ root = Patch(… reads: [+r7] …) ✓",
        ])

        // An uncertain box has no template. The writer's patch is wrong twice: red rows, and the old program is kept.
        let wrong = #"r1 = Repeat(["m1"], "repeat bar 1", hats, 0, 9)"# + "\nroot = Patch([], [], [], [r1], [])"
        let rejected = CodeViewState.replay(try await record(Requests.writtenRoll("m1", confidence: 0.4), replies: [[wrong]]))
        #expect(rejected.header.hasSuffix("kept the old program"))
        let r1 = try #require(rejected.rows.first { $0.name == "r1" })
        #expect(r1.status == .failed && r1.change == .added && !r1.reasons.isEmpty)
    }

    /// Dragging a fader: the `$var` row's annotation follows the hand, and no row's text changes.
    @Test func aFaderDragAnnotatesTheVariable() async throws {
        var state = CodeViewState.replay(try await record(replies: nil))
        let text = state.rows.map(\.text)
        #expect(state.rows[0].annotation == nil)
        for value in [4.0, 5, 6] {
            state.apply(.controlMoved(variable: "$roll", value: .number(value)))
        }
        #expect(state.rows[0].annotation == "▸ 6 (you)")
        #expect(state.rows.map(\.text) == text)
        #expect(state.liveValues == ["$roll": .number(6)])
    }

    /// A recorded stream survives being saved: the replay of the decoded events is the same view.
    @Test func eventsRoundTripAsJSON() async throws {
        let events = try await record(replies: [pieces(Self.upgrade, size: 16)])
        let recorded = events.enumerated().map { RecordedEvent(at: Double($0.offset) * 0.05, $0.element) }
        let decoded = try JSONDecoder().decode([RecordedEvent].self, from: JSONEncoder().encode(recorded))
        #expect(decoded == recorded)
        #expect(CodeViewState.replay(decoded.map(\.event)) == CodeViewState.replay(events))
    }

    /// A song was opened: the program it saved is on the card, every line live, with the performer's values.
    @Test func aRestoredProgramIsShownLive() {
        let lines = ["hat = Lane(\"hat\", \"free\", 0)", "$roll = 4", "r1 = Stutter([\"m1\"], \"roll these hits\", hat, 7, 8, $roll)",
                     "root = Patch([hat], [], [], [r1], [])"]
        var state = CodeViewState.replay([.restored(statements: lines, state: ["$roll": .number(6)])])
        #expect(state.header == "saved with the song · ✓ live")
        #expect(state.rows.map(\.text) == lines)
        #expect(state.rows.allSatisfy { $0.status == .passed && $0.change == .unchanged })
        #expect(state.rows.first { $0.name == "$roll" }?.annotation == "▸ 6 (you)")
        // The next mark's patch takes the card, as after an undo.
        state.apply(.patchStarted(mark: "m2", title: "X · hat", author: .onDevice, base: lines.joined(separator: "\n")))
        #expect(state.rows.isEmpty)
        #expect(state.header == "X · hat · on iPad · writing…")
    }
}

@Suite struct CodeHighlighterTests {
    @Test func aStatementKeepsItsPictureAcrossLiveReadoutsButNotEditsOrResizing() {
        var row = CodeViewState.Row(id: "r", name: "r", text: "r = Room($wet)", status: .passed,
                                    change: .added, author: .onDevice)
        func key(width: CGFloat = 210, scale: CGFloat = 2) -> CodeInkRequest {
            CodeInkRequest(source: row.text, size: CGSize(width: width, height: 14), scale: scale)
        }
        let before = key()
        row.annotation = "▸ 0.30"
        row.isFollowing = true
        #expect(key() == before)
        #expect(key(width: 158) != before)
        #expect(key(scale: 3) != before)
        row.text = "r = Delay($wet)"
        #expect(key() != before)
    }

    @Test func codeInkRendersColouredRunsAtDisplayScaleAndWrapsToTwoLines() async throws {
        let painter = CodeInkPainter.shared
        func pixels(_ image: CGImage, from start: Int, to end: Int) throws -> Int {
            let data = try #require(image.dataProvider?.data)
            let bytes = try #require(CFDataGetBytePtr(data))
            var coloured = 0
            for y in start..<end {
                for x in 0..<image.width {
                    let p = bytes + y * image.bytesPerRow + x * 4
                    if p[3] > 50 && abs(Int(p[1]) - Int(p[2])) > 16 { coloured += 1 }
                }
            }
            return coloured
        }
        let source = "r = Room($wet, 0.25)"
        let single = CodeInkRequest(source: source, size: CGSize(width: 240, height: 14), scale: 3)
        let picture = try #require(await painter.image(for: single))
        #expect(picture.width == 720)
        #expect(picture.height == 42)
        #expect(try pixels(picture, from: 0, to: picture.height) > 40)
        let two = CodeInkRequest(source: source + " + Delay($time)", size: CGSize(width: 112, height: 28), scale: 2)
        let wrapped = try #require(await painter.image(for: two))
        #expect(try pixels(wrapped, from: 0, to: 28) > 20)
        #expect(try pixels(wrapped, from: 28, to: 56) > 20)
        let invisible = CodeInkRequest(source: source, size: .zero, scale: 2)
        #expect(await painter.image(for: invisible) == nil)
    }

    @Test func aStatementIsCutIntoRuns() {
        let runs = CodeHighlighter.runs(#"r7 = Stutter(["m7"], "roll, 2x", hats, 7.5, 8, $roll)"#)
        #expect(runs.map(\.text).joined() == #"r7 = Stutter(["m7"], "roll, 2x", hats, 7.5, 8, $roll)"#)
        #expect(runs.filter { $0.kind == .component }.map(\.text) == ["Stutter"])
        #expect(runs.filter { $0.kind == .string }.map(\.text) == [#""m7""#, #""roll, 2x""#])
        #expect(runs.filter { $0.kind == .number }.map(\.text) == ["7.5", "8"])
        #expect(runs.filter { $0.kind == .variable }.map(\.text) == ["$roll"])
        // A name with a digit in it is one plain word; an unfinished string does not run past the end.
        #expect(CodeHighlighter.runs("r7").map(\.kind) == [.plain])
        #expect(CodeHighlighter.runs(#"x = "cut o"#).map(\.text).joined() == #"x = "cut o"#)
        #expect(CodeHighlighter.runs("@Round(1 + 3 * $build)").first?.kind == .variable)
    }
}
