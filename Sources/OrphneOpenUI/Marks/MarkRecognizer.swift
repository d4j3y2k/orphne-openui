import CoreGraphics
import Foundation

/// Reads Pencil strokes as marks: it groups strokes into gestures and classifies each one by its geometry.
/// No model and no network: the same strokes always give the same readings.
public enum MarkRecognizer {
    /// The lowest score a kind needs. Below it, a reading is `unknown`.
    public static let confidenceFloor = 0.67
    /// Strokes this close in time, in seconds, can be one gesture: an arrow's head, an X's second stroke.
    public static let maximumGap: TimeInterval = 0.4
    /// How long a box stays the source of the next gesture, in seconds.
    public static let selectionDuration: TimeInterval = 2

    /// Group a chronological batch of completed strokes. Empty and non-finite strokes are ignored.
    public static func group(_ strokes: [MarkStroke]) -> [[Int]] {
        groups(strokes).map(\.strokeIndices)
    }

    /// Call at pen-up for a provisional reading, then after maximumGap to close the gesture.
    /// Pass recent history to retain a box selection across a short pause.
    public static func recognize(_ strokes: [MarkStroke], in canvas: MarkCanvas) -> [MarkReading] {
        var selection: (indices: [Int], end: TimeInterval)?
        var readings = [MarkReading]()
        for paths in groups(strokes) {
            if let box = selection, paths[0].start - box.end > selectionDuration { selection = nil }
            let reading = classify(paths, in: canvas, selection: selection?.indices)
            readings.append(reading)
            if reading.kind == .box {
                selection = (paths.strokeIndices, paths[paths.count - 1].end)
            } else if reading.kind != .unknown {
                selection = nil
            }
        }
        return readings
    }

    private static func groups(_ strokes: [MarkStroke]) -> [[MarkPath]] {
        var groups = [[MarkPath]]()
        for (index, stroke) in strokes.enumerated() {
            guard let path = MarkPath(stroke, index: index) else { continue }
            let halo = path.bounds.insetBy(dx: -25, dy: -25)
            // Work backwards so a box drawn last can claim previously separate dashes.
            var group = [path]
            while let previous = groups.last, let last = previous.last,
                  group[0].start - last.end <= selectionDuration,
                  previous.contains(where: { halo.intersects($0.bounds) }) {
                // Keep a following gesture distinct from a finished selection.
                let gap = group[0].start - last.end
                if let enclosure = Enclosure(previous) {
                    // The selection remains open for pattern dashes after ordinary grouping closes.
                    guard let combined = Enclosure(previous + group),
                          combined.dashes.count > enclosure.dashes.count else { break }
                } else if gap > maximumGap + 1e-9 { break }
                group = previous + group
                groups.removeLast()
            }
            groups.append(group)
        }
        return groups.flatMap(separateWriting)
    }

    /// A note may touch the tail. Only detach an arrow whose tip clears the remaining writing.
    private static func separateWriting(_ paths: [MarkPath]) -> [[MarkPath]] {
        guard paths.count > 1, MarkArrow.detect(paths) == nil, Enclosure(paths) == nil else { return [paths] }
        if paths.count == 2, paths[0].crossing(with: paths[1]) != nil { return [paths] }
        for count in stride(from: min(3, paths.count - 1), through: 1, by: -1) {
            for first in [false, true] {
                let arrow = first ? Array(paths.prefix(count)) : Array(paths.suffix(count))
                guard let finding = MarkArrow.detect(arrow) else { continue }
                let rest = first ? Array(paths.dropFirst(count)) : Array(paths.dropLast(count))
                let writing = rest.bounds.insetBy(dx: -40, dy: -40)
                if !writing.contains(finding.tip) {
                    return first ? [arrow, rest] : [rest, arrow]
                }
            }
        }
        // The wider grouping radius accommodates detached heads and sides. Once those
        // have been checked, respect a smaller horizontal gap between a word and a mark.
        var runs = [[paths[0]]]
        var span = paths[0].bounds
        for path in paths.dropFirst() {
            if path.bounds.minX > span.maxX + 8 || path.bounds.maxX < span.minX - 8 {
                runs.append([path])
                span = path.bounds
            } else {
                runs[runs.count - 1].append(path)
                span = span.union(path.bounds)
            }
        }
        return runs
    }

    private static func classify(_ paths: [MarkPath], in canvas: MarkCanvas, selection: [Int]?) -> MarkReading {
        let bounds = paths.bounds
        let region = canvas.region(bounds)
        let unknown = MarkReading(strokeIndices: paths.strokeIndices, region: region, geometry: .unknown, confidence: 0)
        guard let band = canvas.lane(at: bounds.midY) ?? canvas.lanes.first(where: { region.lanes.contains($0.name) }),
              !region.lanes.isEmpty else { return unknown }
        // A canvas can be one tall band (a whole block drawn as one lane). A letter-sized loop, cross or squiggle
        // there is usually writing. Cap the minimums so zooming in still allows local edits.
        let minimumHeight = max(22, min(68, band.height * 0.13, canvas.pointsPerBeat * 0.45))

        // A template can break a close geometric tie, but cannot introduce a shape without evidence.
        func decide(_ choices: [(MarkGeometry, Double)], in target: MarkRegion, outline: [MarkPath]? = nil) -> MarkReading {
            let scores = PointCloud.scores((outline ?? paths).map(\.points), for: choices.map { $0.0.kind })
            let ranked = choices.map { geometry, evidence in
                (geometry, 0.8 * evidence + 0.2 * (scores[geometry.kind] ?? 0))
            }.sorted { $0.1 > $1.1 }
            guard let best = ranked.first else { return unknown }
            // The closest template always wins a tie, even for a stroke halfway
            // between a wave and a roll. Limit confidence until the lead is clear.
            let margin = best.1 - (ranked.dropFirst().first?.1 ?? 0)
            let confidence = min(best.1, margin / 0.14)
            let accepted = confidence >= confidenceFloor
            let alternatives = ranked.dropFirst(accepted ? 1 : 0).compactMap { shape, score in
                score > 0.35 ? MarkAlternative(kind: shape.kind, confidence: score) : nil
            }
            return MarkReading(strokeIndices: paths.strokeIndices,
                               selection: accepted && best.0.kind != .box ? selection : nil,
                               region: target, geometry: accepted ? best.0 : .unknown,
                               confidence: confidence, alternatives: alternatives)
        }

        if let enclosure = Enclosure(paths) {
            guard bounds.width >= min(72, max(30, canvas.pointsPerBeat * 0.25)),
                  bounds.height >= minimumHeight, enclosure.outline.allSatisfy(\.deliberate) else { return unknown }
            let dashes = enclosure.dashes.map { canvas.target($0.center) }.sorted { $0.beat < $1.beat }
            let evidence = enclosure.evidence
            return decide([(.box(dashes: dashes), evidence.box),
                           (.circle(dashes: dashes), evidence.circle)], in: region, outline: enclosure.outline)
        }
        guard paths.allSatisfy(\.deliberate) else { return unknown }
        if paths.count == 2, let point = paths[0].crossing(with: paths[1]) {
            let crossing = canvas.target(point)
            guard let lane = crossing.lane, bounds.height >= min(minimumHeight, max(22, canvas.pointsPerBeat * 0.24)),
                  bounds.width >= 26,
                  paths.allSatisfy({ $0.straightness >= 0.86 }),
                  min(paths[0].length, paths[1].length) >= 0.6 * max(paths[0].length, paths[1].length) else { return unknown }
            return decide([(.x(crossing: crossing), 0.98)], in: canvas.region(bounds, lanes: [lane]))
        }
        if let arrow = MarkArrow.detect(paths) {
            let tail = canvas.target(arrow.tail)
            let tip = canvas.target(arrow.tip)
            guard let lane = tip.lane, (arrow.tip - arrow.tail).length >= min(96, canvas.pointsPerBeat * 0.4) else { return unknown }
            let lanes = tail.lane.flatMap { $0 == lane ? nil : [$0, lane] } ?? [lane]
            return decide([(.arrow(tail: tail, tip: tip), 0.95)], in: canvas.region(bounds, lanes: lanes))
        }
        guard paths.count == 1, let (extent, lane) = canvas.tracedRegion(paths[0]) else { return unknown }
        let path = paths[0]
        if let oscillation = Oscillation(path) {
            // A roll or a swing needs the minimum height but only a quarter beat (at most 70 pt), so a narrow one
            // still reads. The height stays: some handwritten letters pass Oscillation's rules as a zigzag just under it.
            guard bounds.height >= minimumHeight, bounds.width >= min(70, canvas.pointsPerBeat / 4) else { return unknown }
            let height = bounds.height / lane.height
            let wavelength = oscillation.wavelength / canvas.pointsPerBeat
            return decide([(.zigzag(turns: oscillation.turns, height: height), oscillation.zigzagEvidence),
                           (.wave(amplitude: height / 2, wavelengthBeats: wavelength), oscillation.waveEvidence)],
                          in: extent)
        }
        if let (line, evidence) = ramp(path, lane: lane, canvas: canvas) {
            return decide([(line, evidence)], in: extent)
        }
        return unknown
    }

    private static func ramp(_ path: MarkPath, lane: MarkCanvas.Lane, canvas: MarkCanvas) -> (MarkGeometry, Double)? {
        let a = path.points[0]
        let b = path.points[path.points.count - 1]
        let (left, right) = a.x < b.x ? (a, b) : (b, a)
        let span = right.x - left.x
        let rise = abs(right.y - left.y)
        guard span >= max(36, min(100, canvas.pointsPerBeat * 0.30), 0.25 * rise),
              path.chord.length >= min(128, canvas.pointsPerBeat * 0.5),
              rise >= max(12, span * 0.1, lane.height * 0.05),
              path.straightness > 0.94 else { return nil }
        // Reject hooks and bows even when their endpoints are far apart.
        let bend = path.points.reduce(0.0) { max($0, $1.distance(to: a, b)) } / path.chord.length
        let longRamp = span > canvas.pointsPerBeat * 1.25 && abs(right.y - left.y) > lane.height * 0.35
        let evidence = min(1, 1.3 - (longRamp ? 7 : 12) * bend)
        guard evidence > 0 else { return nil }
        let start = lane.value(at: left.y)
        let end = lane.value(at: right.y)
        guard start != end else { return nil }
        let slope = (end - start) * canvas.pointsPerBeat / span
        return (.line(slopePerBeat: slope, startValue: start, endValue: end), evidence)
    }
}
