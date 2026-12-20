import CoreGraphics
import Foundation
import Testing
@testable import OrphneOpenUI

// A canvas the instruments share: every lane spans the full height, so a mark's height no longer says which
// instrument it means. `MarkAim` decides from the instrument in the performer's hand and the hits under the mark.

@MainActor @Suite struct SharedCanvasTests {
    // Hats on every half beat at mid height, a loud kick on 0 and 2, a snare on 1 and 3.
    static let hits: [MarkAim.Hit] =
        stride(from: 0.0, to: 4, by: 0.5).map { MarkAim.Hit(lane: "hat", beat: $0, height: 0.45) }
        + [0.0, 2].map { MarkAim.Hit(lane: "kick", beat: $0, height: 0.9) }
        + [1.0, 3].map { MarkAim.Hit(lane: "snare", beat: $0, height: 0.7) }
    static let all = ["hat", "kick", "snare"]

    static func aim(_ kind: MarkKind, _ from: Double, _ to: Double, heights: ClosedRange<Double>? = nil, selected: String?,
                    showing: [String] = all, hits: [MarkAim.Hit] = hits) -> MarkAim? {
        MarkAim.aim(kind: kind, span: BeatSpan(from: from, to: to), heights: heights, selected: selected, showing: showing, hits: hits)
    }

    // MARK: The rule

    @Test func aMarkActsOnTheInstrumentInHand() {
        // A zigzag marks a stretch of time: the selected instrument has hits in it, at whatever height.
        let roll = Self.aim(.zigzag, 3, 4, heights: 0.8...0.95, selected: "hat")
        #expect(roll == MarkAim(lanes: ["hat"], others: ["snare", "kick"], reason: .selected))
        // The same zigzag with the snare in hand rolls the snare.
        #expect(Self.aim(.zigzag, 3, 4, heights: 0.8...0.95, selected: "snare")?.lanes == ["snare"])
    }

    @Test func aMarkOverNoneOfItsHitsActsOnTheInstrumentItCovers() {
        // The kick is in hand, but it has no hit in beats 2.75-3.75: the snare and the hats do.
        let roll = Self.aim(.zigzag, 2.75, 3.75, heights: 0.6...0.8, selected: "kick")
        // The snare's hit is inside the zigzag; the hats' are below it. The snare is acted on, the hats offered next.
        #expect(roll == MarkAim(lanes: ["snare"], others: ["hat", "kick"], reason: .covered))
        // No hit inside the mark, but hits in its beats: the instrument with the most of them.
        let high = Self.aim(.zigzag, 2.75, 3.75, heights: 0.97...1, selected: "kick", hits: Self.hits.filter { $0.lane != "snare" })
        #expect(high == MarkAim(lanes: ["hat"], others: ["kick", "snare"], reason: .under))
    }

    @Test func aCircleActsOnTheHitsItEncloses() {
        // The hats are in hand, but the circle is round the loud kick on beat 2 and holds no hat.
        let round = Self.aim(.circle, 1.9, 2.1, heights: 0.8...1, selected: "hat")
        #expect(round == MarkAim(lanes: ["kick"], others: ["hat", "snare"], reason: .covered))
        // Round the hat on the same beat, it is the hats.
        #expect(Self.aim(.circle, 1.9, 2.1, heights: 0.35...0.55, selected: "hat") == MarkAim(lanes: ["hat"], others: ["kick", "snare"], reason: .selected))
        // Round nothing, on a beat where the instrument in hand plays: still that instrument.
        #expect(Self.aim(.x, 1.9, 2.1, heights: 0...0.1, selected: "hat")?.lanes == ["hat"])
    }

    @Test func aMarkOverNoHitsGoesToTheInstrumentInHand_orNowhere() {
        let empty = Self.aim(.zigzag, 1, 2, selected: "snare", hits: [])
        #expect(empty == MarkAim(lanes: ["snare"], others: ["hat", "kick"], reason: .selectedNoHits))
        #expect(Self.aim(.zigzag, 1, 2, selected: nil, hits: []) == nil)
        // With nothing in hand the hits alone decide.
        #expect(Self.aim(.x, 0.9, 1.1, heights: 0.6...0.8, selected: nil) == MarkAim(lanes: ["snare"], others: ["hat", "kick"], reason: .covered))
    }

    @Test func onlyTheInstrumentsShowingCount() {
        // The filter hides the hats: they are never acted on, in hand or not, and never offered.
        let hidden = Self.aim(.zigzag, 0, 1, selected: "hat", showing: ["kick", "snare"])
        #expect(hidden == MarkAim(lanes: ["kick"], others: ["snare"], reason: .covered))
        #expect(Self.aim(.zigzag, 0.2, 0.8, selected: "hat", showing: ["kick", "snare"]) == nil)
        #expect(Self.aim(.zigzag, 0, 1, selected: "kick", showing: []) == nil)
    }

    @Test func aLineActsOnEveryInstrumentWhoseHitsItCovers() {
        // A rising line over the whole bar, from low to high: it covers hats, snare and kick. The one in hand is first.
        let build = Self.aim(.line, 0, 4, heights: 0.3...0.95, selected: "snare")
        #expect(build == MarkAim(lanes: ["snare", "hat", "kick"], others: [], reason: .selected))
        // A flat-ish line through the hats alone, kick in hand: the hats, which it covers.
        let low = Self.aim(.line, 0.25, 1.75, heights: 0.4...0.5, selected: "kick")
        #expect(low == MarkAim(lanes: ["hat"], others: ["snare", "kick"], reason: .covered))
        // A line over no hit goes the way of any other mark: the instrument in hand, if it plays in those beats.
        #expect(Self.aim(.line, 0, 4, heights: 0...0.1, selected: "kick") == MarkAim(lanes: ["kick"], others: ["hat", "snare"], reason: .selected))
    }

    @Test func theInkOfAMarkGivesItsHeights() throws {
        let strokes = [MarkStroke(points: [MarkPoint(x: 0, y: 150, time: 0), MarkPoint(x: 40, y: 250, time: 0.1)])]
        let heights = try #require(MarkAim.heights(of: strokes, y: 100..<500))
        #expect(abs(heights.lowerBound - 0.625) < 1e-9 && abs(heights.upperBound - 0.875) < 1e-9)
        #expect(MarkAim.heights(of: [], y: 100..<500) == nil)
        // Ink outside the canvas is held to it.
        #expect(MarkAim.heights(of: [MarkStroke(points: [MarkPoint(x: 0, y: 40, time: 0)])], y: 100..<500) == 1...1)
    }

    // MARK: From ink to a reading on the right instrument

    /// The toy's canvas, shared: hat and kick both span y 40..<440, 120 points to the beat.
    static let markCanvas = MarkCanvas.shared(lanes: ["hat", "kick"], y: 40..<440, beatsPerBar: 4, pointsPerBeat: 120)

    static func zigzag(from: Double, to: Double, top: Double, bottom: Double) -> [MarkStroke] {
        let x = { (beat: Double) in markCanvas.x(atBeat: beat) }
        let path = MarksToGateTests.path((0...8).map { CGPoint(x: x(from + (to - from) * Double($0) / 8), y: $0 % 2 == 0 ? bottom : top) })
        return SyntheticMarks.strokes([path])
    }

    @Test func aSharedCanvasReadsShapesAsBefore_andListsEveryLane() throws {
        let strokes = Self.zigzag(from: 7, to: 8, top: 90, bottom: 150)
        let readings = MarkRecognizer.recognize(strokes, in: Self.markCanvas)
        let reading = try #require(readings.first)
        #expect(readings.count == 1 && reading.kind == .zigzag)
        // The reading cannot tell the instruments apart: it lists them all, in canvas order.
        #expect(reading.region.lanes == ["hat", "kick"])
        #expect(abs(reading.region.from - 7) < 0.05 && abs(reading.region.to - 8) < 0.05)
        // Heights are measured over the whole canvas.
        let heights = try #require(MarkAim.heights(of: strokes, y: 40..<440))
        #expect(abs(heights.lowerBound - 0.725) < 0.01 && abs(heights.upperBound - 0.875) < 0.01)

        // A rising line from the bottom quarter to the top quarter of the canvas.
        let x = { (beat: Double) in Self.markCanvas.x(atBeat: beat) }
        let line = SyntheticMarks.strokes([MarksToGateTests.path([CGPoint(x: x(4), y: 340), CGPoint(x: x(8), y: 140)])])
        let rising = try #require(MarkRecognizer.recognize(line, in: Self.markCanvas).first)
        guard case .line(_, let start, let end) = rising.geometry else {
            Issue.record("read as \(rising.kind)")
            return
        }
        #expect(abs(start - 0.25) < 0.03 && abs(end - 0.75) < 0.03)
    }

    func make() throws -> (pipeline: MarkPipeline, store: ProgramStore, marked: MarkedInstrument, log: EventLog) {
        let marked = MarkedInstrument(ToyInstrument.demo())
        let store = try ProgramStore(program: Programs.a, api: marked, section: UUID())
        let log = EventLog()
        return (MarkPipeline(store: store, api: marked, emit: log.record), store, marked, log)
    }

    @Test func undoingRemovalPreservesDrawingOrder() throws {
        let marked = try make().marked
        let original = ["m3", "m7", "m10"].map {
            CanvasDescription.DrawnMark(id: $0, kind: .unknown, span: BeatSpan(from: 0, to: 1), lanes: ["hat"])
        }
        for mark in original { marked.add(mark) }
        marked.remove(id: "m3")
        marked.remove(id: "m7")
        for i in 0...1 { marked.restore(original[i], at: i) }
        #expect(marked.marks == original)
    }

    /// A zigzag over beats 6-7, drawn high on the shared canvas, as the request the app would make for it.
    func rollRequest(selected: String?, hits: [MarkAim.Hit]) throws -> MarkRequest {
        let strokes = Self.zigzag(from: 6, to: 7, top: 90, bottom: 150)
        let reading = try #require(MarkRecognizer.recognize(strokes, in: Self.markCanvas).first)
        var plain = MarkRequest(id: "m9", reading: reading)
        plain.word = "roll"
        let aim = try #require(MarkAim.aim(kind: reading.kind, span: plain.mark.span, heights: MarkAim.heights(of: strokes, y: 40..<440),
                                           selected: selected, showing: ["hat", "kick"], hits: hits))
        return plain.aimed(aim)
    }

    static let toyHits: [MarkAim.Hit] = ToyInstrument.demoStrokes.compactMap { stroke in
        stroke.lane.map { MarkAim.Hit(lane: $0, beat: stroke.beat, height: stroke.height) }
    }

    @Test func rollOnASelectionAcrossLanesSharesOneRate() async throws {
        let (pipeline, store, marked, _) = try make()
        var mark = CanvasDescription.DrawnMark(id: "m9", kind: .unknown, span: BeatSpan(from: 0, to: 8), lanes: ["hat", "kick"])
        mark.writtenRoll = true
        marked.add(mark)
        let request = MarkRequest(mark: mark, geometry: .unknown, word: "roll")
        #expect(await pipeline.run(request) == .onDevice(reason: nil))
        #expect(store.config.ops.map(\.lane).sorted() == ["hat", "kick"])
        #expect(store.setValue(.number(5), for: "$roll"))
        #expect(store.config.ops.map(\.action) == [.stutter(rate: 5), .stutter(rate: 5)])
    }

    @Test func aWrittenRollTargetsTheInstrumentInHand_andReadAsMovesItToTheOther() async throws {
        let (pipeline, store, marked, _) = try make()
        // Without an aim the reading would land on the canvas's first lane, whatever is in hand.
        let request = try rollRequest(selected: "kick", hits: Self.toyHits)
        #expect(request.mark.lanes == ["kick"] && request.aim?.reason == .selected)
        #expect(request.title == "roll · kick · beats 6–7")
        marked.add(request.mark)

        let template = try #require(W0Templates.patch(for: request, program: store.program, canvas: marked.describe(section: store.section)))
        #expect(template.summary == "roll ×3 · kick")
        #expect(await pipeline.run(request) == .onDevice(reason: nil))
        #expect(store.program.contains(#"r9 = Stutter(["m9"], "roll these hits", kick, 6, 7, $roll)"#))
        #expect(store.config.ops.map(\.lane) == ["kick"])
        #expect(store.setValue(.number(3), for: "$roll"))

        // "Read as…" offers the other instrument; taking it moves the same reading, by name.
        let offers = W0Templates.reaimings(of: request)
        #expect(offers.map(\.label) == ["on hat"])
        let other = try #require(offers.first).request
        #expect(other.mark.lanes == ["hat"] && other.aim == MarkAim(lanes: ["hat"], others: ["kick"], reason: .chosen))
        marked.add(other.mark)
        #expect(pipeline.reread(other) != nil)
        #expect(store.program.contains(#"r9 = Stutter(["m9"], "roll these hits", hats, 6, 7, $roll)"#))
        #expect(store.config.ops.map(\.lane) == ["hat"])
        // The roll keeps its fader, where the performer left it.
        #expect(store.value(of: "$roll") == .number(3) && !store.program.contains("$roll2"))
        // One undo step back to the kick.
        #expect(store.undo() && store.config.ops.map(\.lane) == ["kick"])
        // Another shape keeps the instrument.
        #expect(W0Templates.rereadings(of: other).allSatisfy { $0.request.aim == other.aim && $0.request.mark.lanes == ["hat"] })
    }

    @Test func theGateKeepsAReadingToTheInstrumentTheMarkActsOn() throws {
        let (_, store, marked, _) = try make()
        let request = try rollRequest(selected: "hat", hits: Self.toyHits)
        marked.add(request.mark)
        func roll(on lane: String) -> GateResult {
            Gate().check("""
                root = Patch([hats, kick], [indigo], [], [r9], [])
                $roll = 3
                r9 = Stutter(["m9"], "roll the last beat", \(lane), 6, 7, $roll)
                """, base: store.program, api: marked, section: store.section)
        }
        #expect(roll(on: "hats").passed)
        // Both instruments are under the ink on a shared canvas, but the mark acts on the hats alone.
        #expect(roll(on: "kick").codes == ["scope"])
    }

    @Test func theWriterIsToldWhichInstrumentTheMarkActsOn() throws {
        let (_, store, marked, _) = try make()
        let request = try rollRequest(selected: "kick", hits: Self.toyHits)
        marked.add(request.mark)
        let canvas = marked.describe(section: store.section)
        let prompt = MarkPrompt.request(request, program: store.program, state: store.state, canvas: canvas,
                                        hits: marked.preview(store.config, section: store.section), applied: nil)
        #expect(prompt.contains("This mark acts on kick (the instrument in the performer's hand): write readings on kick only."))
        #expect(prompt.contains("Mark m9: roll on kick, beats"))
        // A request with no aim says nothing of a shared canvas.
        let stacked = MarkPrompt.request(Requests.roll, program: store.program, state: store.state, canvas: canvas, hits: [], applied: nil)
        #expect(!stacked.contains("share one canvas"))
    }
}
