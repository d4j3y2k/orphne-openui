import Foundation
import Testing
@testable import OrphneOpenUI

// A line across lanes gives one reading for each lane it covers: the Build beat's rising line over the kick and
// the hats can move both. Every other mark still gives one reading, and a mark that only dips into a lane does
// not reach it.

@Suite struct LineReadingTests {
    /// Mark m9 over the kick and then the hats, as the recognizer measures a mark that crosses lanes.
    static func mark(kick: ClosedRange<Double>, hat: ClosedRange<Double>, kind: MarkKind = .line) -> CanvasDescription.DrawnMark {
        .init(id: "m9", kind: kind, span: BeatSpan(from: min(kick.lowerBound, hat.lowerBound), to: max(kick.upperBound, hat.upperBound)),
              lanes: ["kick", "hat"],
              laneSpans: [MarkLaneSpan(lane: "kick", from: kick.lowerBound, to: kick.upperBound),
                          MarkLaneSpan(lane: "hat", from: hat.lowerBound, to: hat.upperBound)])
    }

    /// The Build line: just over half of it in the kick lane, the rest in the hats.
    static let build = mark(kick: 6...7.1, hat: 7.1...8)
    /// A line along the kick whose last tenth strays into the hats.
    static let dip = mark(kick: 6...7.8, hat: 7.8...8)

    static func canvas(_ mark: CanvasDescription.DrawnMark) -> Gate.Canvas {
        var canvas = demoCanvas
        canvas.description.marks.append(mark)
        return canvas
    }

    static func request(_ mark: CanvasDescription.DrawnMark) -> MarkRequest {
        MarkRequest(mark: mark, geometry: .line(slopePerBeat: 0.4, startValue: 0.1, endValue: 0.9), confidence: 0.9)
    }

    static let both = """
        root = Patch([hats, kick], [indigo], [], [r9, r9_hats], [])
        r9 = Ramp(["m9"], "bring the kick in", kick, 6, 8, "level", 0.2, 1)
        r9_hats = Ramp(["m9"], "open the hats", hats, 6, 8, "lpf", 0.2, 1)
        """

    // MARK: Coverage

    @Test func aLaneCountsWhenItHoldsAQuarterOfTheMark() {
        let quarter = GateLimits.standard.minLaneCoverage
        #expect(quarter == 0.25)
        #expect(Self.build.lanes(covering: quarter) == ["kick", "hat"])
        #expect(Self.dip.lanes(covering: quarter) == ["kick"])
        // Exactly a quarter counts.
        #expect(Self.mark(kick: 4...7, hat: 7...8).lanes(covering: quarter) == ["kick", "hat"])
        // The mark's first lane is the one the recognizer says it mostly lies on: it always counts.
        #expect(Self.mark(kick: 6...6.2, hat: 6.2...8).lanes(covering: quarter) == ["kick", "hat"])
        // A mark measured without per-lane spans (a box, a circle, an X) covers every lane it lies over.
        let box = CanvasDescription.DrawnMark(id: "m1", kind: .box, span: BeatSpan(from: 0, to: 4), lanes: ["hat", "kick"])
        #expect(box.lanes(covering: quarter) == ["hat", "kick"])
    }

    // MARK: The gate

    @Test func aLineAcrossTwoLanesGivesAReadingOnEach() throws {
        let result = Gate().check(Self.both, base: Programs.a, canvas: Self.canvas(Self.build))
        #expect(result.passed, "\(result.messages)")
        #expect(result.config?.ops.map(\.lane) == ["kick", "hat"])
        #expect(result.config?.ops.map(\.marks) == [["m9"], ["m9"]])
    }

    @Test func butOnlyOneOnEachLane() {
        let third = Gate().check(Self.both.replacingOccurrences(of: "[r9, r9_hats]", with: "[r9, r9_hats, extra]") + "\n"
            + #"extra = Mute(["m9"], "and drop the kick", kick, 6, 8)"#, base: Programs.a, canvas: Self.canvas(Self.build))
        #expect(third.messages == ["extra: mark m9 already has a reading on kick (r9); one reading per addressed lane [mark-reused]"])
    }

    @Test func aLineThatOnlyDipsIntoALaneDoesNotReachIt() {
        let canvas = Self.canvas(Self.dip)
        let onTheHats = Gate().check("""
            root = Patch([hats, kick], [indigo], [], [r9], [])
            r9 = Ramp(["m9"], "open the hats", hats, 6, 8, "lpf", 0.2, 1)
            """, base: Programs.a, canvas: canvas)
        #expect(onTheHats.messages == ["r9: its mark m9 only dips into hat; a reading sits on a lane the mark covers (kick) [scope]"])
        // With one lane covered it is an ordinary mark: one reading.
        #expect(Gate().check(Self.both, base: Programs.a, canvas: canvas).messages
            == ["r9_hats: mark m9 already belongs to r9; one reading per mark [mark-reused]"])
        // A looser limit lets the same patch through: the threshold is the gate's, not the recognizer's.
        var limits = GateLimits()
        limits.minLaneCoverage = 0.05
        #expect(Gate(limits: limits).check(Self.both, base: Programs.a, canvas: canvas).passed)
    }

    @Test func aZigzagAcrossTwoLanesStillGivesOneReading() {
        let zigzag = Self.mark(kick: 6...8, hat: 6...8, kind: .zigzag)
        let two = Gate().check("""
            root = Patch([hats, kick], [indigo], [], [r9, r9_hats], [])
            $roll = 3
            r9 = Stutter(["m9"], "roll the kick", kick, 6, 8, $roll)
            r9_hats = Stutter(["m9"], "roll the hats", hats, 6, 8, $roll)
            """, base: Programs.a, canvas: Self.canvas(zigzag))
        #expect(two.messages == ["r9_hats: mark m9 already belongs to r9; one reading per mark [mark-reused]"])
        // Either lane may carry its one reading.
        #expect(Gate().check("""
            root = Patch([hats, kick], [indigo], [], [r9], [])
            $roll = 3
            r9 = Stutter(["m9"], "roll the hats", hats, 6, 8, $roll)
            """, base: Programs.a, canvas: Self.canvas(zigzag)).passed)
    }

    // MARK: The template

    @MainActor func make(_ mark: CanvasDescription.DrawnMark) throws -> (store: ProgramStore, toy: ToyInstrument) {
        let toy = ToyInstrument(canvas: Self.canvas(mark).description, strokes: ToyInstrument.demoStrokes)
        return (try ProgramStore(program: Programs.a, api: toy, section: UUID()), toy)
    }

    /// Saved linked faders remain playable after retiring the line gesture.
    static let savedBuild = """
            $build = 0
            build = Pin(6, 8, Fader("Build", "hpf", $build, hats))
            r9 = Ramp(["m9"], "duck the kick", kick, 6, 8, "level", 1, 1 - 0.8 * $build)
            r9_hats = Stutter(["m9"], "roll harder", hats, 7, 8, @Round(1 + 3 * $build))
            root = Patch([], [], [], [r9, r9_hats], [build])
            """
}
