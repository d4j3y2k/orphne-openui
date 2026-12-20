import Foundation
import Testing
@testable import OrphneOpenUI

// Cheap mistakes: scribbling out what the pen made, reading a mark again as another shape, and adding a lane by
// writing its name. All of it on the device: no model and no network.

@MainActor @Suite struct CorrectionTests {
    func make(_ program: String = Programs.a) throws -> (pipeline: MarkPipeline, store: ProgramStore, toy: ToyInstrument, log: EventLog) {
        let (store, toy) = try toyStore(program)
        let log = EventLog()
        return (MarkPipeline(store: store, api: toy, emit: log.record), store, toy, log)
    }

    // MARK: Scribbling out

    @Test func aScribbledOutReadingGoesWithItsVariable() async throws {
        let (pipeline, store, toy, log) = try make()
        let plain = store.program
        await pipeline.run(Requests.roll)
        let rolled = store.program
        #expect(store.setValue(.number(4), for: "$roll"))

        #expect(pipeline.remove(["r7"], mark: "m7"))
        #expect(store.program == plain)
        #expect(store.config.ops.isEmpty && store.state.values.isEmpty)
        #expect(Array(log.tags.suffix(6)) == ["start hand", "done r7", "done $roll", "done root", "gate ✓", "applied nextBeat"])
        #expect(!toy.liveHits().contains { $0.sub > 0 })

        // Undo brings the roll back where the performer left it; undo again takes the roll away.
        #expect(store.undo() && store.program == rolled)
        #expect(store.value(of: "$roll") == .number(4))
        #expect(store.undo() && store.program == plain)
    }

    @Test func removingOneThingLeavesWhatOthersStillUse() throws {
        // In the Build program one variable drives a pinned fader, two readings and an ink.
        let (pipeline, store, _, _) = try make(Programs.build)
        #expect(W0Templates.remove(["build"], program: store.program) == "build = null\nroot = Patch([], [], [], [], [])")
        #expect(pipeline.remove(["build"]))
        #expect(store.program.contains("$build = 0") && !store.program.contains("build = Pin"))
        #expect(store.config.controls.isEmpty && store.config.ops.map(\.id) == ["r4", "r7"])
        // Two readings at once: the readings of one mark, say.
        #expect(pipeline.remove(["r4", "r7"]))
        #expect(store.config.ops.isEmpty)
        #expect(store.program.contains("$build = 0"), "the ink still reads it")
    }

    @Test func aScribbleRemovesOnlyWhatThePenMade() throws {
        let (pipeline, store, _, log) = try make(Programs.roll)
        for name in ["hats", "kick", "indigo", "root", "$roll", "nothing"] {
            #expect(W0Templates.remove([name], program: store.program) == nil, "\(name)")
            #expect(!pipeline.remove([name]))
        }
        #expect(W0Templates.remove([], program: store.program) == nil)
        #expect(log.events.isEmpty && store.versions.count == 1)
    }

    @Test func aControlKnowsWhichStatementAScribbleRemoves() throws {
        #expect(W0Templates.owner(ofControl: "build", program: Programs.build) == "build")
        let named = Programs.a.replacingOccurrences(of: "[], [], [])", with: "[], [], [pin])") + "\n$lp = 0.3\nlp = Fader(\"LP\", \"lpf\", $lp, hats)\npin = Pin(6, 8, lp)"
        #expect(W0Templates.owner(ofControl: "lp", program: named) == "pin")
        #expect(W0Templates.remove(["pin"], program: named) == "pin = null\nlp = null\n$lp = null\nroot = Patch([], [], [], [], [])")
        #expect(W0Templates.owner(ofControl: "r7", program: Programs.roll) == nil)
        #expect(W0Templates.readings(of: "m7", program: Programs.roll) == ["r7"])
        #expect(W0Templates.readings(of: "m4", program: Programs.build) == ["r4"])
    }

    // MARK: Read as…

    // MARK: A lane by its name

    @Test func onlyACandidateCorrectionNeedsTheDictionary() {
        let offered = ["kick", "hat", "snare", "bass", "lead", "chords"]
        var checked = [String]()
        func lane(_ written: String) -> String? {
            LaneWords.match(written, among: offered) { word in
                checked.append(word)
                return word == "share"
            }?.lane
        }
        #expect(lane("delay") == nil)
        #expect(lane("snare") == "snare")
        #expect(checked.isEmpty)
        #expect(lane("share") == nil)
        #expect(lane("snaer") == "snare")
        #expect(checked == ["share", "snaer"])
    }

    @Test func aWrittenNameMeansALaneTheInstrumentOffers() {
        let offered = ["snare", "clap", "open hat", "tom", "bass", "chords"]
        func lane(_ written: String) -> String? { LaneWords.match(written, among: offered)?.lane }
        #expect(lane("snare") == "snare")
        #expect(lane("Snares") == "snare")
        #expect(lane("Open hat") == "open hat")
        #expect(lane("handclap") == "clap")
        #expect(lane("keys") == "chords")
        #expect(lane("add snare") == "snare")
        #expect(lane("snaer") == "snare")
        #expect(LaneWords.match("snaer", among: offered)?.distance == 1)
        // A lane that is not on offer, a word that is no lane, a word too short to guess at, and a real word.
        #expect(lane("kick") == nil)
        #expect(lane("open") == nil)
        #expect(lane("sustain") == nil)
        #expect(lane("tum") == nil)
        #expect(LaneWords.match("share", among: offered, isRealWord: { _ in true }) == nil)
        #expect(lane("the snaer") == nil)
    }

    @Test func writtenLaneNumbersArePartOfTheName() {
        let names = ["bass 3", "bass 2", "bass", "hat 2", "808 2"]
        #expect(LaneWords.match("bass", among: names)?.lane == "bass")
        #expect(LaneWords.match("Bass 2", among: names)?.lane == "bass 2")
        #expect(LaneWords.match("add bass3", among: names)?.lane == "bass 3")
        #expect(LaneWords.match("HH", among: ["hat"])?.lane == "hat")
        #expect(LaneWords.match("add hh", among: ["hat"])?.lane == "hat")
        #expect(LaneWords.match("hh 2", among: names)?.lane == "hat 2")
        #expect(LaneWords.match("hi-hats 2", among: names)?.lane == "hat 2")
        #expect(LaneWords.match("808 2", among: names)?.lane == "808 2")
        #expect(LaneWords.match("hat", among: names) == nil)
        #expect(LaneWords.match("bass 4", among: names) == nil)
    }

    @Test func writingAnInstrumentsNameAddsItsLane() throws {
        let (pipeline, store, toy, log) = try make()
        let plain = store.program
        #expect(toy.addableLanes(section: store.section) == ["snare", "clap", "open hat", "tom", "bass"])
        #expect(pipeline.addLane(named: "snare", mark: "m9") == "snare")
        #expect(store.program.contains(#"snare = Lane("snare", "free", 0)"#))
        #expect(store.program.contains("root = Patch([hats, kick, snare], [indigo], [], [], [])"), "\(store.program)")
        #expect(toy.canvas.lanes.map(\.name) == ["hat", "kick", "snare"])
        #expect(store.config.lanes.map(\.name) == ["hat", "kick", "snare"])
        #expect(log.tags == ["start on iPad", "done snare", "done root", "gate ✓", "applied nextBeat"])
        #expect(CodeViewState.replay(log.events).header.hasPrefix("\"snare\" · new lane"))

        // A name with a space gets a plain statement name, and the lane is at once one a mark can be read on.
        #expect(pipeline.addLane(named: "open hat") == "openhat")
        #expect(store.program.contains(#"openhat = Lane("open hat", "free", 0)"#))
        #expect(W0Templates.laneStatement(for: "open hat", in: ProgramText.statements(in: store.program)) == "openhat")

        // Not on offer: already there, or unknown. Nothing changes.
        let versions = store.versions.count
        #expect(pipeline.addLane(named: "snare") == nil)
        #expect(pipeline.addLane(named: "kick") == nil)
        #expect(pipeline.addLane(named: "theremin") == nil)
        #expect(store.versions.count == versions)

        // Undo takes the lines out of the program; the empty lanes are the instrument's to take back.
        #expect(store.undo() && store.undo() && store.program == plain)
        #expect(toy.removeLane(named: "snare", section: store.section) && toy.removeLane(named: "open hat", section: store.section))
        #expect(toy.canvas.lanes.map(\.name) == ["hat", "kick"])
    }

    @Test func aLaneWithMusicInItIsNeverTakenBack() throws {
        let (pipeline, store, toy, _) = try make()
        #expect(pipeline.addLane(named: "snare") != nil)
        toy.strokes.append(ToyStroke(id: "s1", lane: "snare", beat: 2, height: 0.8))
        #expect(!toy.removeLane(named: "snare", section: store.section))
        #expect(!toy.removeLane(named: "kick", section: store.section), "the toy did not add it")
        #expect(toy.canvas.lanes.map(\.name) == ["hat", "kick", "snare"])

        // Its line is undone but the lane stays: the program takes the lane in again, and nothing else.
        #expect(store.undo() && !store.program.contains("snare"))
        let versions = store.versions.count
        #expect(pipeline.adoptLanes() == ["snare"])
        #expect(store.config.lanes.map(\.name) == ["hat", "kick", "snare"])
        #expect(store.versions.count == versions && !store.canUndo, "taking a lane in is no undo step")
        #expect(pipeline.adoptLanes().isEmpty)
    }

    /// The performer removes a lane in the instrument's own UI: its line goes, with the readings and the panel
    /// written on it, and what is on the other lanes stays.
    @Test func aLaneThatLeftTheCanvas_leavesTheProgramWithEverythingOnIt() throws {
        let program = """
        root = Patch([hats, kick, snare], [], [], [r1, r2], [p1, f1])
        $roll = 4
        $decay = 0.5
        $gain = 1
        hats = Lane("hat", "free", 0)
        kick = Lane("kick", "free", 0)
        snare = Lane("snare", "free", 0)
        r1 = Stutter(["m1"], "roll these hits", snare, 2, 3, $roll)
        r2 = Mute(["m2"], "mute these hits", kick, 0, 1)
        p1 = Panel(["m3"], "sustain", [Fader("Decay", "decay", $decay, snare)])
        f1 = Fader("Kick", "gain", $gain, kick)
        """
        let patch = try #require(W0Templates.dropLanes(["snare"], program: program))
        let lines = Set(patch.split(separator: "\n").map(String.init))
        #expect(lines == ["snare = null", "r1 = null", "p1 = null", "$roll = null", "$decay = null", "root = Patch([], [], [], [], [])"])
        #expect(W0Templates.dropLanes(["clap"], program: program) == nil)

        // Through the pipeline, on the toy: the snare lane is added by name, read on, then taken off the canvas.
        let toy = ToyInstrument.demo()
        let marked = MarkedInstrument(toy)
        let store = try ProgramStore(program: "root = Patch([hats, kick], [], [], [], [])\nhats = Lane(\"hat\", \"free\", 0)\nkick = Lane(\"kick\", \"free\", 0)", api: marked, section: UUID())
        let pipeline = MarkPipeline(store: store, api: marked) { _ in }
        #expect(pipeline.addLane(named: "snare", mark: nil) != nil)
        marked.add(CanvasDescription.DrawnMark(id: "m1", kind: .x, span: BeatSpan(from: 0, to: 1), lanes: ["snare"]))
        #expect(store.submit("r1 = Mute([\"m1\"], \"mute these hits\", snare, 0, 1)\nroot = Patch([], [], [], [r1], [])", author: .onDevice, mark: "m1", at: .nextBeat).passed)
        #expect(pipeline.dropLanes().isEmpty, "nothing has left the canvas")
        toy.canvas.lanes.removeAll { $0.name == "snare" }
        #expect(pipeline.dropLanes() == ["snare"])
        #expect(store.config.lanes.map(\.name) == ["hat", "kick"] && store.config.ops.isEmpty)
        #expect(!store.canUndo, "the versions before name a lane that is gone")
        #expect(pipeline.dropLanes().isEmpty)
    }

    @Test func anInstrumentThatCannotAddLanesOffersNone() throws {
        final class Fixed: FreehandInstrumentAPI {
            let toy = ToyInstrument.demo()
            func describe(section: UUID) -> CanvasDescription { toy.describe(section: section) }
            func availableTargets(lane: String) -> [Target] { toy.availableTargets(lane: lane) }
            func validate(_ config: FreehandConfig, section: UUID) -> [FreehandIssue] { toy.validate(config, section: section) }
            func preview(_ config: FreehandConfig, section: UUID) -> [HitSummary] { toy.preview(config, section: section) }
            func apply(_ config: FreehandConfig, section: UUID, at moment: ApplyMoment) throws { try toy.apply(config, section: section, at: moment) }
            func setControl(_ id: String, value: Double) { toy.setControl(id, value: value) }
        }
        let fixed = Fixed()
        let store = try ProgramStore(program: Programs.a, api: fixed, section: UUID())
        let pipeline = MarkPipeline(store: store, api: fixed, emit: { _ in })
        #expect(fixed.addableLanes(section: store.section).isEmpty)
        #expect(pipeline.addLane(named: "snare") == nil)
        #expect(!fixed.removeLane(named: "snare", section: store.section))
        #expect(store.versions.count == 1)
    }
}
