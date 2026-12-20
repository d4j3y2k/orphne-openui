import Foundation
import Testing
@testable import OrphneOpenUI

// A fader on something that is the whole canvas's names no lane. A writer asked with no thinking put the hat
// lane on the room fader of "dreamy" (Dec 13), so only the hat sat in the room; the lane is taken off after the
// reply and before the gate. Every writer here is a recorded one: no model and no network.

@MainActor @Suite struct WordLaneTests {
    /// "dreamy" as `gpt-5.6-terra` wrote it on Dec 13, word for word: the room is the canvas's, and it names `hat`.
    static let recorded = """
        $dreamy1 = 0.6
        wash1 = Fader("Dreamy", "room", $dreamy1, hat)
        echo1 = Fader("Echo", "delay", 0.1 + 0.35 * $dreamy1)
        dark1 = Fader("Low-pass", "lpf", 1 - 0.35 * $dreamy1)
        $size1 = 0.75
        size1 = Fader("Size", "roomSize", $size1)
        p1 = Panel(["m1"], "dreamy", [wash1, echo1, dark1, size1])
        root = Patch([], [], [], [], [p1])
        """

    /// What the block canvas offered for it: the hat's own gain, and the block's sends and filters.
    static let offered: [SummonPrompt.Choice] = [
        .init(.gain, value: 1), .init(.room, value: 0, wide: true), .init(.delay, value: 0, wide: true), .init(.lpf, value: 1, wide: true),
        .init(.roomSize, value: 0.5, wide: true), .init(.drive, value: 0, wide: true), .init(.level, value: 1, wide: true),
    ]

    let overHat = SummonRequest(id: "m1", word: "dreamy", span: BeatSpan(from: 5, to: 6), lane: "hat")

    @Test func theRecordedDreamy_losesTheLaneOnItsRoom_andNothingElseChanges() {
        let patch = ProgramText.statements(in: Self.recorded)
        let (out, widened) = SummonLanes.widened(patch, request: overHat, choices: Self.offered)
        #expect(widened == [SummonLanes.Widened(statement: "wash1", label: "Dreamy", target: .room, lane: "hat")])
        #expect(out.first { $0.name == "wash1" }?.text == "wash1 = Fader(\"Dreamy\", \"room\", $dreamy1)")
        for (before, after) in zip(patch, out) where before.name != "wash1" { #expect(before == after) }
    }

    @Test func aFaderOnTheLanesOwnTargetKeepsItsLane_andOneWithNoLaneIsLeft() {
        let patch = ProgramText.statements(in: """
            $hat1 = 0.8
            hat1 = Fader("Hat", "gain", $hat1, hat)
            wash1 = Fader("Room", "room", 0.4)
            """)
        let (out, widened) = SummonLanes.widened(patch, request: overHat, choices: Self.offered)
        #expect(out == patch && widened.isEmpty)
    }

    @Test func fadersWrittenInsideThePanelAreFound_andAStringThatLooksLikeOneIsNot() {
        let patch = ProgramText.statements(in: """
            $a1 = 0.5
            p1 = Panel(["m1"], "dreamy", [Fader("Wash", "room", $a1, hat), Fader("Hat", "gain", 1.2, hat), Fader("Fader(x, y, z, hat)", "drive", 0.3, hat)])
            """)
        let (out, widened) = SummonLanes.widened(patch, request: overHat, choices: Self.offered)
        #expect(widened.map(\.label) == ["Wash", "Fader(x, y, z, hat)"] && widened.allSatisfy { $0.statement == "p1" })
        #expect(out[1].expression
                == "Panel([\"m1\"], \"dreamy\", [Fader(\"Wash\", \"room\", $a1), Fader(\"Hat\", \"gain\", 1.2, hat), Fader(\"Fader(x, y, z, hat)\", \"drive\", 0.3)])")
    }

    @Test func aTargetChosenByASwitchIsLeftAsWritten() {
        let patch = ProgramText.statements(in: "tone1 = Fader(\"Tone\", $hard1 ? \"drive\" : \"lpf\", $tone1, hat)")
        #expect(SummonLanes.widened(patch, request: overHat, choices: Self.offered).patch == patch)
    }

    @Test func aWordOverNoLaneIsForEveryLane_soNoFaderNamesOne() {
        let patch = ProgramText.statements(in: "hat1 = Fader(\"Hat\", \"gain\", 1.2, hat)\nwash1 = Fader(\"Room\", \"room\", 0.4, hat)")
        let everyone = SummonRequest(id: "m1", word: "dreamy", span: BeatSpan(from: 5, to: 6), lane: nil)
        let (out, widened) = SummonLanes.widened(patch, request: everyone, choices: Self.offered)
        #expect(widened.map(\.target) == [.gain, .room])
        #expect(out.map(\.text) == ["hat1 = Fader(\"Hat\", \"gain\", 1.2)", "wash1 = Fader(\"Room\", \"room\", 0.4)"])
    }

    /// Through the pipeline, on a canvas with a room and an echo of its own: the room that lands is the canvas's.
    @Test func throughThePipeline_theRoomIsTheWholeCanvass_andTheHatsOwnFaderStillNamesTheHat() async throws {
        var canvas = ToyInstrument.demoCanvas
        canvas.marks.append(SummonRequest(id: "m9", word: "", span: BeatSpan(from: 5, to: 6), lane: "hat").mark)
        let toy = ToyInstrument(canvas: canvas, strokes: ToyInstrument.demoStrokes)
        let wide = CanvasToy(toy, own: SummonValueTests.own)
        let store = try ProgramStore(program: Programs.a, api: wide, section: UUID())
        let reply = """
            $dreamy9 = 0.6
            wash9 = Fader("Dreamy", "room", $dreamy9, hats)
            echo9 = Fader("Echo", "delay", 0.1 + 0.35 * $dreamy9)
            $dark9 = 0.7
            dark9 = Fader("Low-pass", "lpf", $dark9, hats)
            p9 = Panel(["m9"], "dreamy", [wash9, echo9, dark9])
            root = Patch([], [], [], [], [p9])
            """
        let log = EventLog()
        let writer = RecordedTransport(modelName: "recorded-writer", replies: [pieces(reply)], chunkDelay: .zero)
        let pipeline = MarkPipeline(store: store, api: wide, transport: writer, timing: .patient, emit: log.record)
        let versions = store.versions.count
        #expect(await pipeline.summon(SummonRequest(id: "m9", word: "dreamy", span: BeatSpan(from: 5, to: 6), lane: "hat")) == .written(by: "recorded-writer"))

        #expect(pipeline.lastWidened == [SummonLanes.Widened(statement: "wash9", label: "Dreamy", target: .room, lane: "hats")])
        #expect(store.program.contains("wash9 = Fader(\"Dreamy\", \"room\", $dreamy9)\n") || store.program.hasSuffix("wash9 = Fader(\"Dreamy\", \"room\", $dreamy9)"))
        let controls = store.config.controls.filter { $0.panel == "p9" }
        #expect(controls.map(\.kind) == [.fader(target: .room, lane: nil), .fader(target: .delay, lane: nil), .fader(target: .lpf, lane: "hat")])
        // The canvas's own room is at the word's 0.6 (it stood at 0.2), which every lane plays through.
        #expect(wide.own.first { $0.target == .room }?.value == 0.6)
        // One version, one undo; the code view was told the line as it now is.
        #expect(store.versions.count == versions + 1)
        let said = log.events.compactMap { event -> String? in
            if case .statementComplete("wash9", let text, _) = event { return text }
            return nil
        }
        #expect(said.last == "wash9 = Fader(\"Dreamy\", \"room\", $dreamy9)", "\(said)")
        #expect(pipeline.lastTurned.isEmpty)
    }
}
