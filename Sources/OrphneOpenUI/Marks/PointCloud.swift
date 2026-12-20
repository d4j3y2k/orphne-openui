import CoreGraphics
import Foundation

/// A small $P-style recognizer (Vatavu, Anthony & Wobbrock, 2012). Geometry limits the
/// candidate families. Only compare to templates for the shapes that are still possible.
enum PointCloud {
    private static let count = 20

    static func scores(_ strokes: [[CGPoint]], for kinds: [MarkKind]) -> [MarkKind: Double] {
        let input = normalize(strokes)
        guard !input.isEmpty else { return [:] }
        var result = [MarkKind: Double]()
        var distances = [Double](repeating: 0, count: count * count)
        for kind in kinds {
            var best = Double.infinity
            for template in templates[kind] ?? [] {
                // Reuse all pair distances across starting points and both traversal directions.
                for i in 0..<count {
                    for j in 0..<count {
                        let delta = input[i] - template[j]
                        distances[i * count + j] = delta.dot(delta)
                    }
                }
                for start in stride(from: 0, to: count, by: 5) {
                    best = min(best, cost(distances, start, transpose: false, limit: best))
                    best = min(best, cost(distances, start, transpose: true, limit: best))
                }
            }
            // Convert weighted mean distance in unit-square coordinates to a similarity.
            let average = best / (Double(count + 1) / 2)
            result[kind] = max(0, 1 - 4 * average)
        }
        return result
    }

    private static func cost(_ distances: [Double], _ start: Int, transpose: Bool, limit: Double) -> Double {
        var free = (1 << count) - 1
        var sum = 0.0
        for step in 0..<count {
            let i = (start + step) % count
            var nearest = Double.infinity
            var match = 0
            var remaining = free
            while remaining != 0 {
                let j = remaining.trailingZeroBitCount
                remaining &= remaining - 1
                let squared = distances[transpose ? j * count + i : i * count + j]
                if squared < nearest {
                    nearest = squared
                    match = j
                }
            }
            free &= ~(1 << match)
            sum += (1 - Double(step) / Double(count)) * sqrt(nearest)
            if sum >= limit { break }
        }
        return sum
    }

    /// Arc-length sampling skips pen lifts. Translate to the centroid and preserve aspect and rotation.
    private static func normalize(_ strokes: [[CGPoint]]) -> [CGPoint] {
        let length = strokes.reduce(0.0) { $0 + $1.pathLength }
        guard length > 0, let last = strokes.last?.last else { return [] }
        let spacing = length / Double(count - 1)
        var samples = [CGPoint]()
        var traveled = 0.0
        for stroke in strokes {
            for (a, b) in zip(stroke, stroke.dropFirst()) {
                let distance = (b - a).length
                guard distance > 0 else { continue }
                while samples.count < count - 1, Double(samples.count) * spacing <= traveled + distance {
                    let t = (Double(samples.count) * spacing - traveled) / distance
                    samples.append(a.toward(b, by: t))
                }
                traveled += distance
            }
        }
        guard samples.count == count - 1 else { return [] }
        samples.append(last)
        let bounds = samples.bounds
        let scale = max(bounds.width, bounds.height, 1e-6)
        let x = samples.reduce(0.0) { $0 + $1.x } / Double(count)
        let y = samples.reduce(0.0) { $0 + $1.y } / Double(count)
        return samples.map { CGPoint(x: ($0.x - x) / scale, y: ($0.y - y) / scale) }
    }

    private static let templates: [MarkKind: [[CGPoint]]] = {
        var result = [MarkKind: [[CGPoint]]]()
        func add(_ kind: MarkKind, _ paths: [[CGPoint]]) {
            result[kind, default: []].append(normalize(paths))
        }
        func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }
        for h in [0.33, 0.65, 1.0, 1.6] {
            add(.box, [[.zero, p(1, 0), p(1, h), p(0, h), .zero]])
            add(.circle, [(0...48).map { i in
                let angle = Double(i) * .pi / 24
                return p(cos(angle), h * sin(angle))
            }])
            add(.x, [[.zero, p(1, h)], [p(1, 0), p(0, h)]])
            add(.line, [[.zero, p(1, h)]])
            add(.line, [[.zero, p(1, -h)]])
        }
        for i in 0..<8 {
            let angle = Double(i) * .pi / 4
            func rotate(_ x: Double, _ y: Double) -> CGPoint {
                p(x * cos(angle) - y * sin(angle), y * cos(angle) + x * sin(angle))
            }
            let tip = rotate(1, 0)
            add(.arrow, [[.zero, tip], [rotate(0.8, -0.12), tip, rotate(0.8, 0.12)]])
        }
        for h in [0.15, 0.45] {
            for cycles in [1, 2, 3] {
                let segments = cycles * 2
                add(.zigzag, [(0...segments).map { p(Double($0) / Double(segments), $0.isMultiple(of: 2) ? 0 : h) }])
                add(.wave, [(0...72).map { i in
                    let t = Double(i) / 72
                    return p(t, h * 0.5 * sin(t * Double(segments) * .pi))
                }])
            }
        }
        return result
    }()
}
