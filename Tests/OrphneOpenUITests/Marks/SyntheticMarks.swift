import CoreGraphics
import Foundation
import OrphneOpenUI

enum SyntheticMarks {
    static let canvas = MarkCanvas(
        lanes: [.init(name: "hats", y: 0..<160), .init(name: "kick", y: 160..<320), .init(name: "bass", y: 320..<480)],
        beatsPerBar: 4, beatZeroX: 20, pointsPerBeat: 120,
        blocks: [.init(id: "a", lane: "hats", beats: 0..<4), .init(id: "b", lane: "hats", beats: 4..<8),
                 .init(id: "c", lane: "bass", beats: 2..<6)]
    )

    static func strokes(_ paths: [[CGPoint]], gap: Double = 0.1) -> [MarkStroke] {
        var time = 0.0
        return paths.map { path in
            let points = path.map { p in
                time += 0.004
                return MarkPoint(x: p.x, y: p.y, time: time, force: 0.4)
            }
            time += gap - 0.004
            return MarkStroke(points: points)
        }
    }

    // Independent from the matcher's templates. Draw a polyline with irregular sample density.
    private static func sample(_ vertices: [CGPoint]) -> [CGPoint] {
        var output = [vertices[0]]
        for (a, b) in zip(vertices, vertices.dropFirst()) {
            let count = max(1, Int(hypot(b.x - a.x, b.y - a.y) / 2.5))
            for i in 1...count {
                let t = pow(Double(i) / Double(count), 1.2)
                output.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            }
        }
        return output
    }

    static func arrow(from tail: CGPoint, to tip: CGPoint, form: Int) -> [[CGPoint]] {
        let dx = tip.x - tail.x
        let dy = tip.y - tail.y
        let a = CGPoint(x: tip.x - 0.19 * dx - 0.14 * dy, y: tip.y - 0.19 * dy + 0.14 * dx)
        let b = CGPoint(x: tip.x - 0.22 * dx + 0.12 * dy, y: tip.y - 0.22 * dy - 0.12 * dx)
        switch form {
        case 0: return [[tail, tip, a]]
        case 1: return [[tail, tip, a, tip, b]]
        case 2: return [[tail, tip], [a, tip, b]]
        default: return [[tail, tip], [a, tip], [tip, b]]
        }
    }

    struct Sample {
        let kind: MarkKind
        let label: String
        let strokes: [MarkStroke]
    }

    /// Vary size, position, pen direction, phase/slope/arrow orientation and three amounts of wobble.
    static func matrix(for kind: MarkKind) -> [Sample] {
        var cases = [Sample]()
        var seed: UInt64 = 0xAFFE
        func jitter() -> Double {
            seed = seed &* 6364136223846793005 &+ 1
            return Double(seed >> 32) / Double(UInt32.max) * 2 - 1
        }
        for (size, w) in [76.0, 137, 226].enumerated() {
            let h = [34.0, 58, 86][size]
            for lane in 0..<3 {
                let x = [80.0, 365, 635][lane]
                let y = Double(lane) * 160 + 80
                for flip in [false, true] {
                    for reverse in [false, true] {
                        for noise in [0.0, 0.014, 0.033] {
                            func p(_ u: Double, _ v: Double) -> CGPoint {
                                CGPoint(x: x + w * u, y: y + h * (flip ? -v : v))
                            }
                            var paths: [[CGPoint]]
                            switch kind {
                            case .box:
                                paths = [[p(0, -0.5), p(1, -0.5), p(1, 0.5), p(0, 0.5), p(0, -0.47)]]
                                if flip {
                                    paths += [0.18, 0.42, 0.76].map { [p($0, 0.1), p($0 + 0.10, 0.12)] }
                                }
                            case .circle:
                                paths = [(0...90).map { i in
                                    let angle = Double(i) / 90 * 2 * .pi + 0.6
                                    return p(0.5 + 0.5 * cos(angle), 0.5 * sin(angle))
                                }]
                            case .arrow:
                                let angle = .pi * Double((size + 3 * lane + (flip ? 4 : 0)) % 8) / 4
                                let tip = p(0.5, 0)
                                let tail = CGPoint(x: tip.x - w * cos(angle), y: tip.y - w * sin(angle))
                                paths = arrow(from: tail, to: tip, form: cases.count % 4)
                            case .zigzag:
                                let legs = 5 + size
                                paths = [(0...legs).map { p(Double($0) / Double(legs), $0.isMultiple(of: 2) ? -0.5 : 0.5) }]
                            case .wave:
                                let cycles = [1.25, 2.25, 3.5][size]
                                paths = [(0...96).map { i in
                                    let t = Double(i) / 96
                                    return p(t, 0.45 * sin(t * cycles * 2 * .pi + 0.15))
                                }]
                            case .line:
                                paths = [[p(0, 0.48), p(1, -0.48)]]
                            case .x:
                                paths = [[p(0.27, -0.5), p(0.77, 0.41)], [p(0.73, -0.4), p(0.26, 0.48)]]
                            case .unknown:
                                continue
                            }
                            if reverse { paths = paths.reversed().map { Array($0.reversed()) } }
                            let noisy = paths.map { vertices in
                                sample(vertices).enumerated().map { i, point in
                                    let shift = noise * h
                                    let t = Double(i)
                                    return CGPoint(x: point.x + shift * (0.6 * jitter() + sin(t / 11)),
                                                   y: point.y + shift * (0.6 * jitter() + cos(t / 9)))
                                }
                            }
                            let label = "\(kind) size=\(size) lane=\(lane) flip=\(flip) reversed=\(reverse) noise=\(noise)"
                            cases.append(Sample(kind: kind, label: label, strokes: strokes(noisy)))
                        }
                    }
                }
            }
        }
        return cases
    }
}
