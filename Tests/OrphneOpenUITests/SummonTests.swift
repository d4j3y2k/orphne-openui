import Foundation
import Testing
@testable import OrphneOpenUI

// Summon: one written word, with no mark beside it, summons the controls for an idea where it was written.
// No model and no network anywhere here: a known word is a table lookup, and a router is a recorded one.

@Suite struct SummonLexiconTests {
    @Test func everyWordInTheTableMeansItsIdea() {
        for idea in SummonLexicon.ideas {
            for word in idea.words {
                #expect(SummonLexicon.match(word)?.idea.name == idea.name, "\(word)")
            }
        }
    }

    @Test func nearMissesStillMatch() {
        func idea(_ written: String) -> String? { SummonLexicon.match(written)?.idea.name }
        #expect(idea("Sustain") == "sustain")
        #expect(idea(" sustain. ") == "sustain")
        #expect(idea("sustained") == "sustain")
        #expect(idea("filters") == "filter")
        #expect(idea("sustian") == "sustain")   // two letters swapped: one edit
        #expect(idea("filtr") == "filter")
        #expect(idea("distorsion") == "drive")  // eight letters or more: two edits
        #expect(idea("sust") == "sustain")      // a prefix only one idea has
        #expect(SummonLexicon.match("sustian") == .init(idea: SummonLexicon.ideas[0], word: "sustain", distance: 1))
    }

    @Test func whatIsNotAWordInTheTableMatchesNothing() {
        for written in ["", "a", "ok", "the", "xyz", "wobble", "banana", "dr", "lon"] {
            #expect(SummonLexicon.match(written) == nil, "\(written)")
        }
        // Four letters are too few to guess at: "loud" is in the table, "lout" is not "loud".
        #expect(SummonLexicon.match("lout") == nil)
        // A real word is never a misspelling of another: "light" is left for a router, not read as "tight".
        #expect(SummonLexicon.match("light")?.word == "tight")
        #expect(SummonLexicon.match("light", isRealWord: { $0 == "light" }) == nil)
        // The checker does not get in the way of the table's own words, or of a true misspelling.
        #expect(SummonLexicon.match("tight", isRealWord: { _ in true })?.idea.name == "sustain")
        #expect(SummonLexicon.match("sustian", isRealWord: { _ in false })?.idea.name == "sustain")
    }

    @Test func aShortPhraseGivesItsFirstWordThatMeansSomething() {
        func word(_ phrase: String) -> String? { SummonLexicon.match(phrase: phrase)?.word }
        #expect(word("more swing here") == "swing")
        #expect(word("open the hats") == "open")
        #expect(word("Louder!") == "louder")
        #expect(SummonLexicon.match(phrase: "more swing here")?.match.idea.name == "swing")
        #expect(word("sustian") == "sustian")           // one word: misspellings as before
        #expect(word("stutter this") == nil)
        #expect(word("the sustian please") == nil)      // in a phrase, only words of the table
        #expect(word("less") == nil)
    }

    @Test func anotherCandidateOfTheReaderCountsOnlyAsAWordOfTheTable() {
        // PencilKit's other candidates: a word itself or with a plain ending, never a near miss or a start of one.
        #expect(SummonLexicon.readExactly(phrase: "delay")?.match.idea.name == "delay")
        #expect(SummonLexicon.readExactly(phrase: "Filters")?.match.idea.name == "filter")
        #expect(SummonLexicon.readExactly(phrase: "delay 100")?.value?.percent == 100)
        #expect(SummonLexicon.readExactly(phrase: "more swing here")?.word == "swing")
        for written in ["sustian", "filtr", "sust", "delya", "today", "banana", "ix", "", "1/0"] {
            #expect(SummonLexicon.readExactly(phrase: written) == nil, "\(written)")
        }
        // The first reading is still read as before: a misspelling and a start count there.
        #expect(SummonLexicon.read(phrase: "sustian")?.match.idea.name == "sustain")
        #expect(SummonLexicon.read(phrase: "sust")?.match.idea.name == "sustain")
    }

    @Test func noIdeaSummonsVelocity() {
        // A velocity fader would replace every drawn height the moment it appeared.
        #expect(SummonLexicon.ideas.allSatisfy { !$0.targets.contains(.velocity) && !$0.targets.isEmpty && $0.targets.count <= W0Templates.summonFaders })
    }
}

@MainActor @Suite struct SummonTests {
    /// The toy with one more drawn mark on its canvas: the written word m9, over `lane` at beats 5-6.
    func make(lane: String?, program: String = Programs.a, router: (any SummonRouter)? = nil, stall: Duration = .seconds(4),
              words: [String] = ["m9"]) throws -> (pipeline: MarkPipeline, store: ProgramStore, toy: ToyInstrument, log: EventLog) {
        var canvas = ToyInstrument.demoCanvas
        for id in words { canvas.marks.append(SummonRequest(id: id, word: "", span: BeatSpan(from: 5, to: 6), lane: lane).mark) }
        let toy = ToyInstrument(canvas: canvas, strokes: ToyInstrument.demoStrokes)
        let store = try ProgramStore(program: program, api: toy, section: UUID())
        let log = EventLog()
        let pipeline = MarkPipeline(store: store, api: toy, timing: .init(stall: stall), emit: log.record)
        pipeline.router = router
        return (pipeline, store, toy, log)
    }

    func request(_ word: String, lane: String?, id: String = "m9") -> SummonRequest {
        SummonRequest(id: id, word: word, span: BeatSpan(from: 5, to: 6), lane: lane)
    }

    /// What a hit sounds like apart from the values a fader reports.
    func sound(_ hits: [HitSummary]) -> [String] {
        hits.map { "\($0.lane) \($0.beat) \($0.sub) \($0.velocity) \($0.gain)" }
    }

    // MARK: The instant path

    @Test func aFullCanvasOnlyPutsAwayAPanelWhenANewWordCanGoLive() async throws {
        let (pipeline, store, _, _) = try make(lane: "hat", words: (9...13).map { "m\($0)" })
        for id in 10...13 {
            _ = await pipeline.summon(request("louder", lane: "hat", id: "m\(id)"))
        }
        #expect(store.config.panels.count == 4)
        let fifth = request("dreamy", lane: "hat")
        var commits = 0
        store.panelOverflow = {
            ("p10", "full", { commit in
                commits += 1
                return commit()
            })
        }
        // A new reading of a word that is already there has its own slot.
        _ = await pipeline.summon(request("sustain", lane: "hat", id: "m10"))
        #expect(store.config.panels.contains { $0.id == "p10" && $0.title == "sustain" })
        #expect(commits == 0)
        let before = store.config
        let version = store.current.id
        pipeline.transport = RecordedTransport(modelName: "recorded", replies: [pieces(WordReplies.dreamy)])
        let finish = pipeline.beginSummon(fifth)
        #expect(commits == 0)
        #expect(store.current.id == version)
        let outcome = await finish()
        #expect(outcome == .written(by: "recorded"))
        #expect(commits == 1)
        #expect(Set(store.config.panels.map(\.id)) == ["p9", "p11", "p12", "p13"])
        #expect(pipeline.undo())
        #expect(store.current.id == version)
        #expect(store.config == before)
    }

    @Test func aReplacementOverTheControlLimitKeepsAllFourPanels() async throws {
        let (pipeline, store, _, _) = try make(lane: "hat", words: (9...13).map { "m\($0)" })
        for id in 10...13 {
            _ = await pipeline.summon(request("sustain", lane: "hat", id: "m\(id)"))
        }
        #expect(store.config.controls.count == 12)
        let before = store.config
        let version = store.current.id
        store.panelOverflow = {
            ("p10", "full", { _ in Issue.record("no commit until the whole panel fits"); return false })
        }
        let reply = pieces(WordReplies.dreamy)
        pipeline.transport = RecordedTransport(modelName: "recorded", replies: [reply, reply])
        let outcome = await pipeline.summon(request("dreamy", lane: "hat"))
        #expect(outcome == .unchanged(reason: "full [cap]"))
        #expect(store.current.id == version)
        #expect(store.config == before)
    }

    @Test func sustainOnTheHatsSummonsDecayTailAndRoom() async throws {
        let (pipeline, store, toy, log) = try make(lane: "hat")
        let before = toy.liveHits()
        let outcome = await pipeline.summon(request("sustain", lane: "hat"))
        #expect(outcome == .onDevice(reason: nil))
        #expect(store.program.contains("""
            $decay9 = 0.5
            $tail9 = 0.5
            $room9 = 0.5
            p9 = Panel(["m9"], "sustain", [Fader("Decay", "decay", $decay9, hats), Fader("Tail", "tail", $tail9, hats), Fader("Room", "room", $room9, hats)])
            """), "\(store.program)")
        #expect(store.program.contains("root = Patch([hats, kick], [indigo], [], [], [p9])"))
        #expect(log.tags == ["start on iPad", "done $decay9", "done $tail9", "done $room9", "done p9", "done root", "gate ✓", "applied nextBeat"])
        #expect(toy.history.last?.moment == .nextBeat)

        // Compiled: three ordinary faders on the hat lane, and a panel that says they belong together.
        #expect(store.config.panels == [.init(id: "p9", marks: ["m9"], title: "sustain", controls: ["p9.1", "p9.2", "p9.3"])])
        #expect(store.config.controls.map(\.kind) == [.fader(target: .decay, lane: "hat"), .fader(target: .tail, lane: "hat"), .fader(target: .room, lane: "hat")])
        #expect(store.controls.map(\.panel) == ["p9", "p9", "p9"])
        #expect(store.controls.map(\.label) == ["Decay", "Tail", "Room"])

        // Summoning changes nothing that is heard: every hit plays when, how hard and how loud it did.
        #expect(sound(toy.liveHits()) == sound(before))
        // Moving a fader changes its lane and no other, and never the text.
        let text = store.program
        #expect(store.setValue(.number(0.9), for: "$decay9"))
        #expect(store.program == text)
        let moved = toy.liveHits()
        #expect(moved.filter { $0.lane == "hat" }.allSatisfy { $0.values["decay"] == 0.9 })
        #expect(moved.filter { $0.lane == "kick" }.allSatisfy { $0.values["decay"] == nil })
        #expect(toy.controlMoves.last?.id == "p9.1")
    }

    @Test func aPanelTakesOnlyWhatItsLaneCanDo() async throws {
        // Only a hat opens: on the kick, "open" leaves `open` out and keeps decay.
        let (kick, kickStore, _, _) = try make(lane: "kick")
        #expect(await kick.summon(request("open", lane: "kick")) == .onDevice(reason: nil))
        #expect(kickStore.config.controls.map(\.kind) == [.fader(target: .decay, lane: "kick")])

        // On the hats the indigo ink is already drawing `open` over the loop. A fader would flatten that drawing,
        // so the panel leaves it to the ink.
        let (hat, hatStore, _, _) = try make(lane: "hat")
        #expect(await hat.summon(request("open", lane: "hat")) == .onDevice(reason: nil))
        #expect(hatStore.config.controls.map(\.kind) == [.fader(target: .decay, lane: "hat")])

        // Nothing the lane can do: nothing is written.
        let (none, noneStore, toy, _) = try make(lane: "kick")
        let patch = W0Templates.summon(for: request("x", lane: "kick"), targets: [.open, .metal], program: noneStore.program,
                                       canvas: Gate.Canvas(api: toy, section: noneStore.section), config: noneStore.config, hits: toy.liveHits())
        #expect(patch == nil)
        _ = none
    }

    @Test func aWordOverNoLaneSummonsControlsForEveryLane() async throws {
        let (pipeline, store, _, log) = try make(lane: nil)
        #expect(await pipeline.summon(request("louder", lane: nil)) == .onDevice(reason: nil))
        #expect(store.program.contains(#"p9 = Panel(["m9"], "louder", [Fader("Gain", "gain", $gain9), Fader("Level", "level", $level9)])"#), "\(store.program)")
        #expect(store.program.contains("$gain9 = 1"))
        #expect(store.config.controls.map(\.kind) == [.fader(target: .gain, lane: nil), .fader(target: .level, lane: nil)])
        #expect(CodeViewState.replay(log.events).header.hasPrefix("\"louder\" · every lane"))
    }

    @Test func eachFaderStartsWhereTheInstrumentIs() async throws {
        // A low-pass fader already holds the hats at 0.3, and the hat lane swings 20 ms.
        let program = Programs.a.replacingOccurrences(of: #"hats = Lane("hat", "free", 0)"#, with: #"hats = Lane("hat", "sixteenth", 0.5, 20)"#)
            .replacingOccurrences(of: "[], [], [])", with: "[], [], [lp])") + "\n$lp = 0.3\n" + #"lp = Fader("LP", "lpf", $lp, hats)"#
        let (pipeline, store, toy, _) = try make(lane: "hat", program: program, words: ["m9", "m10"])
        let before = toy.liveHits()
        #expect(await pipeline.summon(request("filter", lane: "hat")) == .onDevice(reason: nil))
        #expect(store.program.contains("$lpf9 = 0.3"))     // what the instrument plays now
        #expect(store.program.contains("$hpf9 = 0.5"))     // nothing reported: the resting value
        #expect(await pipeline.summon(request("swing", lane: "hat", id: "m10")) == .onDevice(reason: nil))
        #expect(store.program.contains("$swing10 = 20"))   // the lane's own swing
        #expect(store.program.contains("$late10 = 0"))
        #expect(sound(toy.liveHits()) == sound(before))
    }

    @Test func aWordWrittenAgainReplacesItsPanelByName() async throws {
        let (pipeline, store, _, _) = try make(lane: "hat")
        await pipeline.summon(request("sustain", lane: "hat"))
        // One more stroke turned the word into another: the same mark, read again.
        #expect(await pipeline.summon(request("filter", lane: "hat")) == .onDevice(reason: nil))
        #expect(store.config.panels.map(\.title) == ["filter"])
        #expect(store.config.panels.map(\.id) == ["p9"])
        #expect(!store.program.contains("$decay9") && store.program.contains("$lpf9"))
        // A value left on a fader that is gone does not come back with a later one of the same name.
        #expect(store.setValue(.number(0.9), for: "$lpf9"))
        await pipeline.summon(request("sustain", lane: "hat"))
        await pipeline.summon(request("filter", lane: "hat"))
        #expect(store.value(of: "$lpf9") == .number(0.5))
        #expect(store.config.controls.count == 2)   // the two filters: an effect's name brings that effect only
    }

    @Test func anUnknownWordWithNoRouterDoesNothing() async throws {
        let (pipeline, store, _, log) = try make(lane: "hat")
        #expect(await pipeline.summon(request("wobble", lane: "hat")) == .unchanged(reason: "no controls for \"wobble\""))
        #expect(log.events.isEmpty)
        #expect(store.versions.count == 1)
    }

    // MARK: Dismiss and undo

    @Test func scribblingAPanelOutRemovesItAndItsVariables() async throws {
        let (pipeline, store, toy, log) = try make(lane: "hat")
        let plain = store.config
        await pipeline.summon(request("sustain", lane: "hat"))
        let summoned = store.program
        #expect(store.setValue(.number(0.8), for: "$tail9"))

        #expect(pipeline.dismiss(panel: "p9"))
        #expect(store.program == Programs.a)
        #expect(store.config == plain)
        #expect(store.state.values.isEmpty)
        #expect(Array(log.tags.suffix(8)) == ["start hand", "done p9", "done $decay9", "done $tail9", "done $room9", "done root", "gate ✓", "applied nextBeat"])
        #expect(toy.liveHits().allSatisfy { $0.values["decay"] == nil })

        // Undo brings the panel back exactly, with the fader where the performer left it.
        #expect(store.undo(at: .nextBeat))
        #expect(store.program == summoned)
        #expect(store.value(of: "$tail9") == .number(0.8))
        // And undo again takes the summon itself away.
        #expect(store.undo(at: .nextBeat))
        #expect(store.program == Programs.a)

        #expect(!pipeline.dismiss(panel: "p9"))
        #expect(!pipeline.dismiss(panel: "hats"))
    }

    // MARK: The gate

    func check(_ patch: String, lane: String?, base: String = Programs.a, words: [String] = ["m9"]) throws -> GateResult {
        let (_, store, toy, _) = try make(lane: lane, program: base, words: words)
        return Gate().check(patch, base: base, api: toy, section: store.section)
    }

    @Test func aPanelReachesNoFurtherThanItsWord() throws {
        let kick = try check("""
            root = Patch([], [], [], [], [p9])
            $d = 0.5
            p9 = Panel(["m9"], "sustain", [Fader("Decay", "decay", $d, kick)])
            """, lane: "hat")
        #expect(kick.messages == ["p9: kick is not a lane its word m9 lies over (hat) [scope]"])
        let everywhere = try check("""
            root = Patch([], [], [], [], [p9])
            $d = 0.5
            p9 = Panel(["m9"], "sustain", [Fader("Decay", "decay", $d)])
            """, lane: "hat")
        #expect(everywhere.messages == ["p9: its word m9 lies over hat; each fader names that lane [scope]"])
        let fromNowhere = try check("""
            root = Patch([], [], [], [], [p9])
            $d = 0.5
            p9 = Panel(["m9"], "sustain", [Fader("Decay", "decay", $d, hats)])
            """, lane: nil)
        #expect(fromNowhere.messages == ["p9: its word m9 lies over no lane, so its faders are for every lane; hat is out of reach [scope]"])
    }

    /// Dec 16: `delay` on circled hits of three instruments is three faders, each written once for each instrument.
    /// The caps count what the performer sees: three rows, not nine controls.
    @Test func theCapsCountRows_aFaderOnThreeInstrumentsIsOne() {
        func fader(_ label: String, _ target: ControlTarget, _ variable: String?, _ lane: String?, value: Double = 0.5) -> FreehandConfig.Control {
            .init(id: "\(label).\(lane ?? "all")", label: label, kind: .fader(target: target, lane: lane), value: value, variable: variable, panel: "p1")
        }
        let lanes = ["hat", "snare", "kick"]
        let spread = lanes.flatMap { lane in
            [fader("Delay", .delay, "$delay1", lane), fader("Time", .delayTime, "$delayTime1", lane), fader("Dub", .delayFeedback, "$delayFeedback1", lane)]
        }
        #expect(spread.count == 9)
        #expect(GateLimits.rows(spread) == 3)
        // A fader that follows another is one row where its copies stand at the same value.
        #expect(GateLimits.rows(lanes.map { fader("Echo", .delay, nil, $0, value: 0.32) }) == 1)
        // Different variables, or no instrument, are faders of their own; so is a switch.
        #expect(GateLimits.rows((1...7).map { fader("Gain", .gain, "$g\($0)", "hat") }) == 7)
        #expect(GateLimits.rows([fader("Room", .room, "$room", nil), fader("Room", .room, "$room", nil)]) == 2)
        #expect(GateLimits.rows([.init(id: "s1", label: "On", kind: .toggle, value: 1, variable: "$on"), .init(id: "s2", label: "On", kind: .toggle, value: 1, variable: "$on")]) == 2)
    }

    @Test func panelsAreCappedAndAWordIsReadOnce() throws {
        func panel(_ name: String, mark: String, faders: Int = 1) -> String {
            let controls = (1...faders).map { #"Fader("Gain", "gain", $\#(name)g\#($0), hats)"# }.joined(separator: ", ")
            return (1...faders).map { "$\(name)g\($0) = 1" }.joined(separator: "\n") + "\n\(name) = Panel([\"\(mark)\"], \"louder\", [\(controls)])"
        }
        // Seven controls in one panel: a send and all that goes with it is six.
        let wide = try check("root = Patch([], [], [], [], [p9])\n" + panel("p9", mark: "m9", faders: 7), lane: "hat")
        #expect(wide.messages == ["p9: a panel holds 1 to 6 controls, not 7 [cap]"])
        // A fifth panel.
        let marks = (9...13).map { "m\($0)" }
        let five = try check("root = Patch([], [], [], [], [\((9...13).map { "p\($0)" }.joined(separator: ", "))])\n"
            + (9...13).map { panel("p\($0)", mark: "m\($0)") }.joined(separator: "\n"), lane: "hat", words: marks)
        #expect(five.messages == ["5 panels; at most 4 [cap]"])
        #expect(try check("root = Patch([], [], [], [], [\((9...12).map { "p\($0)" }.joined(separator: ", "))])\n"
            + (9...12).map { panel("p\($0)", mark: "m\($0)") }.joined(separator: "\n"), lane: "hat", words: marks).passed)
        // Two panels from one word, and a panel from a mark a reading already read.
        let twice = try check("root = Patch([], [], [], [], [p9, again])\n" + panel("p9", mark: "m9") + "\n" + panel("again", mark: "m9"), lane: "hat")
        #expect(twice.messages == ["again: mark m9 already belongs to p9; one reading or panel per mark [mark-reused]"])
        let taken = try check("root = Patch([], [], [], [], [p7])\n" + panel("p7", mark: "m7"), lane: "hat", base: Programs.roll)
        #expect(taken.messages == ["p7: mark m7 already belongs to r7; one reading or panel per mark [mark-reused]"])
        // A word that is not on the canvas, and a panel that names none.
        #expect(try check("root = Patch([], [], [], [], [p9])\n" + panel("p9", mark: "m99"), lane: "hat").codes == ["unknown-mark"])
        #expect(try check("root = Patch([], [], [], [], [p9])\n$g = 1\n" + #"p9 = Panel([], "louder", [Fader("Gain", "gain", $g, hats)])"#, lane: "hat").codes == ["unknown-mark"])
        // An unbound fader in a panel is the panel's problem.
        let unbound = try check("root = Patch([], [], [], [], [p9])\n" + #"p9 = Panel(["m9"], "louder", [Fader("Gain", "gain", 1, hats)])"#, lane: "hat")
        #expect(!unbound.passed && unbound.issues.allSatisfy { $0.statement == "p9" }, "\(unbound.messages)")
    }

    @Test func aConfigSavedBeforePanelsStillDecodes() throws {
        let old = #"{"lanes":[],"inks":[],"slices":[],"ops":[],"controls":[]}"#
        #expect(try JSONDecoder().decode(FreehandConfig.self, from: Data(old.utf8)) == FreehandConfig())
    }

    // MARK: A router, for a word the table does not know

    @Test func aRouterOnlyPicksTargetsAndTheSamePanelIsBuilt() async throws {
        let router = RecordedRouter(answers: ["wobble": [.drunk, .late, .velocity, .open]])
        let (pipeline, store, _, log) = try make(lane: "kick", router: router)
        #expect(await pipeline.summon(request("wobble", lane: "kick")) == .written(by: "recorded-router"))
        // `velocity` is never summoned and a kick has no `open`: what is left is what the table would have built.
        #expect(store.program.contains(#"p9 = Panel(["m9"], "wobble", [Fader("Drunk", "drunk", $drunk9, kick), Fader("Late", "late", $late9, kick)])"#), "\(store.program)")
        #expect(log.tags == ["start recorded-router", "done $drunk9", "done $late9", "done p9", "done root", "gate ✓", "applied nextBeat"])
        #expect(store.current.author == .model("recorded-router"))

        // A word the table knows never reaches the router.
        let (known, knownStore, _, _) = try make(lane: "kick", router: RecordedRouter(answers: ["sustain": [.gain]]))
        #expect(await known.summon(request("sustain", lane: "kick")) == .onDevice(reason: nil))
        #expect(knownStore.config.controls.first?.kind == .fader(target: .decay, lane: "kick"))
    }

    /// The stalled router would take an hour to answer; the stall time is 60 ms here. Were it waited for, the time
    /// limit would end the test.
    @Test(.timeLimit(.minutes(10))) func noAnswerAFailureAndAStallEachChangeNothing() async throws {
        for (router, reason) in [
            (RecordedRouter(), "no controls for \"wobble\""),
            (RecordedRouter(failure: .network("offline")), "could not read \"wobble\""),
            (RecordedRouter(answers: ["wobble": [.drunk]], delay: .seconds(3600)), "no answer for \"wobble\""),
        ] {
            let (pipeline, store, _, log) = try make(lane: "hat", router: router, stall: .milliseconds(60))
            #expect(await pipeline.summon(request("wobble", lane: "hat")) == .unchanged(reason: reason))
            #expect(log.tags == ["start recorded-router", "rejected"])
            #expect(store.program == Programs.a && store.versions.count == 1)
        }
    }

    // MARK: The code view

    @Test func theCodeViewShowsASummonLikeAnyPatch() async throws {
        let (pipeline, _, _, log) = try make(lane: "hat")
        await pipeline.summon(request("sustain", lane: "hat"))
        var state = CodeViewState.replay(log.events)
        #expect(state.header.hasPrefix("\"sustain\" · hat · on iPad"), "\(state.header)")
        #expect(state.rows.map(\.name) == ["$decay9", "$tail9", "$room9", "p9", "root"])
        #expect(state.rows.map(\.status) == [.passed, .passed, .passed, .passed, .passed])
        #expect(state.rows.prefix(4).allSatisfy { $0.change == .added })
        state.apply(.controlMoved(variable: "$tail9", value: .number(0.7)))
        #expect(state.rows[1].annotation == "▸ 0.7 (you)")
    }
}

/// ONE WORD, ONE CONTROL: an effect's own name is that effect's sliders and nothing else.
@Suite struct SummonEffectWordTests {
    private func targets(_ word: String) -> [ControlTarget]? { SummonLexicon.match(word).map(SummonLexicon.targets) }

    @Test func anEffectsNameIsThatEffectsSlidersOnly() {
        for word in ["delay", "echo", "dub"] { #expect(targets(word) == [.delay, .delayTime, .delayFeedback], "\(word)") }
        for word in ["reverb", "room", "hall"] { #expect(targets(word) == [.room, .roomDepth, .roomSize], "\(word)") }
        for word in ["drive", "distortion", "fuzz"] { #expect(targets(word) == [.drive], "\(word)") }
        for word in ["lpf", "lowpass", "cutoff"] { #expect(targets(word) == [.lpf], "\(word)") }
        for word in ["hpf", "highpass"] { #expect(targets(word) == [.hpf], "\(word)") }
        #expect(targets("filter") == [.lpf, .hpf])
        // A number beside the word sets the effect itself.
        #expect(SummonLexicon.match("lpf").map(SummonLexicon.main) == .lpf)
        #expect(SummonLexicon.match("hpf").map(SummonLexicon.main) == .hpf)
        #expect(SummonLexicon.match("delay").map(SummonLexicon.main) == .delay)
    }

    @Test func aWordThatDescribesASoundStillBringsEverythingItsIdeaHas() {
        #expect(targets("dark") == [.lpf, .hpf, .tone])
        #expect(targets("sustain") == [.decay, .tail, .room])
        #expect(targets("louder") == [.gain, .level])
    }

    @Test func aNamedSendControlWinsOverItsSend() throws {
        let cases: [(String, ControlTarget)] = [
            ("time", .delayTime), ("delay time", .delayTime), ("echoTime", .delayTime),
            ("feedback", .delayFeedback), ("delay feedback", .delayFeedback), ("repeats", .delayFeedback),
            ("room depth", .roomDepth), ("reverbdepth", .roomDepth), ("depth", .roomDepth),
            ("size", .roomSize), ("room size", .roomSize)
        ]
        for (word, expected) in cases {
            let reading = try #require(SummonLexicon.read(phrase: "\(word) 45%"))
            #expect(SummonLexicon.targets(for: reading.match) == [expected], "\(word)")
            #expect(reading.value?.percent == 45)
        }
        #expect(SummonLexicon.match("dub").map(SummonLexicon.main) == .delayFeedback)
        #expect(SummonLexicon.match("echo").map(SummonLexicon.main) == .delay)
    }
}
