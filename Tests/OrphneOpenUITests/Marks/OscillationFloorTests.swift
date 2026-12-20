import Foundation
import OrphneOpenUI
import Testing

/// The size a roll or a swing must reach in one tall band (a whole block drawn as one lane): the floor's height, and
/// only a quarter beat of width. A narrow one reads; one under the floor's height, or under a quarter beat, stays
/// writing. Each shape here passes the shape rules, so only the floor decides.
struct OscillationFloorTests {
    /// A block as one band, 500 pt tall at 250 pt a beat: a roll or a swing needs 65 pt of height and 62.5 pt of width.
    private let canvas = MarkCanvas(lanes: [.init(name: "block", y: 0..<500)], beatsPerBar: 4, pointsPerBeat: 250)

    private func kinds(_ points: [(Double, Double)]) -> [MarkKind] {
        let stroke = MarkStroke(points: points.enumerated().map { index, point in
            MarkPoint(x: point.0, y: point.1, time: 0.4 * Double(index) / Double(points.count - 1))
        })
        return MarkRecognizer.recognize([stroke], in: canvas).map(\.kind)
    }

    /// A roll of straight legs, `width` × `height` pt.
    private func roll(width: Double, height: Double, legs: Int = 6) -> [(Double, Double)] {
        (0...legs).map { leg in (100 + width * Double(leg) / Double(legs), leg.isMultiple(of: 2) ? 200 + height : 200) }
    }

    /// A swing of two whole waves, `width` × `height` pt.
    private func swing(width: Double = 320, height: Double) -> [(Double, Double)] {
        (0...80).map { step in (100 + width * Double(step) / 80, 180 + height / 2 * sin(Double(step) * .pi / 20)) }
    }

    @Test func aNarrowRollOrSwingIsRead() {
        // Under half a beat: declined while a roll or a swing needed half a beat of width.
        #expect(kinds(roll(width: 100, height: 90, legs: 4)) == [.zigzag], "0.4 beat")
        #expect(kinds(roll(width: 80, height: 70)) == [.zigzag], "a third of a beat")
        #expect(kinds(swing(width: 120, height: 70)) == [.wave], "half a beat, just under")
        #expect(kinds(swing(width: 100, height: 80)) == [.wave], "0.4 beat")
    }

    @Test func aShortOrVeryNarrowSquiggleStaysWriting() {
        // Handwriting reaches about the floor's height, and some letters pass the shape rules as a zigzag.
        #expect(kinds(roll(width: 168, height: 60)) == [.unknown], "under the floor's height")
        #expect(kinds(swing(height: 60)) == [.unknown], "under the floor's height")
        #expect(kinds(roll(width: 60, height: 70)) == [.unknown], "under a quarter beat")
        #expect(kinds(roll(width: 56, height: 90, legs: 4)) == [.unknown], "under a quarter beat")
        #expect(kinds(swing(width: 60, height: 80)) == [.unknown], "under a quarter beat")
    }
}
