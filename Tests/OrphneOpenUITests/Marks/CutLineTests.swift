import CoreGraphics
import Foundation
import OrphneOpenUI
import Testing

/// Synthetic cut gestures, including the other shapes most likely to be mistaken for cuts.
struct CutLineTests {
    private static let canvas = SyntheticMarks.canvas

    /// A hand-drawn upright line: `lean` is its width over its height, `wobble` a slow sideways drift in points,
    /// `hook` a short flick where the pen lifts.
    private static func upright(x: Double, from top: Double, to bottom: Double, lean: Double = 0, wobble: Double = 0,
                                hook: Double = 0, upward: Bool = false) -> [CGPoint] {
        let height = bottom - top
        let steps = max(8, Int(height / 2.5))
        var points = (0...steps).map { i -> CGPoint in
            let t = Double(i) / Double(steps)
            return CGPoint(x: x + lean * height * (t - 0.5) + wobble * sin(t * 7), y: top + height * t)
        }
        if hook > 0, let last = points.last {
            points += (1...3).map { CGPoint(x: last.x + hook * Double($0) / 3, y: last.y - hook * Double($0) / 6) }
        }
        return upward ? points.reversed() : points
    }

    /// The ink's x at height `y`.
    static func inkX(_ stroke: MarkStroke, at y: Double) -> Double {
        stroke.points.min { abs($0.y - y) < abs($1.y - y) }!.x
    }

    @Test func recognizeStillReadsAnUprightLineAsUnknown() {
        let strokes = SyntheticMarks.strokes([Self.upright(x: 300, from: 10, to: 150)])
        let readings = MarkRecognizer.recognize(strokes, in: Self.canvas)
        #expect(readings.map(\.kind) == [.unknown])
        #expect(MarkRecognizer.cuts(strokes, in: Self.canvas).isEmpty)
    }

    @Test func arrowsAreNeverCuts_straightDownOrUp_inEveryForm() {
        var arrows = 0
        for x in [200.0, 420, 700] {
            for (tail, tip) in [(30.0, 300.0), (300, 30), (20, 140), (150, 12), (40, 470)] {
                for lean in [-25.0, 0, 18] {
                    for form in 0..<4 {
                        let paths = SyntheticMarks.arrow(from: CGPoint(x: x, y: tail), to: CGPoint(x: x + lean, y: tip), form: form)
                        let strokes = SyntheticMarks.strokes(paths)
                        #expect(MarkRecognizer.cuts(strokes, in: Self.canvas).isEmpty, "arrow x \(x) \(tail)→\(tip) lean \(lean) form \(form)")
                        // And it is still the arrow it was.
                        #expect(MarkRecognizer.recognize(strokes, in: Self.canvas).first?.kind == .arrow, "arrow x \(x) \(tail)→\(tip) lean \(lean) form \(form)")
                        arrows += 1
                    }
                }
            }
        }
        #expect(arrows == 180)
    }

    @Test func noOtherMarkIsACut() {
        // Every synthetic mark of the vocabulary, ramps included: rising and falling lines of every size.
        for kind in MarkKind.allCases where kind != .unknown {
            for sample in SyntheticMarks.matrix(for: kind) {
                #expect(MarkRecognizer.cuts(sample.strokes, in: Self.canvas).isEmpty, "\(sample.label)")
            }
        }
        // Steep ramps: a build over half a beat, a fade from one lane into the next.
        for (dx, dy) in [(60.0, -150.0), (45, 150), (90, -300), (120, 300), (38, -120)] {
            let path = (0...40).map { i in CGPoint(x: 300 + dx * Double(i) / 40, y: 240 + dy * (Double(i) / 40 - 0.5)) }
            let strokes = SyntheticMarks.strokes([path])
            #expect(MarkRecognizer.cuts(strokes, in: Self.canvas).isEmpty, "ramp \(dx) × \(dy)")
            #expect(MarkRecognizer.recognize(strokes, in: Self.canvas).first?.kind == .line, "ramp \(dx) × \(dy)")
        }
    }
}
