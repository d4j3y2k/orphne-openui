import Foundation
import Testing
@testable import OrphneOpenUI

// Summon with a value: a word and a number ("reverb 55") set the word's main control and summon what goes with
// it, in one step. No model anywhere here.

@Suite struct SummonValueReadingTests {
    @Test func writtenLowPassUsesHertzAboveOneHundred() throws {
        let number = try #require(SummonLexicon.read(phrase: "lpf 350")?.value)
        let position = number.resolved(for: .lpf)
        #expect(!position.clamped)
        #expect(abs(20 * pow(1000, position.value) - 350) < 0.001)
    }

    @Test func everyFilterAmountUsesItsOwnBand() {
        for (word, high) in [("lpf", 20_000.0), ("hpf", 2_000), ("cutoff", 20_000), ("filter", 20_000)] {
            let target: ControlTarget = word == "hpf" ? .hpf : .lpf
            for i in 0...20_000 {
                for unit in ["", "Hz", "k"] {
                    let amount = "\(i)" + unit
                    let phrase = word + " " + amount
                    let relative = unit.isEmpty && i <= 100
                    let hz = Double(i) * (unit == "k" ? 1_000 : 1)
                    func expected(_ maxHz: Double) -> Double {
                        relative ? 20 * pow(maxHz / 20, Double(i) / 100) : min(maxHz, max(20, hz))
                    }
                    guard let read = SummonLexicon.read(phrase: phrase), let number = read.value,
                          SummonLexicon.main(for: read.match) == target else {
                        Issue.record("No filter for \(phrase)")
                        return
                    }
                    let resolved = number.resolved(for: target)
                    let actual = 20 * pow(high / 20, resolved.value)
                    guard abs(actual - expected(high)) < 1e-6,
                          resolved.clamped == (!relative && !(20...high).contains(hz)) else {
                        Issue.record("\(phrase) gave \(actual), expected \(expected(high))")
                        return
                    }
                    if word == "cutoff" || word == "filter" {
                        let field: WrittenSettings.SoundParameter = word == "filter" ? .filter : .cutoff
                        let wanted = expected(word == "filter" ? 20_000 : 18_000)
                        guard case let .sound(_, value?) = WrittenSettings.soundValue(field, suffix: amount),
                              abs(value - wanted) < 1e-6 else {
                            Issue.record("Sound \(phrase) expected \(wanted)")
                            return
                        }
                    }
                }
            }
        }
    }

    @Test func filterUnitsSurviveSpacingAndLookalikes() throws {
        for (phrase, expected) in [("lpf 1.5k", "1500 Hz"), ("LPF 2 K", "2000 Hz"), ("lpf 35O Hz", "350 Hz"),
                                   ("hpf90Hz", "90 Hz"), ("filter 100", "20000 Hz"), ("lpf 100 hz", "100 Hz"),
                                   ("LPF 3 5 0", "350 Hz"), ("LPF 3 50 h z", "350 Hz"),
                                   ("hpf 9k", "2000 Hz"), ("cutoff 0hz", "20 Hz"), ("filter .5kHz", "500 Hz")] {
            let read = try #require(SummonLexicon.read(phrase: phrase))
            let target = SummonLexicon.main(for: read.match)
            let number = try #require(read.value)
            #expect(SummonValue.displayText(number.resolved(for: target).value, of: target) == expected, "\(phrase)")
        }
        #expect(SummonValue("350%")?.resolved(for: .lpf).value == 1)
        #expect(SummonValue("350")?.resolved(for: .drive).value == 1)
        #expect(WrittenSettings.read("120hz", overTempo: true) == nil)
    }

    /// What the handwriting reader returns for a word and a number, as PencilKit writes it out: capitals, a
    /// stray point or colon, a zero read as the letter O, the point set apart from its digits.
    @Test func aWordAndANumberAreReadTogether() {
        let fixtures: [(String, String, Double)] = [
            ("reverb 55", "reverb", 55), ("Reverb 55", "reverb", 55), ("reverb 55%", "reverb", 55), ("reverb 55 %", "reverb", 55),
            ("reverb .55", "reverb", 55), ("reverb 0.55", "reverb", 55), ("reverb O.55", "reverb", 55), ("reverb 0,55", "reverb", 55),
            ("reverb 0. 55", "reverb", 55), ("reverb: 55", "reverb", 55), ("reverb. 55", "reverb", 55), ("reverb 55.", "reverb", 55),
            ("reverb55", "reverb", 55), ("55 reverb", "reverb", 55), ("reverb 5O", "reverb", 50), ("reverb l0", "reverb", 10),
            ("delay 30", "delay", 30), ("Delay 30", "delay", 30), ("swing 60", "swing", 60), ("swing 60%", "swing", 60),
            ("reverb 0", "reverb", 0), ("reverb 100", "reverb", 100), ("reverb 1.0", "reverb", 100), ("reverb 140", "reverb", 140),
            ("reverb 7", "reverb", 7), ("reverb 0.5%", "reverb", 0.5), ("reverb 12.5", "reverb", 12.5),
        ]
        for (written, word, percent) in fixtures {
            let read = SummonLexicon.read(phrase: written)
            #expect(read?.word == word, "\(written)")
            #expect(abs((read?.value?.percent ?? -1) - percent) < 1e-9, "\(written) → \(String(describing: read?.value))")
        }
    }

    @Test func aWordWithNoNumberHasNoValue() {
        for written in ["reverb", "Reverb.", "reverb so", "delay", "more swing here", "reverb l", "reverb O", "reverb %", "reverb ..."] {
            let read = SummonLexicon.read(phrase: written)
            #expect(read != nil, "\(written)")
            #expect(read?.value == nil, "\(written) → \(String(describing: read?.value))")
        }
        // A number with no word of the table summons nothing.
        #expect(SummonLexicon.read(phrase: "55") == nil)
        #expect(SummonLexicon.read(phrase: "wobble 55") == nil)
        // The letters of a word are never digits: "delay" has an l, "room" two o's.
        #expect(SummonValue.first(in: "delay room hall lol") == nil)
    }

    @Test func aPercentageIsOfTheControlsTravel() {
        func value(_ written: String, _ target: ControlTarget) -> (Double, Bool)? {
            SummonValue.first(in: written).map { let r = $0.resolved(for: target); return (r.value, r.clamped) }
        }
        #expect(value("55", .room)! == (0.55, false))
        #expect(value(".55", .room)! == (0.55, false))
        #expect(value("55%", .room)! == (0.55, false))
        #expect(value("140", .room)! == (1, true))            // past the end: the end
        #expect(value("60", .swing)! == (60, false))          // a swing fader runs 0-100
        #expect(value("0.6", .swing)! == (60, false))
        #expect(value("100", .gain)! == (1, false))           // on a gain, 100 is as loud as drawn
        #expect(value("150", .gain)! == (1.5, false))
        #expect(value("250", .gain)! == (2, true))
        #expect(SummonValue.percentText(0.55, of: .room) == "55%")
        #expect(SummonValue.percentText(60, of: .swing) == "60%")
        #expect(SummonValue.percentText(1.5, of: .gain) == "150%")
    }

    @Test func aWordThatNamesAControlSetsThatOne() {
        func main(_ word: String) -> ControlTarget? { SummonLexicon.match(word).map(SummonLexicon.main) }
        #expect(main("reverb") == .room)
        #expect(main("hall") == .room)
        #expect(main("delay") == .delay)
        #expect(main("swing") == .swing)
        #expect(main("drunk") == .drunk)
        #expect(main("tail") == .tail)          // though "tail" summons the sustain controls, decay first
        #expect(main("sustain") == .decay)
        #expect(main("level") == .level)        // and "louder" the gain
        #expect(main("louder") == .gain)
        #expect(main("highpass") == .hpf)
        #expect(main("filter") == .lpf)
        #expect(main("metal") == .metal)
    }
}

/// The toy, with controls that are the whole canvas's: a room and a delay every lane plays through, what goes
/// with them, and a swing. It keeps what it was last told, as the app's canvas does.
@MainActor
final class CanvasToy: FreehandInstrumentAPI {
    let toy: ToyInstrument
    var own: [CanvasControl]
    private(set) var applied: [FreehandConfig] = []

    init(_ toy: ToyInstrument, own: [CanvasControl]) {
        self.toy = toy
        self.own = own
    }

    func describe(section: UUID) -> CanvasDescription { toy.describe(section: section) }
    func availableTargets(lane: String) -> [Target] { toy.availableTargets(lane: lane) }
    func validate(_ config: FreehandConfig, section: UUID) -> [FreehandIssue] { toy.validate(config, section: section) }
    func preview(_ config: FreehandConfig, section: UUID) -> [HitSummary] { toy.preview(config, section: section) }
    func canvasControls(section: UUID) -> [CanvasControl] { own }

    func apply(_ config: FreehandConfig, section: UUID, at moment: ApplyMoment) throws {
        try toy.apply(config, section: section, at: moment)
        applied.append(config)
        for control in config.controls {
            guard case .fader(let target, nil) = control.kind, let index = own.firstIndex(where: { $0.target == target }) else { continue }
            own[index].value = control.value
        }
    }

    func setControl(_ id: String, value: Double) { toy.setControl(id, value: value) }
}

@MainActor @Suite struct SummonValueTests {
    static let own: [CanvasControl] = [
        CanvasControl(.room, value: 0.2), CanvasControl(.roomDepth, value: 0), CanvasControl(.roomSize, value: 0.5),
        CanvasControl(.delay, value: 0), CanvasControl(.delayTime, value: 0.79), CanvasControl(.delayFeedback, value: 0.5),
        CanvasControl(.swing, value: 0), CanvasControl(.drunk, value: 0),
    ]

    /// The toy with the written word m9 over `lane` at beats 5-6; with `own`, the canvas's own controls as well.
    func make(lane: String?, own: [CanvasControl]? = nil) throws -> (pipeline: MarkPipeline, store: ProgramStore, toy: ToyInstrument, canvas: CanvasToy?) {
        var canvas = ToyInstrument.demoCanvas
        canvas.marks.append(SummonRequest(id: "m9", word: "", span: BeatSpan(from: 5, to: 6), lane: lane).mark)
        let toy = ToyInstrument(canvas: canvas, strokes: ToyInstrument.demoStrokes)
        let wide = own.map { CanvasToy(toy, own: $0) }
        let api: any FreehandInstrumentAPI = wide ?? toy
        let store = try ProgramStore(program: Programs.a, api: api, section: UUID())
        return (MarkPipeline(store: store, api: api, emit: { _ in }), store, toy, wide)
    }

    func request(_ written: String, lane: String?) -> SummonRequest {
        let read = SummonLexicon.read(phrase: written)!
        return SummonRequest(id: "m9", word: read.word, value: read.value, span: BeatSpan(from: 5, to: 6), lane: lane)
    }

    // MARK: A lane's own controls (the toy)

    @Test func toolbarPanelsFollowSummonAndUndoWithoutChangingOnDrag() async throws {
        let (pipeline, store, _, _) = try make(lane: "hat")
        let before = store.panels
        #expect(await pipeline.summon(request("reverb 55", lane: "hat")) == .onDevice(reason: nil))
        let shown = store.panels
        #expect(shown != before && shown == store.config.panels)
        #expect(store.setValue(.number(0.8), for: "$room9"))
        #expect(store.panels == shown && store.panels == store.config.panels)
        #expect(store.undo())
        #expect(store.panels == before && store.panels == store.config.panels)
    }

    @Test func reverb55OnTheHatsSetsTheirRoomAndOneUndoTakesItBack() async throws {
        let (pipeline, store, toy, _) = try make(lane: "hat")
        let before = (program: store.program, hits: toy.liveHits())
        #expect(await pipeline.summon(request("reverb 55", lane: "hat")) == .onDevice(reason: nil))
        #expect(store.program.contains("""
            $room9 = 0.55
            p9 = Panel(["m9"], "reverb", [Fader("Room", "room", $room9, hats)])
            """), "\(store.program)")
        // Heard: every hat is in the room at 0.55, and the kick is where it was.
        #expect(toy.liveHits().filter { $0.lane == "hat" }.allSatisfy { $0.values["room"] == 0.55 })
        #expect(toy.liveHits().filter { $0.lane == "kick" } == before.hits.filter { $0.lane == "kick" })
        let patch = try #require(pipeline.lastSummon)
        #expect(patch.set == .init(target: .room, variable: "$room9", value: 0.55, from: 0.5, clamped: false, written: "55"))
        #expect(patch.summary == "\"reverb 55\" → Room 55% on hat")
        #expect(patch.canvasWide.isEmpty)

        // One step: one undo takes the panel and the value back together.
        #expect(store.versions.count == 2)
        #expect(store.undo())
        #expect(store.program == before.program)
        #expect(toy.liveHits() == before.hits)
    }

    @Test func everyWayOfWritingTheNumberSetsTheSameThing() async throws {
        for written in ["reverb 55", "reverb .55", "reverb 0.55", "Reverb 55%", "reverb O.55"] {
            let (pipeline, store, _, _) = try make(lane: "hat")
            await pipeline.summon(request(written, lane: "hat"))
            #expect(store.value(of: "$room9") == .number(0.55), "\(written)")
        }
        // "delay 30" and "swing 60", the same way: the word's own control (an effect's name brings that effect only).
        let (delay, delayStore, _, _) = try make(lane: "hat")
        await delay.summon(request("delay 30", lane: "hat"))
        #expect(delayStore.value(of: "$delay9") == .number(0.3))
        #expect(delayStore.config.controls.map(\.kind) == [.fader(target: .delay, lane: "hat")])
        let (swing, swingStore, toy, _) = try make(lane: "hat")
        let straight = toy.liveHits()
        await swing.summon(request("swing 60", lane: "hat"))
        #expect(swingStore.value(of: "$swing9") == .number(60))
        #expect(toy.liveHits().map(\.beat) != straight.map(\.beat), "the hats swing")
        #expect(swing.lastSummon?.summary == "\"swing 60\" → Swing 60% on hat · with Late")
    }

    @Test func aNumberPastTheEndStopsAtTheEndAndSaysSo() async throws {
        let (pipeline, store, _, _) = try make(lane: "hat")
        await pipeline.summon(request("reverb 140", lane: "hat"))
        #expect(store.value(of: "$room9") == .number(1))
        #expect(pipeline.lastSummon?.set?.clamped == true)
        #expect(pipeline.lastSummon?.summary == "\"reverb 140\" → Room 100% on hat (140 is past the end)")
    }

    @Test func aNumberWrittenAfterTheWordSetsThePanelThatIsThere() async throws {
        // "reverb", a pause, then "55" beside it: the word is read again with its number, and its panel replaced.
        let (pipeline, store, _, _) = try make(lane: "hat")
        await pipeline.summon(request("reverb", lane: "hat"))
        #expect(store.value(of: "$room9") == .number(0.5))
        #expect(pipeline.lastSummon?.set == nil)
        await pipeline.summon(request("reverb 55", lane: "hat"))
        #expect(store.config.panels.map(\.id) == ["p9"])
        #expect(store.value(of: "$room9") == .number(0.55))
        // The number is its own step: undo goes back to the panel as it was summoned.
        #expect(store.undo())
        #expect(store.config.panels.map(\.id) == ["p9"])
        #expect(store.value(of: "$room9") == .number(0.5))
    }

    @Test func aWordsOwnControlIsTheOneSet() async throws {
        // "tail" summons the sustain controls, and a number beside it is the tail's.
        let (pipeline, store, _, _) = try make(lane: "hat")
        await pipeline.summon(request("tail 40", lane: "hat"))
        #expect(store.config.controls.map(\.kind) == [.fader(target: .tail, lane: "hat"), .fader(target: .decay, lane: "hat"), .fader(target: .room, lane: "hat")])
        #expect(store.value(of: "$tail9") == .number(0.4))
        #expect(store.value(of: "$decay9") == .number(0.5))
    }

    @Test func aNumberForSomethingAnInkIsDrawingSetsNothingAndSaysWhy() async throws {
        // On the hats the indigo ink draws `open` over the loop: "open 30" has no open to set there.
        let (pipeline, store, toy, _) = try make(lane: "hat")
        let before = toy.liveHits()
        await pipeline.summon(request("open 30", lane: "hat"))
        #expect(store.config.controls.map(\.kind) == [.fader(target: .decay, lane: "hat")])
        #expect(pipeline.lastSummon?.set == nil)
        #expect(pipeline.lastSummon?.unset == "a drawn line is moving the open: erase it to set a number")
        #expect(toy.liveHits().map(\.velocity) == before.map(\.velocity))
    }

    // MARK: The canvas's own controls

    @Test func onACanvasWithItsOwnRoom_reverb55IsForEveryLaneWhateverLaneIsInHand() async throws {
        let (pipeline, store, _, canvas) = try make(lane: "hat", own: Self.own)
        #expect(await pipeline.summon(request("reverb 55", lane: "hat")) == .onDevice(reason: nil))
        // The room, how far back and how big are the canvas's: no lane. Nothing else comes with the word.
        #expect(store.program.contains("""
            p9 = Panel(["m9"], "reverb", [Fader("Room", "room", $room9), Fader("Depth", "roomDepth", $roomDepth9), Fader("Size ◇", "roomSize", $roomSize9)])
            """), "\(store.program)")
        #expect(store.config.controls.map(\.kind) == [.fader(target: .room, lane: nil), .fader(target: .roomDepth, lane: nil),
                                                       .fader(target: .roomSize, lane: nil)])
        // Each starts where the canvas has it, but the one the number set.
        #expect(store.controls.map(\.value) == [0.55, 0, 0.5])
        let patch = try #require(pipeline.lastSummon)
        #expect(patch.set == .init(target: .room, variable: "$room9", value: 0.55, from: 0.2, clamped: false, written: "55"))
        #expect(patch.canvasWide == [.room, .roomDepth, .roomSize])
        #expect(patch.summary == "\"reverb 55\" → Room 55% on every lane · with Depth, Size ◇")
        #expect(canvas?.own.first { $0.target == .room }?.value == 0.55)
    }

    @Test func delayAndSwingBringWhatGoesWithThem() async throws {
        let (delay, delayStore, _, _) = try make(lane: "kick", own: Self.own)
        await delay.summon(request("delay 30", lane: "kick"))
        #expect(delayStore.controls.map(\.label) == ["Delay", "Time", "Dub"])
        #expect(delayStore.controls.map(\.value) == [0.3, 0.79, 0.5])
        #expect(delayStore.controls.allSatisfy { $0.lane == nil })

        let (swing, swingStore, _, canvas) = try make(lane: nil, own: Self.own)
        await swing.summon(request("swing 60", lane: nil))
        #expect(swingStore.config.controls.first?.kind == .fader(target: .swing, lane: nil))
        #expect(swingStore.value(of: "$swing9") == .number(60))
        #expect(canvas?.own.first { $0.target == .swing }?.value == 60)
    }

    @Test func aRoomADrawnLineIsMovingIsNotSet_andThePanelLeavesItToTheLine() async throws {
        var own = Self.own
        own[0].isDrawn = true
        let (pipeline, store, _, canvas) = try make(lane: "hat", own: own)
        await pipeline.summon(request("reverb 55", lane: "hat"))
        #expect(store.controls.map(\.label) == ["Depth", "Size ◇"])
        #expect(pipeline.lastSummon?.set == nil)
        #expect(pipeline.lastSummon?.unset == "a drawn line is moving the room: erase it to set a number")
        #expect(pipeline.lastSummon?.summary == "\"reverb\" on hat → Depth, Size ◇ · a drawn line is moving the room: erase it to set a number")
        #expect(canvas?.own.first?.value == 0.2)
    }

    @Test func whereALaneHasItsOwnSend_aWordOverItSetsThatOne_andAWordOverNoneTheCanvass() async throws {
        // A view of tracks: each lane has a room of its own, and the whole canvas one too (and the one room's size).
        let own = [CanvasControl(.room, lane: "hat", value: 0.1), CanvasControl(.room, lane: "kick", value: 0.4),
                   CanvasControl(.room, value: 0.1), CanvasControl(.roomSize, value: 0.5)]
        let (kick, kickStore, _, _) = try make(lane: "kick", own: own)
        await kick.summon(request("reverb 55", lane: "kick"))
        #expect(kickStore.config.controls.map(\.kind) == [.fader(target: .room, lane: "kick"), .fader(target: .roomSize, lane: nil)])
        #expect(kick.lastSummon?.set == .init(target: .room, variable: "$room9", value: 0.55, from: 0.4, clamped: false, written: "55"))
        #expect(kick.lastSummon?.canvasWide == [.roomSize])
        #expect(kick.lastSummon?.summary == "\"reverb 55\" → Room 55% on kick · with Size ◇")

        let (song, songStore, _, _) = try make(lane: nil, own: own)
        await song.summon(request("reverb 55", lane: nil))
        #expect(songStore.config.controls.prefix(2).map(\.kind) == [.fader(target: .room, lane: nil), .fader(target: .roomSize, lane: nil)])
        #expect(song.lastSummon?.set?.from == 0.1)
        #expect(song.lastSummon?.summary.hasPrefix("\"reverb 55\" → Room 55% on every lane") == true)
    }

    @Test func theGateLetsACanvasControlNameNoLane_andNothingElse() throws {
        let (_, store, toy, canvas) = try make(lane: "hat", own: Self.own)
        let wide = Gate.Canvas(api: canvas!, section: store.section)
        let plain = Gate.Canvas(api: toy, section: store.section)
        #expect(wide.canvasTargets == Set(Self.own.map(\.target)))
        let room = """
            root = Patch([], [], [], [], [p9])
            $r = 0.5
            p9 = Panel(["m9"], "reverb", [Fader("Room", "room", $r)])
            """
        #expect(Gate().check(room, base: Programs.a, canvas: wide).passed)
        #expect(Gate().check(room, base: Programs.a, canvas: plain).messages
            == ["p9: its word m9 lies over hat; each fader names that lane [scope]"])
        // A gain is a lane's own even there: written over the hats, it names them.
        let gain = room.replacingOccurrences(of: #"Fader("Room", "room", $r)"#, with: #"Fader("Gain", "gain", $r)"#)
        #expect(Gate().check(gain, base: Programs.a, canvas: wide).messages
            == ["p9: its word m9 lies over hat; each fader names that lane [scope]"])
    }
}
