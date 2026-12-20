import Foundation
import Testing
@testable import OrphneOpenUI

// A word's own fader means "more of the word". A fader may hold its variable through what it computes with it,
// so "Underwater" can go up while the filter goes down; and a panel whose writer got that backwards is turned
// round before it is applied. Every writer here is a recorded one: no model and no network.

@MainActor @Suite struct WordDirectionTests {
    /// "underwater" as `gpt-5.6-terra` wrote it with no thinking (Dec 13), on the toy's hat lane: the word's own
    /// fader bound straight to the low-pass, so that pushing it up opened the filter.
    static let backwards = """
        $underwater9 = 0.7
        muffle9 = Fader("Underwater", "lpf", $underwater9, hats)
        wash9 = Fader("Room", "room", 0.1 + 0.7 * $underwater9, hats)
        $tail9 = 0.45
        tail9 = Fader("Tail", "tail", $tail9, hats)
        p9 = Panel(["m9"], "underwater", [muffle9, wash9, tail9])
        root = Patch([], [], [], [], [p9])
        """

    func make(_ reply: String, word: String) throws -> (pipeline: MarkPipeline, store: ProgramStore, toy: ToyInstrument, log: EventLog, word: SummonRequest) {
        var canvas = ToyInstrument.demoCanvas
        let request = SummonRequest(id: "m9", word: word, span: BeatSpan(from: 5, to: 6), lane: "hat")
        canvas.marks.append(SummonRequest(id: "m9", word: "", span: BeatSpan(from: 5, to: 6), lane: "hat").mark)
        let toy = ToyInstrument(canvas: canvas, strokes: ToyInstrument.demoStrokes)
        let store = try ProgramStore(program: Programs.a, api: toy, section: UUID())
        let log = EventLog()
        let writer = RecordedTransport(modelName: "recorded-writer", replies: [pieces(reply)], chunkDelay: .zero)
        return (MarkPipeline(store: store, api: toy, transport: writer, timing: .patient, emit: log.record), store, toy, log, request)
    }

    func drive(_ store: ProgramStore, _ id: String) -> Double? { store.config.controls.first { $0.id == id }?.value }

    // MARK: A fader that holds its variable through an expression

    @Test func aFaderWhoseVariableNothingIsBoundTo_holdsIt_andItsTargetGetsWhatTheExpressionMakes() throws {
        let (store, toy) = try toyStore()
        let panel = """
            $murky2 = 0.6
            dark2 = Fader("Murky", "lpf", 1 - 0.5 * $murky2, hats)
            room2 = Fader("Room", "room", 0.1 + 0.4 * $murky2, hats)
            root = Patch([], [], [], [], [dark2, room2])
            """
        #expect(store.submit(panel, author: .onDevice, mark: nil, group: store.newGroup(), at: .nextBeat).passed)
        let dark = try #require(store.controls.first { $0.id == "dark2" })
        // The hand has the variable: the fader stands at 0.6 of the word, and the filter is at 0.7.
        #expect(dark.variable == "$murky2" && !dark.follows && dark.range == 0...1)
        #expect(abs(dark.value - 0.6) < 1e-9 && abs((dark.drives ?? 0) - 0.7) < 1e-9)
        #expect(abs((drive(store, "dark2") ?? 0) - 0.7) < 1e-9)
        // The other fader that computes from it only follows.
        let room = try #require(store.controls.first { $0.id == "room2" })
        #expect(room.follows && room.variable.isEmpty && room.drives == nil)

        // Up is more of the word: the filter closes, the room grows, and the instrument is told what each gets.
        #expect(store.setValue(.number(0.9), for: "$murky2"))
        #expect(abs((drive(store, "dark2") ?? 0) - 0.55) < 1e-9 && abs((drive(store, "room2") ?? 0) - 0.46) < 1e-9)
        #expect(store.controls.first { $0.id == "dark2" }?.value == 0.9)
        let told = toy.controlMoves.filter { $0.id == "dark2" }.map(\.value)
        #expect(told.last.map { abs($0 - 0.55) < 1e-9 } == true && !told.contains(0.9), "never the hand's own value: \(told)")
        // It is an amount: past the end it stops at the end.
        #expect(store.setValue(.number(1.4), for: "$murky2"))
        #expect(store.value(of: "$murky2") == .number(1))
    }

    @Test func aHeldFaderMustStayOnItsTargetsTravel_whereverTheHandTakesIt() throws {
        let (store, _) = try toyStore()
        let panel = """
            $murky2 = 0.6
            dark2 = Fader("Murky", "lpf", 1.5 - $murky2, hats)
            root = Patch([], [], [], [], [dark2])
            """
        let result = store.submit(panel, author: .onDevice, mark: nil, group: store.newGroup(), at: .nextBeat)
        #expect(!result.passed && result.messages.contains { $0.contains("$murky2 = 0") }, "\(result.messages)")
    }

    @Test func aFaderWhoseVariableAnotherIsBoundTo_onlyFollows_asBefore() throws {
        let (store, _) = try toyStore()
        let panel = """
            $dreamy2 = 0.6
            wash2 = Fader("Dreamy", "room", $dreamy2, hats)
            dark2 = Fader("Low-pass", "lpf", 1 - 0.5 * $dreamy2, hats)
            root = Patch([], [], [], [], [wash2, dark2])
            """
        #expect(store.submit(panel, author: .onDevice, mark: nil, group: store.newGroup(), at: .nextBeat).passed)
        #expect(store.controls.first { $0.id == "dark2" }?.follows == true)
        #expect(store.controls.first { $0.id == "wash2" }?.variable == "$dreamy2")
    }

    // MARK: The table

    @Test func theTableSaysWhichWayAWordPushesATarget() {
        #expect(SummonDirection.wanted(for: "underwater")[.lpf] == -1 && SummonDirection.wanted(for: "underwater")[.room] == 1)
        #expect(SummonDirection.wanted(for: "Darker")[.lpf] == -1 && SummonDirection.wanted(for: "murkiest")[.lpf] == -1)
        #expect(SummonDirection.wanted(for: "brighter")[.lpf] == 1 && SummonDirection.wanted(for: "airy")[.lpf] == 1)
        #expect(SummonDirection.wanted(for: "bigger")[.gain] == 1 && SummonDirection.wanted(for: "closer")[.room] == -1)
        #expect(SummonDirection.wanted(for: "quieter")[.level] == -1)
        #expect(SummonDirection.wanted(for: "zigzag").isEmpty && SummonDirection.wanted(for: "punchier")[.lpf] == nil)
        // No word is said to push one target both ways.
        var seen: [String: Int] = [:]
        for row in SummonDirection.table {
            for word in row.words {
                for target in row.targets {
                    let key = "\(word) \(target.rawValue)"
                    #expect(seen[key] == nil || seen[key] == row.direction, "\(key)")
                    seen[key] = row.direction
                }
            }
        }
    }

    // MARK: Turned round

    @Test func aWordsOwnFaderThatGoesAgainstTheWord_isTurnedRound_beforeItIsApplied() async throws {
        let (pipeline, store, toy, log, word) = try make(Self.backwards, word: "underwater")
        let versions = store.versions.count
        #expect(await pipeline.summon(word) == .written(by: "recorded-writer"))

        // The line is rewritten: from where the filter stands, down, through where the writer had put it.
        let line = try #require(ProgramText.statements(in: store.program).first { $0.name == "muffle9" })
        let turned = try #require(pipeline.lastTurned.first)
        #expect(pipeline.lastTurned.count == 1 && turned.leads && turned.label == "Underwater" && turned.target == .lpf && turned.was == "$underwater9")
        #expect(line.expression == "Fader(\"Underwater\", \"lpf\", \(turned.now), hats)")
        #expect(turned.now.hasSuffix("* $underwater9") && turned.now.contains(" - "), "\(turned.now)")

        // It is still the fader the hand moves, it still says 0.7 of the word, and up now closes the filter.
        let own = try #require(store.controls.first { $0.id == "muffle9" })
        #expect(own.variable == "$underwater9" && !own.follows && abs(own.value - 0.7) < 1e-9 && own.panel == "p9")
        let at = try #require(drive(store, "muffle9"))
        #expect(store.setValue(.number(1), for: "$underwater9"))
        let closed = try #require(drive(store, "muffle9"))
        #expect(store.setValue(.number(0), for: "$underwater9"))
        let open = try #require(drive(store, "muffle9"))
        #expect(closed < at && at < open, "\(open) \(at) \(closed)")
        // What followed it the right way is as written, and the fader with a variable of its own is untouched.
        #expect(store.program.contains("wash9 = Fader(\"Room\", \"room\", 0.1 + 0.7 * $underwater9, hats)"))
        #expect(store.program.contains("tail9 = Fader(\"Tail\", \"tail\", $tail9, hats)"))

        // One version, one undo; the code view was told the line as it now is.
        #expect(store.versions.count == versions + 1)
        let said = log.events.compactMap { event -> String? in
            if case .statementComplete("muffle9", let text, _) = event { return text }
            return nil
        }
        #expect(said.last == line.text, "\(said)")
        #expect(toy.history.last?.config.panels.contains { $0.id == "p9" } == true)
    }

    @Test func aFollowerThatGoesAgainstTheWord_isTurnedRound_andTheLeaderIsLeftBound() async throws {
        let reply = """
            $underwater9 = 0.6
            wash9 = Fader("Underwater", "room", $underwater9, hats)
            dark9 = Fader("Low-pass", "lpf", 0.3 + 0.5 * $underwater9, hats)
            p9 = Panel(["m9"], "underwater", [wash9, dark9])
            root = Patch([], [], [], [], [p9])
            """
        let (pipeline, store, _, _, word) = try make(reply, word: "underwater")
        #expect(await pipeline.summon(word) == .written(by: "recorded-writer"))
        #expect(pipeline.lastTurned.map(\.statement) == ["dark9"] && pipeline.lastTurned.first?.leads == false)
        #expect(store.program.contains("wash9 = Fader(\"Underwater\", \"room\", $underwater9, hats)"))
        #expect(store.controls.first { $0.id == "dark9" }?.follows == true)
        #expect(store.setValue(.number(0), for: "$underwater9"))
        let open = try #require(drive(store, "dark9"))
        #expect(store.setValue(.number(1), for: "$underwater9"))
        #expect(try #require(drive(store, "dark9")) < open)
    }

    @Test func aPanelThatGoesWithItsWord_isLeftAsWritten() async throws {
        // The leader rises on the room, the filter falls after it, and "Low-pass" with a variable of its own
        // means what it says: up opens it.
        let reply = """
            $underwater9 = 0.6
            wash9 = Fader("Underwater", "room", $underwater9, hats)
            dark9 = Fader("Muffle", "lpf", 1 - 0.5 * $underwater9, hats)
            $cut9 = 0.8
            cut9 = Fader("Tail", "tail", $cut9, hats)
            p9 = Panel(["m9"], "underwater", [wash9, dark9, cut9])
            root = Patch([], [], [], [], [p9])
            """
        let (pipeline, store, _, _, word) = try make(reply, word: "underwater")
        #expect(await pipeline.summon(word) == .written(by: "recorded-writer"))
        #expect(pipeline.lastTurned.isEmpty)
        for line in reply.split(separator: "\n").dropLast() { #expect(store.program.contains(String(line)), "\(line)") }
    }

    @Test func aFaderWithAVariableOfItsOwn_isNeverTurned_whateverTheWord() {
        let patch = ProgramText.statements(in: """
            $underwater9 = 0.6
            wash9 = Fader("Underwater", "room", $underwater9)
            $cut9 = 0.6
            cut9 = Fader("Low-pass", "lpf", $cut9)
            """)
        var asked = 0
        let (out, turned) = SummonDirection.corrected(patch, word: "underwater", choices: []) { values in
            asked += 1
            return ["wash9": values["$underwater9"] ?? 0.6, "cut9": 0.6]
        }
        #expect(out == patch && turned.isEmpty && asked == 3)
    }

    @Test func aWordTheTableDoesNotHave_isNotLookedAt() {
        let patch = ProgramText.statements(in: "$zesty9 = 0.6\nzest9 = Fader(\"Zesty\", \"lpf\", $zesty9)")
        let (out, turned) = SummonDirection.corrected(patch, word: "zesty", choices: []) { _ in
            Issue.record("nothing is measured for a word with no direction")
            return nil
        }
        #expect(out == patch && turned.isEmpty)
    }

    @Test func theLineGoesFromWhereTheTargetStands_throughWhereTheWriterPutIt() {
        let patch = ProgramText.statements(in: """
            $underwater1 = 0.7
            muffle1 = Fader("Underwater", "lpf", $underwater1)
            depth1 = Fader("Depth", "roomDepth", 0.1 + 0.8 * $underwater1)
            """)
        func measure(_ values: [String: Double]) -> [String: Double]? {
            let amount = values["$underwater1"] ?? 0.7
            return ["muffle1": amount, "depth1": 0.1 + 0.8 * amount]
        }
        // The block's filter stands open (1) and the writer had it at 0.7 with 0.7 of the word.
        let (out, turned) = SummonDirection.corrected(patch, word: "underwater", choices: [.init(.lpf, value: 1, wide: true)], measure: measure)
        #expect(turned.map(\.now) == ["1 - 0.42 * $underwater1"], "\(turned)")
        #expect(out.map(\.text) == ["$underwater1 = 0.7", "muffle1 = Fader(\"Underwater\", \"lpf\", 1 - 0.42 * $underwater1)",
                                    "depth1 = Fader(\"Depth\", \"roomDepth\", 0.1 + 0.8 * $underwater1)"])
        // A filter that is already shut cannot close: the line starts from the open end.
        let shut = SummonDirection.corrected(patch, word: "underwater", choices: [.init(.lpf, value: 0.05, wide: true)], measure: measure)
        #expect(shut.turned.first?.now.hasPrefix("1 - ") == true, "\(shut.turned)")
        // The word's own fader goes ahead of a follower written before it, so that it is the one that holds.
        let late = ProgramText.statements(in: """
            $underwater1 = 0.7
            depth1 = Fader("Depth", "roomDepth", 0.1 + 0.8 * $underwater1)
            muffle1 = Fader("Underwater", "lpf", $underwater1)
            """)
        #expect(SummonDirection.corrected(late, word: "underwater", choices: [.init(.lpf, value: 1, wide: true)], measure: measure).patch.map(\.name)
                == ["$underwater1", "muffle1", "depth1"])
    }

    // MARK: Shown as it arrives

    @Test func aHeldFaderIsShownWhereItsVariableStands_whileItIsWritten_andAfter() async throws {
        let reply = """
            $murky9 = 0.6
            dark9 = Fader("Murky", "lpf", 1 - 0.5 * $murky9, hats)
            wash9 = Fader("Room", "room", 0.1 + 0.4 * $murky9, hats)
            p9 = Panel(["m9"], "murky", [dark9, wash9])
            root = Patch([], [], [], [], [p9])
            """
        let (pipeline, store, _, _, word) = try make(reply, word: "murky")
        var last: PanelPreview?
        pipeline.onPreview = { if let shown = $1 { last = shown } }
        #expect(await pipeline.summon(word) == .written(by: "recorded-writer"))
        #expect(pipeline.lastTurned.isEmpty, "written the right way round")
        let shown = try #require(last)
        #expect(shown.controls == store.controls.filter { $0.panel == "p9" })
        #expect(shown.controls.first?.variable == "$murky9" && shown.controls.first?.value == 0.6)
    }
}
