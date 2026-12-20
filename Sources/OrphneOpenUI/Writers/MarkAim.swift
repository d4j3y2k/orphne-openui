import Foundation

// Which instrument a mark acts on, when the instruments share one canvas.
//
// On a canvas of stacked rows a mark's height says which lane it means. On a shared canvas every instrument
// spans the full height (height is velocity), so the height says nothing about the instrument. The rule here
// decides instead, from the instrument in the performer's hand and from the hits the mark lies over.

/// The lanes one mark acts on, and the other lanes it could have meant.
public struct MarkAim: Sendable, Equatable, Codable {
    /// One drawn hit, as the aim needs it.
    public struct Hit: Sendable, Equatable {
        /// The lane the hit is in.
        public var lane: String
        /// Where it was drawn, in beats.
        public var beat: Double
        /// 0 at the bottom of the canvas, 1 at the top.
        public var height: Double

        /// A hit in `lane` on `beat`, drawn at `height`.
        public init(lane: String, beat: Double, height: Double) {
            self.lane = lane
            self.beat = beat
            self.height = height
        }
    }

    /// Why the mark acts on its lanes.
    public enum Reason: String, Sendable, Equatable, Codable {
        /// The instrument selected on the ink pen, and the mark covers hits of it.
        case selected
        /// The mark lies over these instruments' hits (and over none of the selected instrument's).
        case covered
        /// No hit lies inside the mark, but these instruments have hits in its beats.
        case under
        /// The mark covers no hit at all: it goes to the selected instrument.
        case selectedNoHits
        /// The performer picked the instrument from "read as…".
        case chosen
    }

    /// The lanes the mark acts on, first lane first. One, except for a line across several instruments' hits.
    public var lanes: [String]
    /// The other lanes showing, likeliest first: what "read as…" offers.
    public var others: [String]
    /// Why the mark acts on `lanes`.
    public var reason: Reason

    /// An aim at `lanes`, with the `others` the mark could have meant.
    public init(lanes: [String], others: [String] = [], reason: Reason) {
        self.lanes = lanes
        self.others = others
        self.reason = reason
    }

    /// The same mark, acting on one lane the performer picked instead.
    public func only(_ lane: String) -> MarkAim {
        MarkAim(lanes: [lane], others: (lanes + others).filter { $0 != lane }, reason: .chosen)
    }

    /// Decides which lanes a mark acts on.
    ///
    /// - A mark acts on the selected instrument when it covers hits of it.
    /// - If it covers none of them, it acts on the instrument whose hits it covers; the others it covers are
    ///   offered first in `others`.
    /// - A line acts on every instrument with hits inside it, the selected one first.
    /// - A mark over no hit at all acts on the selected instrument.
    /// - Only the lanes in `showing` count: a hidden instrument is never acted on, selected or not.
    ///
    /// "Covers" depends on the shape. An arrow source, circle, box or X picks hits out, so a hit is covered when it is inside the
    /// mark's beats and heights. A zigzag or wave marks a stretch of time, so the selected instrument is covered
    /// when it has a hit in the mark's beats, at any height.
    ///
    /// - Parameters:
    ///   - heights: the lowest and highest point of the mark's ink, 0-1 from the bottom of the canvas. Nil when
    ///     not known: every hit in the mark's beats then counts as inside it.
    ///   - selected: the instrument selected on the ink pen, or nil.
    ///   - showing: the lanes the canvas shows now, in canvas order.
    ///   - hits: the drawn hits on the canvas.
    ///   - reach: how far outside the mark's heights a hit still counts as inside it, 0-1.
    ///   - slack: the same in beats, at each end of the mark.
    /// - Returns: nil when no instrument is selected (or it is hidden) and no hit lies in the mark's beats.
    public static func aim(kind: MarkKind, span: BeatSpan, heights: ClosedRange<Double>? = nil, selected: String?,
                           showing: [String], hits: [Hit], reach: Double = 0.1, slack: Double = 0.125) -> MarkAim? {
        var order: [String] = []
        for lane in showing where !order.contains(lane) { order.append(lane) }
        guard !order.isEmpty else { return nil }
        let selected = selected.flatMap { order.contains($0) ? $0 : nil }

        var below: [String: Int] = [:]
        var inside: [String: Int] = [:]
        for hit in hits where order.contains(hit.lane) && hit.beat >= span.from - slack && hit.beat <= span.to + slack {
            below[hit.lane, default: 0] += 1
            if let heights, hit.height < heights.lowerBound - reach || hit.height > heights.upperBound + reach { continue }
            inside[hit.lane, default: 0] += 1
        }
        // Most hits inside the mark first, then most hits in its beats, then canvas order.
        func ranked(_ counts: [String: Int]) -> [String] {
            order.enumerated().filter { counts[$0.element, default: 0] > 0 }.sorted { a, b in
                let (x, y) = (counts[a.element, default: 0], counts[b.element, default: 0])
                if x != y { return x > y }
                let (u, v) = (below[a.element, default: 0], below[b.element, default: 0])
                return u != v ? u > v : a.offset < b.offset
            }.map(\.element)
        }
        let covered = ranked(inside)
        let under = ranked(below)

        let lanes: [String]
        let reason: Reason
        let picksHitsOut = kind == .circle || kind == .box || kind == .x || kind == .arrow
        if kind == .line, !covered.isEmpty {
            if let selected, covered.contains(selected) {
                lanes = [selected] + covered.filter { $0 != selected }
                reason = .selected
            } else {
                lanes = covered
                reason = .covered
            }
        } else if let selected, (picksHitsOut ? inside : below)[selected, default: 0] > 0 {
            lanes = [selected]
            reason = .selected
        } else if let best = covered.first {
            lanes = [best]
            reason = .covered
        } else if let selected, below[selected, default: 0] > 0 {
            lanes = [selected]
            reason = .selected
        } else if let best = under.first {
            lanes = [best]
            reason = .under
        } else if let selected {
            lanes = [selected]
            reason = .selectedNoHits
        } else {
            return nil
        }
        var others: [String] = []
        for lane in covered + under + order where !lanes.contains(lane) && !others.contains(lane) { others.append(lane) }
        return MarkAim(lanes: lanes, others: others, reason: reason)
    }

    /// The lowest and highest point of a mark's ink, 0-1 from the bottom of a canvas that spans `y` (canvas
    /// points, y down). Nil for a mark with no points or a canvas with no height.
    public static func heights(of strokes: [MarkStroke], y: Range<Double>) -> ClosedRange<Double>? {
        let ys = strokes.flatMap(\.points).map(\.y)
        guard let top = ys.min(), let bottom = ys.max(), y.upperBound > y.lowerBound else { return nil }
        let height = y.upperBound - y.lowerBound
        func value(_ at: Double) -> Double { min(1, max(0, (y.upperBound - at) / height)) }
        return value(bottom)...value(top)
    }
}

extension MarkCanvas {
    /// A canvas the instruments share: every lane spans the same height, `y`, and overlaps the others. A reading
    /// measured on it lists every lane and measures heights over the whole canvas, so it does not say which
    /// instrument the mark means: `MarkAim` does, and `MarkRequest.aimed` carries the answer.
    public static func shared(lanes: [String], y: Range<Double>, beatsPerBar: Int, beatZeroX: Double = 0,
                              pointsPerBeat: Double, blocks: [Block] = []) -> MarkCanvas {
        MarkCanvas(lanes: lanes.map { Lane(name: $0, y: y) }, beatsPerBar: beatsPerBar, beatZeroX: beatZeroX,
                   pointsPerBeat: pointsPerBeat, blocks: blocks)
    }
}

extension MarkRequest {
    /// The request with the mark held to the lanes its aim acts on: the template writes on them, the cloud writer
    /// is told of them, and (once the mark is on the canvas with these lanes) the gate keeps every reading to them.
    public func aimed(_ aim: MarkAim) -> MarkRequest {
        var out = self
        out.mark.lanes = aim.lanes
        out.destination = nil
        out.rollRate = nil  // Keep the live fader when changing instruments.
        // The mark covers each of its lanes over its whole span.
        out.mark.laneSpans = []
        out.aim = aim
        return out
    }
}
