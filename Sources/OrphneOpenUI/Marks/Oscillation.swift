import CoreGraphics
import Foundation

struct Oscillation {
    let turns: Int
    let wavelength: Double
    let zigzagEvidence: Double
    let waveEvidence: Double

    init?(_ path: MarkPath) {
        let points = path.points
        let bounds = path.bounds
        guard bounds.width >= 52, bounds.height >= 9, abs(path.chord.x) >= bounds.width * 0.85 else { return nil }
        // A cursive word may have many turns, but it tends to loop back on itself.
        let travel = zip(path.simple, path.simple.dropFirst()).reduce(0.0) { $0 + abs($1.1.x - $1.0.x) }
        guard travel < bounds.width * 1.22 else { return nil }
        let peaks = Self.extrema(points, prominence: max(4, bounds.height * 0.24))
        guard peaks.count >= 2, peaks.count > 2 || bounds.width >= 60 else { return nil }

        // Sample the fall from each peak as a fraction of the next half-period, independent
        // of aspect ratio. A triangle drops 20% at t=0.2, a sinusoid about 9.5%.
        var drops = [Double]()
        var spacings = [Double]()
        for (i, j) in zip(peaks, peaks.dropFirst()) {
            let a = points[i]
            let b = points[j]
            let width = abs(b.x - a.x)
            let height = abs(b.y - a.y)
            guard height >= 0.50 * bounds.height else { return nil }
            spacings.append(width)
            guard width > 4 else { continue }
            for t in [0.2, 0.8] {
                let x = a.x + (b.x - a.x) * t
                for k in (i + 1)...j {
                    let u = points[k - 1]
                    let v = points[k]
                    guard u.x != v.x, (u.x - x) * (v.x - x) <= 0 else { continue }
                    let y = u.toward(v, by: (x - u.x) / (v.x - u.x)).y
                    drops.append(abs(y - (t < 0.5 ? a : b).y) / height)
                    break
                }
            }
        }
        guard !drops.isEmpty else { return nil }
        let spacing = spacings.reduce(0, +) / Double(spacings.count)
        // One leg of a steep sawtooth can be nearly vertical. Check the full period
        // for consistency, keeping the stricter leg test at handwriting scale.
        guard spacing > 4, zip(spacings, spacings.dropFirst()).allSatisfy({
            (0.60...1.5).contains(($0 + $1) / (2 * spacing))
        }) else { return nil }
        let shortest = spacings.min() ?? 0
        guard bounds.width >= 100 || shortest >= max(4, 0.35 * spacing) else { return nil }
        drops.sort()
        let drop = (drops[(drops.count - 1) / 2] + drops[drops.count / 2]) / 2
        // On a freehand zigzag with narrow, uneven legs, even a slight rounding of
        // the apex consumes much of that first fifth. A regular sine needs no adjustment.
        let steep = bounds.height > 1.5 * spacing && shortest < 0.75 * spacing
        let sharpness = min(1, max(0, (drop - (steep ? 0.08 : 0.1)) / (steep ? 0.06 : 0.1)))
        // A scribble often makes a few turns followed by a long sweep. Require a
        // sustained rhythm across the stroke, including the approach and release.
        let first = points[peaks[0]]
        let last = points[peaks[peaks.count - 1]]
        let entrance = first - points[0]
        let exit = points[points.count - 1] - last
        guard max(abs(entrance.x), abs(exit.x)) <= (peaks.count >= 5 ? 2.75 : 2) * spacing,
              min(abs(entrance.y), abs(exit.y)) >= 0.28 * bounds.height else { return nil }
        if sharpness >= 0.5 {
            // An angular zigzag has distinct corners and advances between them.
            guard peaks.count >= 3, entrance.x * path.chord.x >= 0, exit.x * path.chord.x >= 0,
                  shortest >= 0.1 * spacing else { return nil }
        } else {
            // A short wave needs particularly even spacing. More cycles let us
            // measure the period even when one side rises faster than it falls.
            // A partial first or last lobe should be short in *both* axes. A long
            // shallow tail or a rapid collapse in amplitude is common in scrubs.
            guard [entrance, exit].allSatisfy({ abs($0.y) >= 0.4 * bounds.height || abs($0.x) <= 0.8 * spacing }),
                  zip(peaks, peaks.dropFirst(2)).allSatisfy({ abs(points[$0].y - points[$1].y) <= 0.35 * bounds.height }),
                  shortest >= spacing * (peaks.count < 5 ? 0.6 : 0.35),
                  zip(peaks, peaks.dropFirst()).allSatisfy({ (points[$1].x - points[$0].x) * path.chord.x > 0 }),
                  peaks.count >= 5 || (entrance.x * path.chord.x > 0 && exit.x * path.chord.x > 0) else { return nil }
        }
        turns = peaks.count
        wavelength = spacing * 2
        zigzagEvidence = 0.38 + sharpness * 0.62
        waveEvidence = 1 - sharpness * 0.62
    }

    /// Only commit a reversal after the next excursion clears the noise band.
    private static func extrema(_ points: [CGPoint], prominence: Double) -> [Int] {
        var peaks = [Int]()
        var low = 0
        var high = 0
        var direction = 0
        for i in points.indices {
            let y = points[i].y
            if y < points[low].y { low = i }
            if y > points[high].y { high = i }
            if direction >= 0, points[high].y - y >= prominence {
                if direction > 0 { peaks.append(high) }
                direction = -1
                low = i
            } else if direction <= 0, y - points[low].y >= prominence {
                if direction < 0 { peaks.append(low) }
                direction = 1
                high = i
            }
        }
        return peaks
    }
}
