import CoreGraphics
import Foundation

/// Canvas points, y down. Time is in seconds on the same monotonic clock for every stroke.
public struct MarkPoint: Codable, Equatable, Sendable {
    /// Canvas points from the left.
    public let x: Double
    /// Canvas points from the top.
    public let y: Double
    /// When the sample was taken, in seconds.
    public let time: TimeInterval
    /// The Pencil's force, when the device reports one.
    public let force: Double?

    /// A sample at (`x`, `y`) taken at `time`.
    public init(x: Double, y: Double, time: TimeInterval, force: Double? = nil) {
        self.x = x
        self.y = y
        self.time = time
        self.force = force
    }
}

/// One stroke, pen-down to pen-up.
public struct MarkStroke: Codable, Equatable, Sendable {
    /// The samples in the order they were drawn.
    public let points: [MarkPoint]

    /// A stroke made of `points`.
    public init(points: [MarkPoint]) {
        self.points = points
    }
}

/// A snapshot of the viewport at pen-up. Beat positions are continuous, including when scrolled.
public struct MarkCanvas: Sendable {
    /// A lane's band across the canvas.
    public struct Lane: Sendable {
        /// The lane's name, as programs name it (`hat`).
        public let name: String
        /// The band's top and bottom, in canvas points.
        public let y: Range<Double>

        /// A lane called `name` over the band `y`.
        public init(name: String, y: Range<Double>) {
            self.name = name
            self.y = y
        }

        var height: Double { y.upperBound - y.lowerBound }

        func value(at position: Double) -> Double {
            min(1, max(0, (y.upperBound - position) / height))
        }

        /// Clip each raw segment to this band. The Pencil may skip a whole lane between samples.
        /// A turn touching the border at a single point doesn't enter the adjacent lane.
        fileprivate func extent(of points: [CGPoint]) -> ClosedRange<Double>? {
            guard !y.isEmpty else { return nil }
            var left = Double.infinity
            var right = -Double.infinity
            for (a, b) in zip(points, points.dropFirst()) {
                let (top, bottom) = a.y <= b.y ? (a, b) : (b, a)
                guard bottom.y >= y.lowerBound, top.y < y.upperBound else { continue }
                var x0 = top.x
                var x1 = bottom.x
                if top.y != bottom.y {
                    guard bottom.y > y.lowerBound else { continue }
                    let dxPerY = (bottom.x - top.x) / (bottom.y - top.y)
                    if top.y < y.lowerBound { x0 = top.x + (y.lowerBound - top.y) * dxPerY }
                    if bottom.y > y.upperBound { x1 = top.x + (y.upperBound - top.y) * dxPerY }
                }
                left = min(left, x0, x1)
                right = max(right, x0, x1)
            }
            return left <= right ? left...right : nil
        }
    }

    /// A block of notes in one lane, so a reading can name the blocks it covers.
    public struct Block: Sendable {
        /// The host's ID for the block.
        public let id: String
        /// The lane the block is in.
        public let lane: String
        /// The beats the block covers.
        public let beats: Range<Double>

        /// A block `id` in `lane`, over `beats`.
        public init(id: String, lane: String, beats: Range<Double>) {
            self.id = id
            self.lane = lane
            self.beats = beats
        }
    }

    /// The lanes on screen.
    public let lanes: [Lane]
    /// Beats in a bar.
    public let beatsPerBar: Int
    /// The x of beat 0, in canvas points. Scrolling moves it.
    public let beatZeroX: Double
    /// Canvas points per beat at the current zoom.
    public let pointsPerBeat: Double
    /// The blocks on screen. Empty when the host names none.
    public let blocks: [Block]

    /// A snapshot of the canvas. `beatsPerBar` and `pointsPerBeat` must be positive.
    public init(lanes: [Lane], beatsPerBar: Int, beatZeroX: Double = 0,
                pointsPerBeat: Double, blocks: [Block] = []) {
        precondition(beatsPerBar > 0 && pointsPerBeat.isFinite && pointsPerBeat > 0 && beatZeroX.isFinite)
        self.lanes = lanes
        self.beatsPerBar = beatsPerBar
        self.beatZeroX = beatZeroX
        self.pointsPerBeat = pointsPerBeat
        self.blocks = blocks
    }

    /// The beat at canvas position `x`.
    public func beat(atX x: Double) -> Double { (x - beatZeroX) / pointsPerBeat }
    /// The canvas position of `beat`.
    public func x(atBeat beat: Double) -> Double { beatZeroX + beat * pointsPerBeat }

    func lane(at y: Double) -> Lane? { lanes.first { $0.y.contains(y) } }

    func target(_ point: CGPoint) -> MarkTarget {
        let beat = beat(atX: point.x)
        let lane = lane(at: point.y)?.name
        let hits = blocks.filter { $0.lane == lane && $0.beats.contains(beat) }
        return MarkTarget(x: point.x, y: point.y, beat: beat, lane: lane, blockIDs: hits.map(\.id))
    }

    /// Preserve the midpoint lane for existing value/height calculations. If the midpoint
    /// falls in a gutter, use the longest covered beat span, breaking ties by earliest beat.
    func tracedRegion(_ path: MarkPath) -> (region: MarkRegion, primary: Lane)? {
        let bounds = path.bounds
        let spans = lanes.compactMap { lane -> MarkLaneSpan? in
            guard bounds.maxY >= lane.y.lowerBound, bounds.minY < lane.y.upperBound,
                  let extent = lane.extent(of: path.points) else { return nil }
            return MarkLaneSpan(lane: lane.name, from: beat(atX: extent.lowerBound), to: beat(atX: extent.upperBound))
        }.sorted { $0.from < $1.from }
        let primary: Lane
        if let middle = lane(at: bounds.midY) {
            primary = middle
        } else {
            // Keep rejecting off-canvas gestures that merely graze a lane.
            guard spans.count > 1, let longest = spans.max(by: { $0.to - $0.from < $1.to - $1.from }),
                  let fallback = lanes.first(where: { $0.name == longest.lane }) else { return nil }
            primary = fallback
        }
        let names = [primary.name] + spans.map(\.lane).filter { $0 != primary.name }
        let hits = blocks.filter { block in
            spans.contains { span in
                block.lane == span.lane && (span.from == span.to
                    ? block.beats.contains(span.from) : block.beats.overlaps(span.from..<span.to))
            }
        }
        let region = MarkRegion(from: beat(atX: bounds.minX), to: beat(atX: bounds.maxX),
                                lanes: names, blockIDs: hits.map(\.id), laneSpans: spans)
        return (region, primary)
    }

    func region(_ bounds: CGRect, lanes names: [String]? = nil) -> MarkRegion {
        let from = beat(atX: bounds.minX)
        let to = beat(atX: bounds.maxX)
        let names = names ?? lanes.filter {
            $0.y.overlaps(bounds.minY..<bounds.maxY) || $0.y.contains(bounds.midY)
        }.map(\.name)
        let hits = blocks.filter {
            names.contains($0.lane) && (from == to ? $0.beats.contains(from) : $0.beats.overlaps(from..<to))
        }
        return MarkRegion(from: from, to: to, lanes: names, blockIDs: hits.map(\.id))
    }
}
