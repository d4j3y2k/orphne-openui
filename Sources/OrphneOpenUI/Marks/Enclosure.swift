import CoreGraphics
import Foundation

/// Separate interior strokes before scoring the outline, so a dense rhythm doesn't change its shape.
struct Enclosure {
    let outline: [MarkPath]
    let dashes: [MarkPath]
    private let area: Double
    private let unitRing: [CGPoint]

    init?(_ paths: [MarkPath], seam: Double? = nil, minimumFill: Double = 0.5) {
        let bounds = paths.bounds
        let side = min(bounds.width, bounds.height)
        guard side >= 18 else { return nil }
        let inside = bounds.insetBy(dx: 0.04 * side, dy: 0.04 * side)
        var outer = [MarkPath]()
        var inner = [MarkPath]()
        for path in paths {
            if path.length >= 3, path.length <= 0.5 * max(bounds.width, bounds.height),
               path.straightness > 0.65, inside.contains(path.center) {
                inner.append(path)
            } else {
                outer.append(path)
            }
        }

        // An accent often overshoots its starting point. Keep the seam tighter for
        // small letter-sized loops and multi-stroke outlines.
        let tolerance: Double = seam ?? (outer.count == 1 && side >= 50 ? 0.5 * side : 0.2 * side)
        guard let ring = Self.join(outer, tolerance: tolerance),
              inner.allSatisfy({ Self.contains($0.center, ring) }) else { return nil }
        let unit = ring.map {
            CGPoint(x: ($0.x - bounds.minX) / bounds.width, y: ($0.y - bounds.minY) / bounds.height)
        }
        let edges = zip(unit, unit.dropFirst())
        unitRing = unit
        area = abs(edges.reduce(0.0) { $0 + $1.0.cross($1.1) }) / 2
        guard (minimumFill...1.1).contains(area), unit.pathLength <= 4.8 else { return nil }
        outline = outer
        dashes = inner
    }

    /// Grouping only needs closure. Compute the hull once when classifying the finished group.
    var evidence: (box: Double, circle: Double) {
        // Test closure on the drawn outline, before the artificial closing edge.
        // An overshoot that actually passes the start can also close a loop.
        if outline.count == 1, let path = outline.first {
            let side = min(path.bounds.width, path.bounds.height)
            let start = path.simple[0]
            let end = path.simple[path.simple.count - 1]
            guard path.chord.length <= 0.30 * side ||
                    path.simple.suffix(3).contains(where: { ($0 - start).length <= 0.16 * side }) ||
                    path.simple.prefix(3).contains(where: { ($0 - end).length <= 0.16 * side }) else { return (0, 0) }
        }
        guard area >= 0.56 else { return (0, 0) }
        // Hull fill is nearly 1 for a box and π/4 for a circle, even when tilted.
        let fill = Self.hullFill(outline.flatMap(\.points))
        let box = min(1, max(0, 0.5 + (fill - 0.85) * 10))
        // A rectangle must reach all four corners. A round loop needs curvature
        // around the perimeter, not a triangle or a D with one long straight side.
        let corners = [CGPoint.zero, CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)]
        let reachesCorners = corners.allSatisfy { corner in unitRing.contains { ($0 - corner).length < 0.22 } }
        let rounded = unitRing.count >= 7 && zip(unitRing, unitRing.dropFirst()).allSatisfy { ($0 - $1).length < 0.75 }
        return (reachesCorners && area >= 0.70 ? min(1, 0.3 + 0.75 * box) : 0,
                rounded ? min(1, 1 - 0.78 * box) * min(1, area / 0.69) : 0)
    }

    /// Monotone-chain hull, then test rectangles parallel to each hull edge.
    private static func hullFill(_ points: [CGPoint]) -> Double {
        let sorted = points.sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
        func chain(_ points: [CGPoint]) -> [CGPoint] {
            var result = [CGPoint]()
            for p in points {
                while result.count >= 2 {
                    let a = result[result.count - 2], b = result[result.count - 1]
                    guard (b - a).cross(p - a) <= 0 else { break }
                    result.removeLast()
                }
                result.append(p)
            }
            return result
        }
        let hull = chain(sorted) + chain(sorted.reversed()).dropFirst()
        var rectangle = Double.infinity
        var twiceArea = 0.0
        for (a, b) in zip(hull, hull.dropFirst()) {
            twiceArea += a.cross(b)
            let axis = (b - a).unit
            var x0 = Double.infinity, x1 = -Double.infinity
            var y0 = Double.infinity, y1 = -Double.infinity
            for point in hull {
                let x = axis.dot(point), y = axis.cross(point)
                x0 = min(x0, x)
                x1 = max(x1, x)
                y0 = min(y0, y)
                y1 = max(y1, y)
            }
            rectangle = min(rectangle, (x1 - x0) * (y1 - y0))
        }
        return rectangle > 0 ? abs(twiceArea) / (2 * rectangle) : 0
    }

    /// Join up to four sides in endpoint order. A small pen-up seam is allowed at each corner.
    private static func join(_ outer: [MarkPath], tolerance: Double) -> [CGPoint]? {
        guard (1...4).contains(outer.count) else { return nil }
        var remaining = outer
        var ring = remaining.removeFirst().simple
        while !remaining.isEmpty {
            let end = ring[ring.count - 1]
            var gap = Double.infinity
            var next = 0
            var reverse = false
            for (i, path) in remaining.enumerated() {
                let a = (path.simple[0] - end).length
                let b = (path.simple[path.simple.count - 1] - end).length
                if min(a, b) < gap {
                    gap = min(a, b)
                    next = i
                    reverse = b < a
                }
            }
            guard gap <= tolerance else { return nil }
            let side = remaining.remove(at: next).simple
            ring += reverse ? Array(side.reversed()) : side
        }
        guard (ring[0] - ring[ring.count - 1]).length <= tolerance else { return nil }
        ring.append(ring[0])
        return ring
    }

    static func contains(_ point: CGPoint, _ ring: [CGPoint]) -> Bool {
        var inside = false
        for (a, b) in zip(ring, ring.dropFirst()) where (a.y > point.y) != (b.y > point.y) {
            if point.x < a.x + (point.y - a.y) * (b.x - a.x) / (b.y - a.y) {
                inside.toggle()
            }
        }
        return inside
    }
}
