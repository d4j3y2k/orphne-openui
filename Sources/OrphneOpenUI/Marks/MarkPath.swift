import CoreGraphics
import Foundation

extension CGPoint {
    static func - (lhs: Self, rhs: Self) -> Self { Self(x: lhs.x - rhs.x, y: lhs.y - rhs.y) }
    func dot(_ q: Self) -> Double { x * q.x + y * q.y }
    func cross(_ q: Self) -> Double { x * q.y - y * q.x }
    var length: Double { hypot(x, y) }
    var unit: Self {
        let d = length
        return d > 0 ? Self(x: x / d, y: y / d) : .zero
    }

    func toward(_ q: Self, by t: Double) -> Self {
        Self(x: x + (q.x - x) * t, y: y + (q.y - y) * t)
    }

    func distance(to a: Self, _ b: Self) -> Double {
        let delta = b - a
        let t = (self - a).dot(delta) / max(delta.dot(delta), 1e-12)
        return (self - a.toward(b, by: min(1, max(0, t)))).length
    }
}

extension Array where Element == CGPoint {
    var bounds: CGRect {
        reduce(.null) { $0.union(CGRect(origin: $1, size: .zero)) }
    }

    var pathLength: Double {
        zip(self, dropFirst()).reduce(0) { $0 + ($1.1 - $1.0).length }
    }

    /// Walk along the stroke in either direction, independent of sample density.
    func point(_ distance: Double, from index: Int, step: Int) -> CGPoint {
        var i = index
        var remaining = distance
        while indices.contains(i + step) {
            let length = (self[i + step] - self[i]).length
            if length > 0, length >= remaining {
                return self[i].toward(self[i + step], by: remaining / length)
            }
            remaining -= length
            i += step
        }
        return self[i]
    }

    // Iterative Ramer-Douglas-Peucker. Preserve turns and endpoints even at uneven Pencil sampling rates.
    func simplified(tolerance: Double) -> Self {
        guard count > 2 else { return self }
        var keep = [Bool](repeating: false, count: count)
        keep[0] = true
        keep[count - 1] = true
        var stack = [(0, count - 1)]
        while let (i, j) = stack.popLast() {
            var farthest = tolerance
            var pivot = i
            for k in (i + 1)..<j {
                let distance = self[k].distance(to: self[i], self[j])
                if distance > farthest {
                    pivot = k
                    farthest = distance
                }
            }
            if pivot != i {
                keep[pivot] = true
                stack.append((i, pivot))
                stack.append((pivot, j))
            }
        }
        return indices.compactMap { keep[$0] ? self[$0] : nil }
    }
}

struct MarkPath {
    let index: Int
    let start: TimeInterval
    let end: TimeInterval
    let points: [CGPoint]
    let bounds: CGRect
    let simple: [CGPoint]
    let length: Double

    init?(_ stroke: MarkStroke, index: Int) {
        guard let first = stroke.points.first, let last = stroke.points.last,
              stroke.points.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.time.isFinite }) else { return nil }
        self.index = index
        start = first.time
        end = last.time
        points = stroke.points.map { CGPoint(x: $0.x, y: $0.y) }
        bounds = points.bounds
        let diagonal = hypot(bounds.width, bounds.height)
        simple = points.simplified(tolerance: min(4, max(1.5, diagonal * 0.025)))
        length = simple.pathLength
    }

    var chord: CGPoint { points[points.count - 1] - points[0] }
    var center: CGPoint { CGPoint(x: bounds.midX, y: bounds.midY) }
    var straightness: Double { chord.length / max(1, length) }

    /// A held pen creeping sideways and an accidental flick are poor commands. Very sparse
    /// polylines (including callers supplying just the corners) don't give a reliable top speed.
    var deliberate: Bool {
        let duration = end - start
        guard duration > 0 else { return duration == 0 }
        let speed = length / duration
        return speed >= 100 && (points.count < 12 || speed <= 6_500)
    }
}

extension Array where Element == MarkPath {
    var bounds: CGRect { reduce(.null) { $0.union($1.bounds) } }
    var strokeIndices: [Int] { map(\.index) }
}
