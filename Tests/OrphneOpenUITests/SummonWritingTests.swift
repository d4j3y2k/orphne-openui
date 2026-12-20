import Foundation
import Testing
@testable import OrphneOpenUI

// A word the table does not know: the cloud writer writes its panel. Every writer here is a recorded one: no
// model and no network.

enum WordReplies {
    /// "dreamy" over the hats: one leading fader, two that follow it, and one of its own.
    static let dreamy = """
        $dreamy9 = 0.6
        $dark9 = 0.7
        wash9 = Fader("Dreamy", "room", $dreamy9, hats)
        tail9 = Fader("Tail", "tail", 0.2 + 0.6 * $dreamy9, hats)
        long9 = Fader("Decay", "decay", 0.4 + 0.5 * $dreamy9, hats)
        p9 = Panel(["m9"], "dreamy", [wash9, tail9, long9, Fader("Low-pass", "lpf", $dark9, hats)])
        root = Patch([], [], [], [], [p9])
        """

    /// "punchier" over the kick: two plain faders, each on one of the kick's own targets.
    static let punchier = """
        $punch9 = 0.8
        $drive9 = 0.35
        p9 = Panel(["m9"], "punchier", [Fader("Punch", "punch", $punch9, kick), Fader("Bite", "tone", $drive9, kick)])
        root = Patch([], [], [], [], [p9])
        """

    /// A writer once added a switch that changed which parameter the "punchier" fader controlled.
    /// The host only offers faders with a fixed target.
    static let punchierWithASwitch = """
        $punch9 = 0.8
        $drive9 = 0.35
        $hard9 = false
        p9 = Panel(["m9"], "punchier", [Fader("Punch", "punch", $punch9, kick), Fader("Bite", $hard9 ? "drive" : "tone", $drive9, kick), Toggle("Hard", $hard9)])
        root = Patch([], [], [], [], [p9])
        """
}

/// Whether the written word is still on the page: what `isPending` reads. A class on the main actor, so the
/// closure that reads it and the test that takes the word away share it safely.
@MainActor private final class Page {
    var hasWord = true
}

@MainActor @Suite struct SummonWritingTests {
    /// The toy with the written word m9 on its canvas, over `lane` at beats 5-6, and a recorded writer. With the
    /// patient timing, unless a test is about the timing: a busy machine never takes its writer for a slow one.
    func make(lane: String?, replies: [String], program: String = Programs.a, delay: Duration = .zero, chunkDelay: Duration = .zero,
              timing: MarkPipeline.Timing = .patient) throws
    -> (pipeline: MarkPipeline, store: ProgramStore, toy: ToyInstrument, log: EventLog, writer: RecordedTransport) {
        var canvas = ToyInstrument.demoCanvas
        canvas.marks.append(SummonRequest(id: "m9", word: "", span: BeatSpan(from: 5, to: 6), lane: lane).mark)
        let toy = ToyInstrument(canvas: canvas, strokes: ToyInstrument.demoStrokes)
        let store = try ProgramStore(program: program, api: toy, section: UUID())
        let log = EventLog()
        let writer = RecordedTransport(modelName: "recorded-writer", replies: replies.map { pieces($0) }, delay: delay, chunkDelay: chunkDelay)
        let pipeline = MarkPipeline(store: store, api: toy, transport: writer, timing: timing, emit: log.record)
        return (pipeline, store, toy, log, writer)
    }

    func request(_ word: String, lane: String?) -> SummonRequest {
        SummonRequest(id: "m9", word: word, span: BeatSpan(from: 5, to: 6), lane: lane)
    }

    // MARK: The two words

    @Test func dreamy_theWriterWritesALinkedPanel_itStreamsIn_andIsHeardAtTheNextBeat() async throws {
        let (pipeline, store, toy, log, writer) = try make(lane: "hat", replies: [WordReplies.dreamy])
        let before = toy.preview(store.config, section: store.section).filter { $0.lane == "hat" }

        let finish = pipeline.beginSummon(request("dreamy", lane: "hat"))
        // At once: the code view has the word's header and the writer's name, and nothing has changed yet.
        #expect(log.tags == ["start recorded-writer"])
        #expect(CodeViewState.replay(log.events).title == "\"dreamy\" · hat")
        #expect(store.config.panels.isEmpty)

        #expect(await finish() == .written(by: "recorded-writer"))
        #expect(writer.requests.count == 1)
        #expect(log.tags == ["start recorded-writer", "done $dreamy9", "done $dark9", "done wash9", "done tail9", "done long9", "done p9", "done root",
                             "gate ✓", "applied nextBeat"])
        #expect(log.events.contains { if case .chunk = $0 { true } else { false } }, "it streamed")

        // The panel: where the word was written, four controls, one of them leading two others.
        #expect(store.config.panels == [.init(id: "p9", marks: ["m9"], title: "dreamy", controls: ["wash9", "tail9", "long9", "p9.4"])])
        let controls = store.controls.filter { $0.panel == "p9" }
        #expect(controls.map(\.label) == ["Dreamy", "Tail", "Decay", "Low-pass"])
        #expect(controls.map(\.follows) == [false, true, true, false])
        #expect(controls.map(\.value) == [0.6, 0.56, 0.7, 0.7])
        #expect(store.current.author == .model("recorded-writer"))

        // The word is heard: the hats are in a room now, with a longer tail.
        let after = toy.preview(store.config, section: store.section).filter { $0.lane == "hat" }
        #expect(before.allSatisfy { ($0.values["room"] ?? 0) != 0.6 })
        #expect(after.allSatisfy { $0.values["room"] == 0.6 && $0.values["tail"] == 0.56 && $0.values["decay"] == 0.7 && $0.values["lpf"] == 0.7 })
        // And nothing of the kick's.
        #expect(toy.preview(store.config, section: store.section).filter { $0.lane == "kick" }.allSatisfy { $0.values["room"] != 0.6 })

        // One undo takes the whole panel back.
        #expect(pipeline.undo())
        #expect(store.config.panels.isEmpty && store.program == Programs.a)
    }

    @Test func dreamy_theLeadingFaderPlaysTheOthers_withNoModelCall() async throws {
        let (pipeline, store, toy, _, writer) = try make(lane: "hat", replies: [WordReplies.dreamy])
        await pipeline.summon(request("dreamy", lane: "hat"))
        let program = store.program
        let moved = toy.controlMoves.count

        #expect(store.setValue(.number(1), for: "$dreamy9"))
        #expect(store.lastMove == .evaluated, "one evaluation of a kept parse, not the gate")
        #expect(store.controls.filter { $0.panel == "p9" }.map(\.value) == [1, 0.8, 0.9, 0.7])
        // The followers are set as directly as the leader.
        #expect(toy.controlMoves.dropFirst(moved).map { "\($0.id) \($0.value)" } == ["wash9 1.0", "tail9 0.8", "long9 0.9"])
        #expect(toy.preview(store.config, section: store.section).filter { $0.lane == "hat" }.allSatisfy { $0.values["tail"] == 0.8 })
        #expect(store.program == program && writer.requests.count == 1)

        // A follower has no variable: it cannot be moved by hand, and the fader of its own moves alone.
        #expect(store.setValue(.number(0.2), for: "") == false)
        #expect(store.setValue(.number(0.3), for: "$dark9"))
        #expect(store.lastMove == .direct)
        #expect(store.controls.filter { $0.panel == "p9" }.map(\.value) == [1, 0.8, 0.9, 0.3])

        // The code card, while the leader is held: every line that reads it, each with what it comes to.
        var code = CodeViewState()
        let follow = try #require(code.follow("$dreamy9", in: store.program))
        code.apply(follow)
        code.apply(.controlMoved(variable: "$dreamy9", value: .number(1)))
        code.apply(try #require(code.evaluations(in: store.config)))
        #expect(code.rows.map(\.name) == ["$dreamy9", "wash9", "tail9", "long9"])
        #expect(code.rows.map(\.annotation) == ["▸ 1 (you)", "▸ 1.00", "▸ 0.80", "▸ 0.90"])
    }

    @Test func punchier_plainFadersOnTheTargetsOffered() async throws {
        let (pipeline, store, toy, log, _) = try make(lane: "kick", replies: [WordReplies.punchier])
        #expect(await pipeline.summon(request("punchier", lane: "kick")) == .written(by: "recorded-writer"))
        #expect(log.tags.suffix(2) == ["gate ✓", "applied nextBeat"])
        let controls = store.controls.filter { $0.panel == "p9" }
        #expect(controls.map(\.label) == ["Punch", "Bite"])
        #expect(controls.map(\.value) == [0.8, 0.35])
        #expect(store.config.controls.map(\.kind) == [.fader(target: .punch, lane: "kick"), .fader(target: .tone, lane: "kick")])
        let kick = { toy.preview(store.config, section: store.section).filter { $0.lane == "kick" } }
        #expect(kick().allSatisfy { $0.values["punch"] == 0.8 && $0.values["tone"] == 0.35 })
    }

    /// A word's panel is made of the controls the instrument already has: faders on the targets offered. A switch
    /// that points a fader somewhere else, or a target worked out in an expression, is sent back before the gate,
    /// shown nowhere meanwhile, and the repaired panel goes live.
    @Test func aSwitch_orATargetWorkedOut_isSentBack_andThePanelIsMadeOfTheControlsTheInstrumentHas() async throws {
        let fix = """
            p9 = Panel(["m9"], "punchier", [Fader("Punch", "punch", $punch9, kick), Fader("Bite", "tone", $drive9, kick)])
            """
        let (pipeline, store, _, log, writer) = try make(lane: "kick", replies: [WordReplies.punchierWithASwitch, fix])
        #expect(await pipeline.summon(request("punchier", lane: "kick")) == .written(by: "recorded-writer"))
        #expect(writer.requests.count == 2)
        let repair = try #require(writer.requests.last?.turns.last?.text)
        #expect(repair.contains("a written word's panel has no Toggle"), "\(repair)")
        #expect(repair.contains("a fader drives one of the targets offered, named in quotes, not $hard9 ? \"drive\" : \"tone\""), "\(repair)")
        #expect(log.tags.contains("repair 1") && log.tags.suffix(2) == ["gate ✓", "applied nextBeat"])
        #expect(store.config.controls.map(\.kind) == [.fader(target: .punch, lane: "kick"), .fader(target: .tone, lane: "kick")])

        // A target the request did not offer is sent back too, though the gate would take it.
        let offered = [SummonPrompt.Choice(.punch, value: 0.5), SummonPrompt.Choice(.tone, value: 0.5)]
        #expect(SummonRules.offered(#"Fader("Snap", "punch", $a9, kick)"#, choices: offered).isEmpty)
        #expect(SummonRules.offered(#"Fader("Wash", "room", $a9)"#, choices: offered) == ["\"room\" was not offered here: a fader drives one of punch, tone"])
        #expect(SummonRules.offered(#"Panel(["m9"], "w", [Fader("Snap", "punch", $a9, kick), Toggle("Hard", $h9)])"#, choices: offered).count == 1)
    }

    // MARK: What the writer is told

    @Test func theRequestListsOnlyWhatTheLaneReallyHas_andSaysWhatToWrite() async throws {
        let (pipeline, _, toy, _, writer) = try make(lane: "kick", replies: [WordReplies.punchier])
        await pipeline.summon(request("punchier", lane: "kick"))
        let sent = try #require(writer.requests.first)
        #expect(sent.system == OrphneLibrary.panelPrompt, "the small prompt, generated from the same library spec")
        let text = try #require(sent.turns.first?.text)
        #expect(text.hasPrefix("The word \"punchier\", mark m9, written over the kick lane. Name the panel p9, and end every other new name with 9."))
        #expect(text.hasSuffix("Write `p9 = Panel([\"m9\"], \"punchier\", [...])` and its controls, then `root = Patch([], [], [], [], [p9])`."))
        #expect(text.contains("- The kick lane's own (fourth argument `kick`):"))
        // The kick takes no `open` or `metal` (they are a hat's); it has punch. Each target says what it does.
        let kicks = Set(toy.availableTargets(lane: "kick").map(\.rawValue))
        #expect(kicks.contains("punch") && !kicks.contains("open"))
        let lines = text.split(separator: "\n").map(String.init)
        #expect(lines.contains("  punch, now 0.5: the snap of the attack"))
        #expect(lines.contains("  gain (0-2), now 1: the lane's volume, 1 as drawn"))
        #expect(lines.contains("  swing (0-100), now 0: how late the off-beats play, in ms"))
        #expect(!lines.contains { $0.hasPrefix("  open") || $0.hasPrefix("  velocity") })
        // It is short: the program is not sent, and the rules are the system prompt's.
        #expect(!text.contains("root = Patch([hats") && !text.contains("Lane("))
        #expect(text.count < 1500, "\(text.count)")
    }

    @Test func aTargetTheInstrumentDoesNotPlayYetIsNotOffered() async throws {
        let (pipeline, _, _, _, writer) = try make(lane: "kick", replies: [WordReplies.punchier])
        pipeline.plays = { target, lane in target != .punch && lane == "kick" }
        await pipeline.summon(request("punchier", lane: "kick"))
        let text = try #require(writer.requests.first?.turns.first?.text)
        let lines = text.split(separator: "\n").map(String.init)
        #expect(!lines.contains { $0.hasPrefix("  punch") } && lines.contains { $0.hasPrefix("  tone") })
        #expect(!text.contains("snap of the attack"))
    }

    // MARK: Repair

    @Test func aPanelTheGateRejectsGetsOneRepairTurn_andTheRepairedPanelGoesLive() async throws {
        // First try: a follower that leaves its range. (A target the kick was not offered, `open`, is sent back
        // before the gate: `aSwitch_orATargetWorkedOut_isSentBack…`.)
        let bad = """
            $punch9 = 0.8
            snap9 = Fader("Snap", "punch", $punch9, kick)
            body9 = Fader("Body", "tone", 0.6 + 0.6 * $punch9, kick)
            p9 = Panel(["m9"], "punchier", [snap9, body9])
            root = Patch([], [], [], [], [p9])
            """
        let fix = """
            body9 = Fader("Body", "tone", 0.3 + 0.6 * $punch9, kick)
            """
        let (pipeline, store, _, log, writer) = try make(lane: "kick", replies: [bad, fix])
        #expect(await pipeline.summon(request("punchier", lane: "kick")) == .written(by: "recorded-writer"))
        #expect(log.tags.filter { !$0.hasPrefix("done") && !$0.hasPrefix("bad") } == ["start recorded-writer", "gate ✗", "repair 1", "gate ✓", "applied nextBeat"])
        #expect(writer.requests.count == 2)
        let repair = try #require(writer.requests.last?.turns.last?.text)
        #expect(repair.contains("body9") && repair.contains("is outside 0-1"), "\(repair)")
        // The lines that were right still count: only the one that was wrong was sent again.
        #expect(store.controls.filter { $0.panel == "p9" }.map(\.value) == [0.8, 0.78])
        #expect(store.versions.count == 2, "the rejected try left no version")
    }

    @Test func whatIsNotAPanelIsSentBack_beforeTheGateSeesIt() async throws {
        // A reading, a change to a lane, and a deletion: none of them is a word's to write.
        let bad = """
            $punch9 = 0.8
            hats = Lane("hat", "eighth", 1)
            indigo = null
            r9 = Accent(["m9"], "hit harder", kick, 5, 6, $punch9)
            root = Patch([], [], [], [r9], [])
            """
        let (pipeline, store, _, log, writer) = try make(lane: "kick", replies: [bad, WordReplies.punchier])
        let program = store.program
        #expect(await pipeline.summon(request("punchier", lane: "kick")) == .unchanged(reason: "hats: it is already in the program: a written word changes nothing that is there [word]"))
        #expect(store.program == program && store.versions.count == 1)
        let repair = try #require(writer.requests.last?.turns.last?.text)
        for line in ["hats: it is already in the program", "indigo: a written word only adds", "r9: a written word's patch holds $variables, Faders and one Panel",
                     "there is no panel: write `p9 = Panel([\"m9\"], \"punchier\", [...])`"] {
            #expect(repair.contains(line), "\(line)")
        }
        // The second reply re-declares $punch9 from the first: still one word, one panel, but the lane and the
        // deletion are still in the accumulated patch, so it is turned down. Nothing changed, and it says why.
        #expect(log.tags.last == "rejected")
        #expect(pipeline.lastOffer == SummonOffer(mark: "m9", word: "punchier", why: .failed("hats: it is already in the program: a written word changes nothing that is there [word]"),
                                                  closest: "punch"))
    }

    // MARK: No writer to reach

    @Test func offline_nothingIsSent_itSaysSo_andOffersTheNearestKnownWord() async throws {
        let (pipeline, store, _, log, writer) = try make(lane: "hat", replies: [WordReplies.dreamy])
        pipeline.isOffline = true
        let finish = pipeline.beginSummon(request("dreamy", lane: "hat"))
        // All of it at once: there is nothing to wait for.
        #expect(log.tags == ["start recorded-writer", "rejected"])
        #expect(pipeline.lastOffer == SummonOffer(mark: "m9", word: "dreamy", why: .offline, closest: "reverb"))
        #expect(pipeline.lastOffer?.text == "“dreamy” needs the cloud writer, and the iPad is offline")
        #expect(await finish() == .unchanged(reason: "the iPad is offline, and \"dreamy\" needs the cloud writer"))
        #expect(writer.requests.isEmpty && store.versions.count == 1)

        // The offered word is one the table knows: it summons at once, offline, with no writer.
        #expect(await pipeline.summon(request("reverb", lane: "hat")) == .onDevice(reason: nil))
        #expect(store.config.panels.map(\.title) == ["reverb"] && writer.requests.isEmpty)
        #expect(pipeline.lastOffer == nil)
    }

    @Test func withNoWriterSetUp_theNearestKnownWordIsOffered() async throws {
        let (pipeline, store, _, log, _) = try make(lane: "kick", replies: [])
        pipeline.transport = nil
        #expect(await pipeline.summon(request("punchier", lane: "kick")) == .unchanged(reason: "no controls for \"punchier\""))
        #expect(pipeline.lastOffer == SummonOffer(mark: "m9", word: "punchier", why: .noWriter, closest: "punch"))
        #expect(log.events.isEmpty && store.versions.count == 1)
    }

    @Test func theNearestKnownWord() {
        #expect(SummonLexicon.closest(to: "dreamy") == "reverb")
        #expect(SummonLexicon.closest(to: "Underwater") == "filter")
        #expect(SummonLexicon.closest(to: "wider") == "reverb")
        #expect(SummonLexicon.closest(to: "punchier") == "punch")
        #expect(SummonLexicon.closest(to: "darkest") == "darker")
        // A word the table knows needs no offer, and a word near nothing gets none.
        #expect(SummonLexicon.closest(to: "darker") == nil)
        #expect(SummonLexicon.closest(to: "banana") == nil)
        #expect(SummonLexicon.closest(to: "dr") == nil)
        // Every word offered is one the table summons.
        for (word, idea) in SummonLexicon.near {
            #expect(SummonLexicon.match(word, isRealWord: { _ in true }) == nil, "\(word) is in the table: it needs no entry here")
            #expect(SummonLexicon.ideas.contains { $0.name == idea }, "\(idea)")
        }
    }

    // MARK: While it is being written

    /// The writer would take an hour to start; the word's allowance is 200 ms here, on the device's own clock. The
    /// test measures no time, so a busy machine cannot fail it. Were the writer waited for, the time limit would end
    /// the test.
    @Test(.timeLimit(.minutes(10))) func aWriterThatNeverStarts_isGivenUpOn_andTheWordIsOffered() async throws {
        let (pipeline, store, _, log, _) = try make(lane: "hat", replies: [WordReplies.dreamy], delay: .seconds(3600),
                                                    timing: .init(stall: .milliseconds(80), wordStart: .milliseconds(200)))
        #expect(await pipeline.summon(request("dreamy", lane: "hat")) == .unchanged(reason: "the writer took too long"))
        #expect(log.tags == ["start recorded-writer", "rejected"] && store.versions.count == 1)
        #expect(pipeline.lastOffer?.closest == "reverb")
    }

    /// A mark gives up on a writer that has not started after the stall (`MarkPipelineTests.aSlowWriterFallsBackToW0`).
    /// A word waits for its own allowance, and is given up on after it. The product's lengths, on a clock that moves
    /// only when the test moves it: a busy machine cannot fail the test.
    @Test(.timeLimit(.minutes(10))) func aWriterMayTakeLongerToStartOnAWord_thanToAnswerAboutAMark() async throws {
        let clock = ManualClock()
        let (pipeline, store, _, log, writer) = try make(lane: "hat", replies: [WordReplies.dreamy], delay: .seconds(3600),
                                                         timing: .init(clock: clock.stallClock))
        let finish = pipeline.beginSummon(request("dreamy", lane: "hat"))
        let word = Task { @MainActor in await finish() }
        while writer.requests.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        // Past a mark's stall time, before the word's allowance: two looks later, the writer is still waited for.
        clock.advance(by: .seconds(5))
        try await clock.waitForReads(2)
        #expect(log.tags == ["start recorded-writer"] && writer.cancelled == 0, "still waiting for its writer: \(log.tags)")
        // Past the word's allowance: given up on, and let go of.
        clock.advance(by: .seconds(7))
        #expect(await word.value == .unchanged(reason: "the writer took too long"))
        #expect(writer.cancelled == 1, "the writer is let go of, not left to finish")
        #expect(store.versions.count == 1 && log.tags == ["start recorded-writer", "rejected"])
    }

    @Test func aMarkDrawnWhileTheWordIsBeingWritten_keepsItsPlace_andThePanelStillArrives() async throws {
        let (pipeline, store, _, log, _) = try make(lane: "hat", replies: [WordReplies.dreamy], chunkDelay: .milliseconds(4))
        let finish = pipeline.beginSummon(request("dreamy", lane: "hat"))
        let word = Task { @MainActor in await finish() }
        try await Task.sleep(for: .milliseconds(40))
        // Meanwhile: a zigzag over the last beat of the hats, read on the iPad (the recorded writer has one reply).
        pipeline.transport = nil
        #expect(await pipeline.run(Requests.roll) == .onDevice(reason: nil))
        let rolled = store.program
        #expect(store.config.ops.count == 1 && store.config.panels.isEmpty)

        #expect(await word.value == .written(by: "recorded-writer"))
        #expect(store.config.ops.count == 1 && store.config.panels.map(\.id) == ["p9"], "the panel was added to the program as it is now")
        #expect(store.program != rolled)
        // The card went to the zigzag while it was drawn, and came back to the word when its panel was whole.
        let starts = log.events.compactMap { event -> String? in if case .patchStarted(let mark, _, _, _) = event { mark } else { nil } }
        #expect(starts == ["m9", "m7", "m9"])
        let code = CodeViewState.replay(log.events)
        #expect(code.title == "\"dreamy\" · hat")
        #expect(code.rows.map(\.name).contains("p9") && code.rows.allSatisfy { $0.status == .passed })
        // Two steps to undo, newest first.
        #expect(pipeline.undo() && store.config.panels.isEmpty && store.config.ops.count == 1)
    }

    @Test func aWordTakenAwayWhileItIsBeingWritten_summonsNothing() async throws {
        let (pipeline, store, _, log, _) = try make(lane: "hat", replies: [WordReplies.dreamy], chunkDelay: .milliseconds(3))
        let page = Page()
        let finish = pipeline.beginSummon(request("dreamy", lane: "hat"), isPending: { page.hasWord })
        let word = Task { @MainActor in await finish() }
        try await Task.sleep(for: .milliseconds(30))
        page.hasWord = false
        #expect(await word.value == .unchanged(reason: "cancelled"))
        #expect(store.versions.count == 1 && log.tags.last == "dropped")
    }

    /// The test measures no time, so a busy machine cannot fail it: the writer is let go of, and nothing more is shown.
    /// On the patient timing the writer is never cut off for time, so only taking the word away ends its reply early.
    @Test(.timeLimit(.minutes(10))) func aWordTakenAway_stopsItsReplyThere_nothingMoreReachesTheCodeView() async throws {
        // The reply, then 20,000 pieces of spaces, 40 ms apart: over 13 minutes if it were sent to its end, so only
        // letting the writer go ends it within the time limit.
        let (pipeline, store, _, log, writer) = try make(lane: "hat", replies: [WordReplies.dreamy + String(repeating: " ", count: 7 * 20_000)],
                                                         chunkDelay: .milliseconds(40))
        let all = writer.replies[0].count
        func chunks() -> Int { log.events.filter { if case .chunk = $0 { true } else { false } }.count }
        let page = Page()
        let finish = pipeline.beginSummon(request("dreamy", lane: "hat"), isPending: { page.hasWord })
        let word = Task { @MainActor in await finish() }
        while chunks() < 3 { try await Task.sleep(for: .milliseconds(5)) }
        let before = chunks()
        #expect(before < all, "\(before) of \(all): taken away before the reply's end")
        page.hasWord = false
        #expect(await word.value == .unchanged(reason: "cancelled"))
        #expect(chunks() <= before + 1, "\(chunks()) pieces shown, \(before) when it was taken away")
        #expect(store.versions.count == 1 && log.tags.last == "dropped" && pipeline.preview == nil)
        // The writer is let go of: at once when the pipeline's watch stops the reader, or as the reader lets go of the
        // stream, when a piece reached it after the word was gone. Were the reply read to its end, the time limit would
        // end the test.
        while writer.cancelled == 0 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(writer.cancelled == 1)
        // And nothing arrives afterwards.
        try await Task.sleep(for: .milliseconds(150))
        #expect(chunks() <= before + 1 && log.tags.last == "dropped")
    }

    /// The writer would take an hour to start, and on the patient timing the word waits for it however long it
    /// takes, so only noticing that the word is gone can end this. The test measures no time, so a busy machine
    /// cannot fail it. Were the writer waited for, the time limit would end the test.
    @Test(.timeLimit(.minutes(10))) func aWordTakenAwayBeforeItsWriterStarts_isNotWaitedFor() async throws {
        let (pipeline, store, _, log, writer) = try make(lane: "hat", replies: [WordReplies.dreamy], delay: .seconds(3600))
        let page = Page()
        let finish = pipeline.beginSummon(request("dreamy", lane: "hat"), isPending: { page.hasWord })
        let word = Task { @MainActor in await finish() }
        // Taken away once the writer has been asked, before it sends anything.
        while writer.requests.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        page.hasWord = false
        #expect(await word.value == .unchanged(reason: "cancelled"))
        #expect(writer.cancelled == 1, "the writer is let go of before it starts")
        #expect(store.versions.count == 1 && log.tags == ["start recorded-writer", "dropped"])
    }

    // MARK: Two words at once

    /// "dreamy" over the hats (m9) and "punchier" over the kick (m8), both with the writer at the same time.
    func makeTwo(first: String, second: String, chunkDelay: Duration) throws -> (pipeline: MarkPipeline, store: ProgramStore, log: EventLog) {
        var canvas = ToyInstrument.demoCanvas
        canvas.marks.append(SummonRequest(id: "m9", word: "", span: BeatSpan(from: 5, to: 6), lane: "hat").mark)
        canvas.marks.append(SummonRequest(id: "m8", word: "", span: BeatSpan(from: 1, to: 2), lane: "kick").mark)
        let toy = ToyInstrument(canvas: canvas, strokes: ToyInstrument.demoStrokes)
        let store = try ProgramStore(program: Programs.a, api: toy, section: UUID())
        let log = EventLog()
        let writer = RecordedTransport(modelName: "recorded-writer", replies: [pieces(first), pieces(second)], chunkDelay: chunkDelay)
        return (MarkPipeline(store: store, api: toy, transport: writer, timing: .patient, emit: log.record), store, log)
    }

    @Test func twoWordsWrittenAtOnce_eachKeepsItsOwnPreview_andOneFinishingLeavesTheOthersAlone() async throws {
        // The second reply is the shorter, so it lands first, while the first word is still arriving.
        let punchier8 = WordReplies.punchier.replacingOccurrences(of: "9", with: "8")
        let (pipeline, store, _) = try makeTwo(first: WordReplies.dreamy, second: punchier8, chunkDelay: .milliseconds(6))
        var gone: [String: Int] = [:]          // how often each word's preview went away…
        var lost: [String] = []                // …and whether one went before its word's panel was live
        pipeline.onPreview = { mark, preview in
            guard preview == nil else { return }
            gone[mark, default: 0] += 1
            if store.config.panels.contains(where: { $0.marks.contains(mark) }) == false { lost.append(mark) }
        }
        let dreamy = pipeline.beginSummon(request("dreamy", lane: "hat"))
        let punchier = pipeline.beginSummon(SummonRequest(id: "m8", word: "punchier", span: BeatSpan(from: 1, to: 2), lane: "kick"))
        let one = Task { @MainActor in await dreamy() }
        let two = Task { @MainActor in
            let outcome = await punchier()
            // "punchier" is live; "dreamy" is still arriving, and still shown as far as it has got.
            #expect(store.config.panels.map(\.id) == ["p8"])
            #expect(pipeline.previews["m9"]?.controls.isEmpty == false && pipeline.previews["m8"] == nil)
            return outcome
        }
        #expect(await two.value == .written(by: "recorded-writer"))
        #expect(await one.value == .written(by: "recorded-writer"))
        #expect(Set(store.config.panels.map(\.id)) == ["p8", "p9"])
        #expect(pipeline.previews.isEmpty && pipeline.preview == nil)
        #expect(lost.isEmpty, "a preview went before its word's panel was live: \(lost)")
        #expect(gone["m9"] == 1 && (gone["m8"] ?? 0) <= 1, "\(gone)")
    }

    @Test func twoWordsWrittenAtOnce_eachHasItsOwnNotes() async throws {
        // "dreamy" names the hats on the room, which is the whole canvas's: that is taken off, and noted for it
        // alone. The other reply is not a panel at all, twice: its word is offered the nearest one the table knows.
        let (pipeline, store, _) = try makeTwo(first: WordReplies.dreamy, second: "nothing = 1", chunkDelay: .milliseconds(3))
        let dreamy = pipeline.beginSummon(request("dreamy", lane: "hat"))
        let other = pipeline.beginSummon(SummonRequest(id: "m8", word: "punchier", span: BeatSpan(from: 1, to: 2), lane: "kick"))
        let one = Task { @MainActor in await dreamy() }
        let two = Task { @MainActor in await other() }
        _ = await (one.value, two.value)
        #expect(store.config.panels.map(\.id) == ["p9"])
        let (mine, theirs) = (pipeline.notes["m9"], pipeline.notes["m8"])
        #expect(mine?.offer == nil && theirs?.offer?.word == "punchier" && theirs?.offer?.mark == "m8")
        #expect(theirs?.widened.isEmpty == true && theirs?.turned.isEmpty == true)
        #expect(mine?.widened == pipeline.takeNotes(for: "m9").widened && pipeline.notes["m9"] == nil, "taken once")
    }

    @Test func aWordTheTableKnowsNeverReachesTheWriter() async throws {
        let (pipeline, store, _, log, writer) = try make(lane: "hat", replies: [WordReplies.dreamy])
        let finish = pipeline.beginSummon(request("sustain", lane: "hat"))
        #expect(await finish() == .onDevice(reason: nil))
        #expect(writer.requests.isEmpty && log.tags.first == "start on iPad")
        #expect(store.config.panels.map(\.title) == ["sustain"])
    }
}

// A fader that follows another: the one control with no variable of its own.

@Suite struct FollowerTests {
    var canvas: Gate.Canvas {
        var canvas = demoCanvas
        canvas.description.marks.append(SummonRequest(id: "m9", word: "", span: BeatSpan(from: 5, to: 6), lane: "hat").mark)
        return canvas
    }

    func panel(_ follower: String, start: String = "0.5") -> String {
        """
        $lead9 = \(start)
        lead9 = Fader("Lead", "room", $lead9, hats)
        \(follower)
        p9 = Panel(["m9"], "word", [lead9, tail9])
        root = Patch([], [], [], [], [p9])
        """
    }

    @Test func aFollowerIsAStatementOfItsOwn_computedFromAnothersVariable() throws {
        let gate = Gate()
        let good = gate.check(panel("tail9 = Fader(\"Tail\", \"tail\", 0.2 + 0.6 * $lead9, hats)"), base: Programs.a, canvas: canvas)
        #expect(good.passed, "\(good.messages)")
        let follower = try #require(good.config?.controls.first { $0.id == "tail9" })
        #expect(follower.variable == nil && follower.value == 0.5 && follower.panel == "p9")

        // A literal is still not a control: there is nothing to move it.
        let literal = gate.check(panel("tail9 = Fader(\"Tail\", \"tail\", 0.4, hats)"), base: Programs.a, canvas: canvas)
        #expect(literal.messages.contains { $0.hasPrefix("tail9: a control is bound to a $variable") }, "\(literal.messages)")
        // Written inside the panel, a computed fader has no line of its own to show its value on.
        let inside = """
            $lead9 = 0.5
            p9 = Panel(["m9"], "word", [Fader("Lead", "room", $lead9, hats), Fader("Tail", "tail", 0.2 + 0.6 * $lead9, hats)])
            root = Patch([], [], [], [], [p9])
            """
        #expect(gate.check(inside, base: Programs.a, canvas: canvas).messages.contains { $0.contains("A fader that follows another is a statement of its own") })
    }

    @Test func aFollowerStaysOnItsTravelWhereverItsLeaderGoes() {
        let gate = Gate()
        // Fine where the leader starts, past the end when the leader is all the way up.
        let high = gate.check(panel("tail9 = Fader(\"Tail\", \"tail\", 0.6 + 0.6 * $lead9, hats)", start: "0.5"), base: Programs.a, canvas: canvas)
        #expect(high.messages == ["tail9: value: 1.2 is outside 0-1 (with $lead9 = 1) [range]"], "\(high.messages)")
        let low = gate.check(panel("tail9 = Fader(\"Tail\", \"tail\", $lead9 - 0.3, hats)", start: "0.5"), base: Programs.a, canvas: canvas)
        #expect(low.messages == ["tail9: value: -0.3 is outside 0-1 (with $lead9 = 0) [range]"], "\(low.messages)")
        // It is held to its word like any fader of the panel.
        let reach = gate.check(panel("tail9 = Fader(\"Tail\", \"tone\", 0.2 + 0.6 * $lead9, kick)"), base: Programs.a, canvas: canvas)
        #expect(reach.messages.contains { $0.contains("kick is not a lane its word m9 lies over") }, "\(reach.messages)")
    }
}
