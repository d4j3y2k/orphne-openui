import CoreGraphics
import Foundation

/// Head evidence determines direction, independently of the order and direction of the strokes.
struct MarkArrow {
    let tail: CGPoint
    let tip: CGPoint

    /// A retraced V or triangle can contain nearly as much ink as the shaft. Take the
    /// first turn and test the entire head in coordinates aligned to the shaft. A
    /// second arrival at the apex must never extend the source-to-tip measurement.
    private static func wholeHead(_ points: [CGPoint]) -> Self? {
        guard points.count >= 4 else { return nil }
        let tail = points[0]
        var traveled = 0.0
        for i in 1..<(points.count - 2) {
            let tip = points[i]
            let incoming = tip - points[i - 1]
            traveled += incoming.length
            guard traveled >= 45 else { continue }
            // A rounded apex can take several short segments to reverse direction.
            let ahead = points.point(18, from: i, step: 1)
            let behind = points.point(18, from: i, step: -1)
            guard (tip - behind).unit.dot((ahead - tip).unit) < -0.2 else { continue }
            guard (tip - tail).length >= 0.9 * traveled,
                  points[..<i].allSatisfy({ $0.distance(to: tail, tip) <= 0.1 * traveled }) else { return nil }
            let axis = (tip - tail).unit
            var left = 0.0, right = 0.0, front = 0.0, back = 0.0, reach = 0.0
            var ink = 0.0
            for k in (i + 1)..<points.count {
                let offset = points[k] - tip
                left = min(left, axis.cross(offset))
                right = max(right, axis.cross(offset))
                front = max(front, axis.dot(offset))
                back = min(back, axis.dot(offset))
                reach = max(reach, offset.length)
                ink += (points[k] - points[k - 1]).length
            }
            guard ink >= 1.5 * reach, reach >= 0.13 * traveled,
                  front <= max(15, 0.4 * reach), back <= -0.5 * reach,
                  right - left >= 10, left < -0.06 * reach, right > 0.06 * reach else { return nil }
            // A hook may cross the shaft on the way back. Require two distinct
            // barbs and a return to the apex before or after the second one.
            guard reach <= max(0.4 * traveled, min(45, 0.7 * traveled)),
                  hasFullHead(points[(i + 1)...], tip: tip, axis: axis, reach: reach) else { return nil }
            return Self(tail: tail, tip: tip)
        }
        return nil
    }

    private static func hasFullHead(_ head: ArraySlice<CGPoint>, tip: CGPoint,
                                    axis: CGPoint, reach: Double) -> Bool {
        var firstSide = 0.0
        var returned = false
        var opposite = false
        for point in head {
            let offset = point - tip
            if firstSide != 0, offset.length <= 0.32 * reach { returned = true }
            let side = axis.cross(offset)
            guard offset.length >= 0.45 * reach, axis.dot(offset) < -0.15 * reach,
                  abs(side) >= 0.06 * reach else { continue }
            if firstSide == 0 { firstSide = side }
            if side * firstSide < 0 { opposite = true }
        }
        return returned && opposite
    }

    static func detect(_ paths: [MarkPath]) -> Self? {
        guard (1...3).contains(paths.count) else { return nil }
        if paths.count == 1 {
            let points = paths[0].simple
            if let arrow = wholeHead(points) ?? wholeHead(Array(points.reversed())) { return arrow }
        } else if paths.count == 2 {
            // A lift at the tip can leave a small seam. Keep the original stroke IDs.
            for (shaft, head) in [(paths[0], paths[1]), (paths[1], paths[0])] where shaft.straightness >= 0.85 {
                let a = shaft.simple, b = head.simple
                if (a[a.count - 1] - b[0]).length <= 25,
                   let arrow = wholeHead(a + b.dropFirst()) { return arrow }
            }
        }
        for shaft in paths.sorted(by: { $0.length > $1.length }) where shaft.length >= 45 {
            let rest = paths.filter { $0.index != shaft.index }
            for points in [shaft.simple, Array(shaft.simple.reversed())] {
                let tail = points[0]
                var traveled = 0.0
                for k in 1..<points.count {
                    let tip = points[k]
                    traveled += (tip - points[k - 1]).length
                    let length = (tip - tail).length
                    guard points.count - k <= 6, length >= 45, length >= 0.90 * traveled,
                          points[..<k].allSatisfy({ $0.distance(to: tail, tip) <= 0.1 * length }) else { continue }
                    // Use the last portion of a curved shaft to orient the head.
                    let back = points[..<k].last { (tip - $0).length >= min(40, length * 0.3) } ?? tail
                    let direction = (tip - back).unit
                    let near = min(24, max(8, length * 0.14))

                    func barb(_ delta: CGPoint) -> Bool {
                        let projection = delta.unit.dot(direction)
                        return delta.length >= 5 && delta.length <= 0.55 * length &&
                            (-0.974 ... -0.22).contains(projection)
                    }
                    func pair(_ left: CGPoint, _ right: CGPoint) -> Bool {
                        barb(left) && barb(right) && direction.cross(left) * direction.cross(right) < 0 &&
                            left.unit.dot(right.unit) > -0.75
                    }

                    if k < points.count - 1 {
                        // Continuous shaft and barb, possibly doubling back to draw the other barb.
                        let head = points[(k + 1)...]
                        guard rest.count <= 1, (points[k + 1] - tip).length >= 9,
                              barb(points[k + 1] - tip),
                              head.allSatisfy({ ($0 - tip).length < near || barb($0 - tip) }) else { continue }
                        if let extra = rest.first {
                            guard let arm = extra.barb(near: tip, within: near),
                                  pair(arm, points[k + 1] - tip) else { continue }
                        } else {
                            // One barb is decisive only on a straight shaft with a sharp, proportional
                            // backsweep. A curved hook or a cluster of points on one side is writing.
                            let arm = points[k + 1] - tip
                            guard head.count == 1, length >= 0.98 * traveled,
                                  abs(direction.cross(arm)) >= 0.09 * length,
                                  direction.dot(arm) <= -0.1 * length,
                                  arm.length <= 0.32 * length else { continue }
                        }
                        return Self(tail: tail, tip: tip)
                    }

                    if rest.count == 1 {
                        // A separate V. The drawn apex can miss the shaft endpoint slightly.
                        let head = rest[0].simple
                        guard head.count >= 3, rest[0].length <= length * 1.2 else { continue }
                        for apex in head.dropFirst().dropLast() where (apex - tip).length <= near {
                            let a = head[0] - apex
                            let b = head[head.count - 1] - apex
                            if pair(a, b), a.length + b.length >= 0.85 * rest[0].length {
                                return Self(tail: tail, tip: apex)
                            }
                        }
                    } else if rest.count == 2,
                              let a = rest[0].barb(near: tip, within: near),
                              let b = rest[1].barb(near: tip, within: near), pair(a, b) {
                        return Self(tail: tail, tip: tip)
                    }
                }
            }
        }
        return nil
    }
}

extension MarkPath {
    fileprivate func barb(near tip: CGPoint, within tolerance: Double) -> CGPoint? {
        guard straightness > 0.84 else { return nil }
        let first = points[0]
        let last = points[points.count - 1]
        let (a, b) = (first - tip).length < (last - tip).length ? (first, last) : (last, first)
        return (a - tip).length <= tolerance ? b - a : nil
    }

    /// Two opposing diagonals. Test segment pairs to locate the actual crossing of bowed strokes.
    func crossing(with other: MarkPath, minimumLength: Double = 20) -> CGPoint? {
        guard straightMiddle, other.straightMiddle,
              min(length, other.length) >= max(minimumLength, 0.4 * max(length, other.length)),
              abs(chord.unit.dot(other.chord.unit)) < 0.9,
              chord.x * chord.y * other.chord.x * other.chord.y < 0 else { return nil }
        for direction in [chord.unit, other.chord.unit] {
            guard min(abs(direction.x), abs(direction.y)) > 0.2 else { return nil }
        }
        for (p, q) in zip(simple, simple.dropFirst()) {
            for (a, b) in zip(other.simple, other.simple.dropFirst()) {
                let denominator = (q - p).cross(b - a)
                guard abs(denominator) > 1e-9 else { continue }
                let t = (a - p).cross(b - a) / denominator
                let u = (a - p).cross(q - p) / denominator
                guard (0...1).contains(t), (0...1).contains(u) else { continue }
                let point = p.toward(q, by: t)
                if [self, other].allSatisfy({ path in
                    let progress = (point - path.points[0]).dot(path.chord) / path.chord.dot(path.chord)
                    return (0.18...0.82).contains(progress)
                }) { return point }
            }
        }
        return nil
    }

    /// Ignore short hooks where the Pencil lands and lifts, while retaining the actual intersection.
    private var straightMiddle: Bool {
        // Small crosses in handwriting are particularly easy to mistake for hooked Xs.
        if length < 50 { return straightness > 0.91 }
        guard straightness >= 0.75 else { return false }
        let start = simple.point(length * 0.12, from: 0, step: 1)
        let end = simple.point(length * 0.12, from: simple.count - 1, step: -1)
        return (end - start).length >= 0.91 * length * 0.76
    }
}
