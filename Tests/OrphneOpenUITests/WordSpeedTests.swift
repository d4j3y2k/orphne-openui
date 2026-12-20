import Foundation
import Testing
@testable import OrphneOpenUI

// A word's panel, made fast: each fader is shown as its line arrives, the request is small and asks for no
// thinking, and the reply is capped. Every writer here is a recorded one: no model and no network.

@MainActor @Suite struct WordSpeedTests {
    /// "dreamy" as the panel prompt asks for it: leader first, every control a statement of its own.
    static let dreamy = """
        $dreamy9 = 0.6
        wash9 = Fader("Dreamy", "room", $dreamy9, hats)
        tail9 = Fader("Tail", "tail", 0.2 + 0.6 * $dreamy9, hats)
        $dark9 = 0.7
        dark9 = Fader("Low-pass", "lpf", $dark9, hats)
        p9 = Panel(["m9"], "dreamy", [wash9, tail9, dark9])
        root = Patch([], [], [], [], [p9])
        """

    /// What was on show each time the preview changed, with what the code view had been told by then.
    struct Seen: Equatable {
        var labels: [String]?
        var done: Int
    }

    func make(replies: [String], chunkDelay: Duration = .zero) throws
    -> (pipeline: MarkPipeline, store: ProgramStore, toy: ToyInstrument, log: EventLog, writer: RecordedTransport, seen: () -> [Seen]) {
        var canvas = ToyInstrument.demoCanvas
        canvas.marks.append(SummonRequest(id: "m9", word: "", span: BeatSpan(from: 5, to: 6), lane: "hat").mark)
        let toy = ToyInstrument(canvas: canvas, strokes: ToyInstrument.demoStrokes)
        let store = try ProgramStore(program: Programs.a, api: toy, section: UUID())
        let log = EventLog()
        let writer = RecordedTransport(modelName: "recorded-writer", replies: replies.map { pieces($0) }, chunkDelay: chunkDelay)
        let pipeline = MarkPipeline(store: store, api: toy, transport: writer, timing: .patient, emit: log.record)
        final class Box { var seen: [Seen] = [] }
        let box = Box()
        pipeline.onPreview = { _, preview in
            box.seen.append(Seen(labels: preview?.controls.map(\.label), done: log.tags.filter { $0.hasPrefix("done") }.count))
        }
        return (pipeline, store, toy, log, writer, { box.seen })
    }

    let word = SummonRequest(id: "m9", word: "dreamy", span: BeatSpan(from: 5, to: 6), lane: "hat")

    // MARK: Shown as it arrives

    @Test func eachFaderIsShownWhenItsLineArrives_andNothingIsInTheProgramUntilTheWholeReplyPasses() async throws {
        let (pipeline, store, toy, log, _, seen) = try make(replies: [Self.dreamy])
        let applied = toy.history.count
        var early: [(panels: Int, versions: Int, applied: Int)] = []
        let onPreview = pipeline.onPreview
        pipeline.onPreview = { mark, preview in
            onPreview?(mark, preview)
            if preview != nil { early.append((store.config.panels.count, store.versions.count, toy.history.count)) }
        }
        #expect(await pipeline.summon(word) == .written(by: "recorded-writer"))

        // The leader is on show when its line is whole: after the variable and itself, two statements in.
        // A line is whole when the next one starts, so the last fader shows when the panel's line begins.
        #expect(seen() == [Seen(labels: ["Dreamy"], done: 2), Seen(labels: ["Dreamy", "Tail"], done: 3),
                           Seen(labels: ["Dreamy", "Tail", "Low-pass"], done: 5), Seen(labels: nil, done: 7)])
        // While they were on show nothing was in the program, nothing was applied, and there was no undo step.
        #expect(early.count == 3)
        #expect(early.allSatisfy { $0.panels == 0 && $0.versions == 1 && $0.applied == applied })
        // Then the whole reply passed, as before, and the preview is gone: the real panel is there.
        #expect(log.tags.suffix(2) == ["gate ✓", "applied nextBeat"])
        #expect(pipeline.preview == nil)
        #expect(store.controls.filter { $0.panel == "p9" }.map(\.label) == ["Dreamy", "Tail", "Low-pass"])
        #expect(store.versions.count == 2)
    }

    @Test func thePreviewIsThePanelAsItWillBe_withEachFaderWhereItWillStand() async throws {
        let (pipeline, store, _, _, _, _) = try make(replies: [Self.dreamy])
        var last: PanelPreview?
        pipeline.onPreview = { if let preview = $1 { last = preview } }
        await pipeline.summon(word)
        let preview = try #require(last)
        #expect(preview.mark == "m9")
        #expect(preview.panel == store.config.panels.first, "the same name, word and controls as the panel that went live")
        #expect(preview.controls == store.controls.filter { $0.panel == "p9" })
        #expect(preview.controls.map(\.follows) == [false, true, false])
        #expect(preview.controls.map(\.value) == [0.6, 0.56, 0.7])
    }

    @Test func aFaderTheGateWouldRefuseIsNotShown_andTheOthersAre() async throws {
        // `open` is a hat's and this one names the kick; the fader after it is fine.
        let reply = """
            $dreamy9 = 0.6
            wash9 = Fader("Dreamy", "room", $dreamy9, hats)
            wrong9 = Fader("Open", "open", 0.5 * $dreamy9, kick)
            tail9 = Fader("Tail", "tail", 0.2 + 0.6 * $dreamy9, hats)
            p9 = Panel(["m9"], "dreamy", [wash9, wrong9, tail9])
            root = Patch([], [], [], [], [p9])
            """
        let fixed = """
            p9 = Panel(["m9"], "dreamy", [wash9, tail9])
            wrong9 = null
            """
        let (pipeline, store, _, log, writer, seen) = try make(replies: [reply, fixed])
        let outcome = await pipeline.summon(word)
        // Shown: the leader, then the tail. Never the fader on the wrong lane.
        #expect(seen().prefix(2).map(\.labels) == [["Dreamy"], ["Dreamy", "Tail"]])
        #expect(!seen().contains { $0.labels?.contains("Open") == true })
        // The whole reply did not pass, so nothing of it went live; the preview was cleared for the repair.
        #expect(log.tags.contains("gate ✗") && log.tags.contains("repair 1"))
        #expect(seen().contains(Seen(labels: nil, done: 6)), "\(seen())")
        #expect(writer.requests.count == 2)
        _ = (outcome, store)
        #expect(pipeline.preview == nil)
    }

    @Test func fadersWrittenInsideThePanelAreShownWhenThePanelsLineIsWhole() async throws {
        let (pipeline, _, _, _, _, seen) = try make(replies: [WordReplies.dreamy])
        #expect(await pipeline.summon(word) == .written(by: "recorded-writer"))
        // Three as statements of their own, one after another; the fourth is written in the panel.
        #expect(seen().map(\.labels) == [["Dreamy"], ["Dreamy", "Tail"], ["Dreamy", "Tail", "Decay"], ["Dreamy", "Tail", "Decay", "Low-pass"], nil])
    }

    @Test func aWordTakenAwayMidReplyShowsNothingMore() async throws {
        let (pipeline, store, _, _, _, seen) = try make(replies: [Self.dreamy], chunkDelay: .milliseconds(4))
        var pending = true
        let onPreview = pipeline.onPreview
        pipeline.onPreview = { mark, preview in
            onPreview?(mark, preview)
            if preview?.controls.count == 1 { pending = false }   // taken away once the first fader shows
        }
        let outcome = await pipeline.beginSummon(word, isPending: { pending })()
        #expect(outcome == .unchanged(reason: "cancelled"))
        #expect(seen().map(\.labels) == [["Dreamy"], nil])
        #expect(store.config.panels.isEmpty && pipeline.preview == nil)
    }

    @Test func theFirstFaderIsSeenLongBeforeTheReplyEnds() async throws {
        // Counted in pieces of the reply, not in time: the leader's line is whole a third of the way in.
        let (pipeline, _, _, log, _, _) = try make(replies: [Self.dreamy])
        func pieces() -> Int { log.events.filter { if case .chunk = $0 { true } else { false } }.count }
        var first: Int?
        pipeline.onPreview = { if $1 != nil, first == nil { first = pieces() } }
        await pipeline.summon(word)
        let shown = try #require(first)
        #expect(shown * 3 <= pieces() + 2, "first fader after \(shown) of \(pieces()) pieces")
    }

    // MARK: A small request

    @Test func aWordIsAskedWithNoThinking_aCappedReply_andTheSmallPrompt() async throws {
        let (pipeline, _, _, _, writer, _) = try make(replies: [Self.dreamy])
        let configuration = WriterConfiguration()
        #expect(configuration.wordEffort == "none" && configuration.wordMaxOutputTokens == 600)
        pipeline.wordEffort = configuration.wordEffort
        pipeline.wordMaxOutputTokens = configuration.wordMaxOutputTokens
        await pipeline.summon(word)
        let sent = try #require(writer.requests.first)
        #expect(sent.effort == "none" && sent.maxOutputTokens == 600)
        #expect(sent.system == OrphneLibrary.panelPrompt)

        // The transport sends them in place of its own setting, for this request only.
        let transport = OpenAIResponsesTransport(apiKey: { "k" })
        let body = transport.body(for: sent)
        #expect((body["reasoning"] as? [String: String]) == ["effort": "none"])
        #expect(body["max_output_tokens"] as? Int == 600)
        let mark = transport.body(for: WriterRequest(system: "S", turns: []))
        #expect((mark["reasoning"] as? [String: String]) == ["effort": "low"] && mark["max_output_tokens"] as? Int == 8000)
    }

    @Test func aMarkIsStillAskedWithTheWholePrompt_atTheWritersOwnEffort() async throws {
        let (store, toy) = try toyStore()
        let writer = RecordedTransport(replies: [pieces(Programs.roll)])
        let pipeline = MarkPipeline(store: store, api: toy, transport: writer, timing: .patient, emit: { _ in })
        pipeline.wordEffort = "none"
        pipeline.wordMaxOutputTokens = 600
        await pipeline.run(Requests.roll)
        let sent = try #require(writer.requests.first)
        #expect(sent.system == OrphneLibrary.systemPrompt && sent.effort == nil && sent.maxOutputTokens == nil)
    }

    @Test func thePanelPromptIsSmall_fromTheSameSpec_andSaysLeaderFirst() throws {
        let prompt = OrphneLibrary.panelPrompt
        #expect(prompt.count * 2 < OrphneLibrary.systemPrompt.count + 2000, "\(prompt.count) of \(OrphneLibrary.systemPrompt.count)")
        #expect(prompt.count < 7500)
        // Still long enough for a provider's prompt cache (1,024 tokens: some 4,000 characters).
        #expect(prompt.count > 4500)
        // Only what a panel is made of, in the library's own words.
        for name in ["Patch", "Fader", "Toggle", "Panel"] { #expect(prompt.contains("\n\(name)(")) }
        for name in ["Stutter", "Lane", "Ink", "Ramp", "Pin"] { #expect(!prompt.contains("\n\(name)(")) }
        let whole = OrphneLibrary.systemPrompt.split(separator: "\n").map(String.init)
        for name in ["Fader", "Toggle", "Panel"] {
            let line = try #require(whole.first { $0.hasPrefix("\(name)(") })
            #expect(prompt.contains(line), "the same signature and description as the whole prompt has")
        }
        // Leader first, root last: none of the generator's advice to write root first is left.
        #expect(prompt.contains("the leading $variable, the leading Fader"))
        #expect(!prompt.contains("FIRST line") && !prompt.contains("Hoisting"))
        #expect(prompt.contains("## Examples") && prompt.contains("root = Patch([], [], [], [], [p9])") && prompt.contains("root = Patch([], [], [], [], [p4])")
                && prompt.contains("root = Patch([], [], [], [], [p2])"), "three examples")
        // Up is more of the word, also for a word that takes something away.
        #expect(prompt.contains("Up is always more of the word") && prompt.contains("dark2 = Fader(\"Murky\", \"lpf\", 1 - 0.5 * $murky2)"))
    }

    /// The panel prompt's examples are checked by the gate and the word rules, on a canvas with its own sends.
    @Test func thePanelPromptsExamplesPass() throws {
        let options = try JSONSerialization.jsonObject(with: Data(contentsOf: PackagePaths.promptFolder.appendingPathComponent("prompt-options.json")))
        let panel = try #require((options as? [String: Any])?["panel"] as? [String: Any])
        let examples = try #require(panel["examples"] as? [[String]])
        #expect(examples.count == 3)
        let base = Gate().check(Programs.a, base: nil, canvas: demoCanvas)
        for (example, about) in zip(examples, [(mark: "m9", word: "dreamy", lane: "hat", panel: "p9", suffix: "9", values: [0.6, 0.28, 0.7, 0.75]),
                                              (mark: "m4", word: "angry", lane: "kick", panel: "p4", suffix: "4", values: [0.5, 0.15, 1.3]),
                                              (mark: "m2", word: "murky", lane: "snare", panel: "p2", suffix: "2", values: [0.7, 0.34])]) {
            var canvas = demoCanvas
            canvas.canvasTargets = [.room, .delay, .lpf, .hpf, .drive, .roomSize]
            let word = SummonRequest(id: about.mark, word: about.word, span: BeatSpan(from: 5, to: 6), lane: about.lane)
            canvas.description.marks.append(word.mark)
            let text = example.dropFirst().joined(separator: "\n")
            let result = Gate().check(text, base: base.program, canvas: canvas)
            #expect(result.passed, "\(about.word): \(result.messages)")
            let values = result.config?.controls.filter { $0.panel == about.panel }.map(\.value) ?? []
            #expect(values.count == about.values.count && zip(values, about.values).allSatisfy { abs($0 - $1) < 1e-9 }, "\(values)")
            #expect(SummonRules.issues(in: ProgramText.statements(in: text), request: word, panel: about.panel, suffix: about.suffix,
                                       program: ProgramText.statements(in: base.program ?? "")).isEmpty)
            // No example goes against its own word.
            let patch = ProgramText.statements(in: text)
            let tried = SummonDirection.corrected(patch, word: about.word, choices: []) { values in
                var state = ProgramState()
                for (name, value) in values { state[name] = .number(value) }
                let at = Gate().check(text, base: base.program, state: state, canvas: canvas)
                return at.config.map { Dictionary($0.controls.map { ($0.id, $0.value) }, uniquingKeysWith: { first, _ in first }) }
            }
            #expect(tried.turned.isEmpty, "\(about.word): \(tried.turned)")
            // Leader first: the second line is a fader, so it can be shown two lines in.
            #expect(example[1].hasPrefix("$\(about.word)") && example[2].contains("= Fader(\"\(about.word.capitalized)\""))
        }
    }

    // MARK: What a reply cost

    @Test func aFinishedReplySaysWhatItCost_andHowMuchCameFromTheCache() throws {
        let line = #"data: {"type":"response.completed","response":{"model":"gpt-5.6-terra","usage":{"input_tokens":1840,"input_tokens_details":{"cached_tokens":1536},"output_tokens":190,"output_tokens_details":{"reasoning_tokens":0}}}}"#
        #expect(ResponsesStreamEvent.parse(line: line)
                == .completed(model: "gpt-5.6-terra", usage: WriterUsage(input: 1840, cached: 1536, output: 190, reasoning: 0)))
        #expect(ResponsesStreamEvent.parse(line: #"data: {"type":"response.completed","response":{"model":"m"}}"#) == .completed(model: "m", usage: nil))
    }
}
