import CoreGraphics
import OrphneOpenUI
import Testing

struct InstrumentChipTests {
    private let reader = InstrumentChipRecognizer(
        bounds: CGRect(x: 0, y: 0, width: 320, height: 60),
        chips: [7: CGRect(x: 14, y: 15, width: 68, height: 30),
                2: CGRect(x: 88, y: 15, width: 80, height: 30),
                9: CGRect(x: 174, y: 15, width: 66, height: 30)],
        hidden: CGRect(x: 246, y: 19, width: 64, height: 22)
    )

    private func loop(at center: CGPoint, rx: Double, ry: Double, phase: Double = 0) -> [CGPoint] {
        (0...60).map { i in
            let t = phase + .pi * 1.98 * Double(i) / 60
            return CGPoint(x: center.x + rx * cos(t) + 1.25 * sin(7 * t),
                           y: center.y + ry * sin(t) + 0.8 * cos(5 * t))
        }
    }

    @Test func tenOfEachGestureOnDifferentChips() {
        let ids = [7, 2, 9]
        let ink = InstrumentChipRecognizer(bounds: reader.bounds, chips: reader.chips, hidden: reader.hidden, markPen: false)
        for i in 0..<10 {
            let index = i % 3
            let id = ids[index]
            let x = reader.chips[id]!.midX
            let y = reader.chips[id]!.midY
            let width = 29 + Double(i)
            let height = 19 + Double(i)
            let last = min(2, index + i % 2)
            let half = (reader.chips[ids[last]]!.midX - x) / 2
            let oval = loop(at: CGPoint(x: x + half, y: y), rx: width + half, ry: height, phase: Double(i))
            let scrub = (0...5).map { j in
                CGPoint(x: x + (j.isMultiple(of: 2) ? width : -width), y: y - 10 + 4 * Double(j) + sin(Double(i * j)))
            }
            let slash = [CGPoint(x: x - width / 2, y: y - height / 2), CGPoint(x: x + width / 2, y: y + height / 2)]
            let cross = slash.map { CGPoint(x: 2 * x - $0.x, y: $0.y + 1) }
            func stroke(_ path: [CGPoint]) -> [CGPoint] { i.isMultiple(of: 2) ? path : path.reversed() }
            let group = Set(ids[index...last])
            let strokes = SyntheticMarks.strokes([stroke(oval)])
            #expect(reader.gesture(for: strokes) == .target(group))
            #expect(ink.gesture(for: strokes) == .target(group))
            #expect(reader.gesture(for: SyntheticMarks.strokes([stroke(scrub)])) == nil)
            let pair = i.isMultiple(of: 2) ? [slash, cross] : [stroke(cross), slash]
            #expect(reader.gesture(for: SyntheticMarks.strokes(pair, gap: 0.4)) == nil)
        }
    }

    @Test func checksAndHorizontalStrokesDoNothing() {
        let ink = InstrumentChipRecognizer(bounds: reader.bounds, chips: reader.chips, hidden: reader.hidden, markPen: false)
        for (id, chip) in reader.chips {
            func points(_ pairs: [(Double, Double)]) -> [CGPoint] {
                pairs.map { CGPoint(x: chip.midX + $0.0, y: chip.midY + $0.1) }
            }
            let oval = [loop(at: CGPoint(x: chip.midX, y: chip.midY), rx: 28, ry: 18)]
            #expect(ink.gesture(for: SyntheticMarks.strokes(oval)) == .target([id]))
            let horizontal = SyntheticMarks.strokes([points([(-26, 0), (27, 0)])])
            #expect(reader.gesture(for: horizontal) == nil)
            for scale in [0.6, 0.9, 1.2] {
                let check = points([(-17, -1), (-12, 6), (-7, 10), (-4, 11), (3, 2), (10, -5), (19, -14)]
                    .map { ($0.0 * scale, $0.1 * scale) })
                let line = points([(-27, -2 * scale), (-11, 0.5), (8, 2 * scale), (25, 1)])
                for reverse in [false, true] {
                    let tick = SyntheticMarks.strokes([reverse ? Array(check.reversed()) : check])
                    let strike = SyntheticMarks.strokes([reverse ? Array(line.reversed()) : line])
                    #expect(reader.gesture(for: tick) == nil)
                    #expect(reader.gesture(for: strike) == nil)
                    #expect(ink.gesture(for: tick) == nil)
                    #expect(ink.gesture(for: strike) == nil)
                }
            }
            for miss in [
                [(-12.0, 10.0), (-3, -10), (17, 12)],  // caret
                [(-10, 3), (-7, 5), (4, -4)],         // tiny hook
                [(-23, -10), (23, 10)],                // half an X
                [(-22, 13), (24, 13)],                 // underline
                [(-5, 0), (8, 0)],                     // short dash
                [(-22, 0), (-11, 12), (2, -8), (9, 6), (18, -14)]
            ] {
                #expect(reader.gesture(for: SyntheticMarks.strokes([points(miss)])) == nil)
            }
        }
    }

    @Test func hiddenChipAndRectangularSelection() {
        let chip = loop(at: CGPoint(x: 278, y: 30), rx: 36, ry: 20)
        #expect(reader.gesture(for: SyntheticMarks.strokes([chip])) == nil)
        let ambiguous = loop(at: CGPoint(x: 243, y: 30), rx: 70, ry: 18)
        #expect(reader.gesture(for: SyntheticMarks.strokes([ambiguous])) == nil)
        let box = [CGPoint(x: 9, y: 10), CGPoint(x: 241, y: 9), CGPoint(x: 242, y: 49),
                   CGPoint(x: 9, y: 50), CGPoint(x: 10, y: 10)]
        #expect(reader.gesture(for: SyntheticMarks.strokes([box])) == .target([7, 2, 9]))
    }

    @Test func wrappedPaletteAndSmallCross() {
        let wrapped = InstrumentChipRecognizer(
            bounds: CGRect(x: 0, y: 0, width: 110, height: 100),
            chips: [1: CGRect(x: 12, y: 12, width: 36, height: 28),
                    5: CGRect(x: 58, y: 12, width: 36, height: 28),
                    4: CGRect(x: 58, y: 56, width: 36, height: 28)]
        )
        // Chip 5 is within the bounding box, outside the loop.
        let tilted = [CGPoint(x: 4, y: 12), CGPoint(x: 44, y: 5), CGPoint(x: 101, y: 82),
                      CGPoint(x: 60, y: 92), CGPoint(x: 4, y: 12)]
        #expect(wrapped.gesture(for: SyntheticMarks.strokes([tilted])) == .target([1, 4]))
        let a = [CGPoint(x: 70, y: 20), CGPoint(x: 82, y: 32)]
        let b = [CGPoint(x: 70, y: 32), CGPoint(x: 82, y: 20)]
        #expect(wrapped.gesture(for: SyntheticMarks.strokes([a, b])) == nil)
        let vertical = [80, 61, 79, 59, 81].map { CGPoint(x: 76, y: $0) }
        #expect(wrapped.gesture(for: SyntheticMarks.strokes([vertical])) == nil)
    }

    @Test func nearMissesOutsideStartsAndSlowOrIncompleteCrosses() {
        let a = [CGPoint(x: 27, y: 14), CGPoint(x: 68, y: 45)]
        let b = [CGPoint(x: 69, y: 16), CGPoint(x: 28, y: 43)]
        #expect(reader.gesture(for: SyntheticMarks.strokes([a, b], gap: 0.401)) == nil)
        #expect(reader.gesture(for: SyntheticMarks.strokes([a, [CGPoint(x: 69, y: -1), b[1]]])) == nil)
        let oval = loop(at: CGPoint(x: 48, y: 30), rx: 41, ry: 21)
        let fromMusic = [CGPoint(x: 89, y: 60)] + oval
        let touch = [CGPoint(x: 48, y: 30)]
        let swipe = [CGPoint(x: 48, y: 30), CGPoint(x: 243, y: 31)]
        let scrub = [96, 20, 77, 20, 78].map { CGPoint(x: $0, y: 30) }
        let wide = [28, 123, 22, 120, 33].map { CGPoint(x: $0, y: 30) }
        let graze = [77, 87, 70, 84, 70].map { CGPoint(x: $0, y: 30) }
        let between = loop(at: CGPoint(x: 85, y: 30), rx: 20, ry: 18)
        for points in [a, b, touch, swipe, fromMusic, Array(oval.prefix(38)), scrub, wide, graze, between] {
            #expect(reader.gesture(for: SyntheticMarks.strokes([points])) == nil)
        }
    }

    @Test func everySyntheticMusicMarkStartingAtTheBoundaryStaysMusic() {
        for kind in MarkKind.allCases where kind != .unknown {
            for sample in SyntheticMarks.matrix(for: kind) {
                let origin = sample.strokes[0].points[0]
                let strokes = sample.strokes.map { stroke in
                    MarkStroke(points: stroke.points.map {
                        MarkPoint(x: 48 + ($0.x - origin.x), y: reader.bounds.maxY + ($0.y - origin.y), time: $0.time)
                    })
                }
                #expect(reader.gesture(for: strokes) == nil)
            }
        }
    }
}
