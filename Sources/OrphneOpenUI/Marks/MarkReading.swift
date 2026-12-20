import Foundation

/// What a mark was read as.
public enum MarkKind: String, Sendable, Codable, CaseIterable {
    case box, arrow, zigzag, wave, line, circle, x, unknown
}

/// A point on the canvas, with its beat and what it lands on: an arrow's tail or tip, a box's dash, an X's
/// crossing.
public struct MarkTarget: Codable, Equatable, Sendable {
    /// Canvas points from the left.
    public let x: Double
    /// Canvas points from the top.
    public let y: Double
    /// The beat at `x`.
    public let beat: Double
    /// Nil for an endpoint outside all lane bands.
    public let lane: String?
    /// The blocks in `lane` that hold `beat`.
    public let blockIDs: [String]

    /// A point at (`x`, `y`), on `beat`, in `lane`.
    public init(x: Double, y: Double, beat: Double, lane: String?, blockIDs: [String] = []) {
        self.x = x
        self.y = y
        self.beat = beat
        self.lane = lane
        self.blockIDs = blockIDs
    }
}

/// The first and last beat covered inside one lane, including repeated visits by a wave or zigzag.
public struct MarkLaneSpan: Codable, Equatable, Sendable {
    /// The lane's name.
    public let lane: String
    /// The first beat covered in the lane.
    public let from: Double
    /// The last beat covered in the lane.
    public let to: Double

    /// The span from `from` to `to` in `lane`.
    public init(lane: String, from: Double, to: Double) {
        self.lane = lane
        self.from = from
        self.to = to
    }
}

/// The beats and lanes a mark covers.
public struct MarkRegion: Codable, Equatable, Sendable {
    /// The beat at the mark's left edge.
    public let from: Double
    /// The beat at the mark's right edge.
    public let to: Double
    /// The primary lane stays first even when it isn't the first one in beat order.
    public let lanes: [String]
    /// The blocks the mark covers.
    public let blockIDs: [String]
    /// One entry per crossed lane in beat order for lines, waves and zigzags.
    public let laneSpans: [MarkLaneSpan]

    /// A region from beat `from` to beat `to` over `lanes`, the primary lane first.
    public init(from: Double, to: Double, lanes: [String], blockIDs: [String] = [], laneSpans: [MarkLaneSpan] = []) {
        self.from = from
        self.to = to
        self.lanes = lanes
        self.blockIDs = blockIDs
        self.laneSpans = laneSpans
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(from: values.decode(Double.self, forKey: .from),
                      to: values.decode(Double.self, forKey: .to),
                      lanes: values.decode([String].self, forKey: .lanes),
                      blockIDs: values.decode([String].self, forKey: .blockIDs),
                      laneSpans: values.decodeIfPresent([MarkLaneSpan].self, forKey: .laneSpans) ?? [])
    }
}

/// All extents are in MarkReading.region. Height and amplitude are fractions of lane height.
/// Dashes are ordered by beat. Lines run from earlier to later beat regardless of pen direction.
public enum MarkGeometry: Codable, Equatable, Sendable {
    case box(dashes: [MarkTarget])
    case circle(dashes: [MarkTarget])
    case arrow(tail: MarkTarget, tip: MarkTarget)
    case zigzag(turns: Int, height: Double)
    case wave(amplitude: Double, wavelengthBeats: Double)
    case line(slopePerBeat: Double, startValue: Double, endValue: Double)
    case x(crossing: MarkTarget)
    case unknown

    var kind: MarkKind {
        switch self {
        case .box: .box
        case .circle: .circle
        case .arrow: .arrow
        case .zigzag: .zigzag
        case .wave: .wave
        case .line: .line
        case .x: .x
        case .unknown: .unknown
        }
    }
}

/// Another kind the mark came close to, and its score.
public struct MarkAlternative: Codable, Equatable, Sendable {
    /// The other kind.
    public let kind: MarkKind
    /// Its score, 0-1.
    public let confidence: Double

    /// An alternative `kind` scored `confidence`.
    public init(kind: MarkKind, confidence: Double) {
        self.kind = kind
        self.confidence = confidence
    }
}

/// What a group of strokes was read as: its kind, how sure the recognizer is, the region it covers and what was
/// measured. Made by `MarkRecognizer.recognize(_:in:)` from geometry alone: no model and no network.
public struct MarkReading: Codable, Equatable, Sendable, CustomStringConvertible {
    /// Indices in the supplied stroke array, for mapping back to the app's own mark IDs.
    public let strokeIndices: [Int]
    /// A recent box selected as the source of a following gesture.
    public let selectionStrokeIndices: [Int]?
    /// What the mark was read as. `geometry` decides it.
    public let kind: MarkKind
    /// Confidence in a single interpretation, 0-1. Close alternatives lower it.
    /// A reading under `MarkRecognizer.confidenceFloor` is `unknown`.
    public let confidence: Double
    /// Other kinds that scored above 0.35, best first.
    public let alternatives: [MarkAlternative]
    /// The beats and lanes the mark covers.
    public let region: MarkRegion
    /// What was measured: a zigzag's turns and height, a line's slope, an arrow's ends.
    public let geometry: MarkGeometry

    /// The first of `region.lanes`: the lane the mark belongs to.
    public var primaryLane: String? { region.lanes.first }
    /// The beats covered in each lane crossed, for lines, waves and zigzags.
    public var laneSpans: [MarkLaneSpan] { region.laneSpans }

    /// Qualitative size calibrated on the first iPad round. Keep exact heights in geometry.
    public var sizeClass: String? {
        switch geometry {
        case let .zigzag(_, height): height < 0.75 ? "small" : "tall"
        case let .wave(amplitude, _): 2 * amplitude < 0.75 ? "small" : "big"
        default: nil
        }
    }

    /// Construct a reading from measured or supplied geometry. The geometry determines the kind.
    public init(strokeIndices: [Int] = [], selection: [Int]? = nil, region: MarkRegion,
                geometry: MarkGeometry, confidence: Double, alternatives: [MarkAlternative] = []) {
        self.strokeIndices = strokeIndices
        selectionStrokeIndices = selection
        self.region = region
        self.geometry = geometry
        kind = geometry.kind
        self.confidence = confidence
        self.alternatives = alternatives
    }

    public var description: String {
        func number(_ value: Double) -> String {
            var s = String(format: "%.2f", value)
            while s.last == "0" { s.removeLast() }
            if s.last == "." { s.removeLast() }
            return s == "-0" ? "0" : s
        }
        func location(_ target: MarkTarget) -> String {
            "\(target.lane ?? "outside lanes") beat \(number(target.beat))"
        }
        let lanes = region.lanes.isEmpty ? "no lane" : region.lanes.joined(separator: ", ")
        let span: String
        if laneSpans.count > 1 {
            span = "on " + laneSpans.map {
                "\($0.lane) beats \(number($0.from))–\(number($0.to))"
            }.joined(separator: ", ")
        } else {
            span = "on \(lanes), beats \(number(region.from))–\(number(region.to))"
        }
        let size = sizeClass.map { ", " + $0 } ?? ""
        switch geometry {
        case let .box(dashes), let .circle(dashes):
            let pattern = dashes.isEmpty ? "" : ", dashes at " + dashes.map { number($0.beat) }.joined(separator: ", ")
            return "\(kind.rawValue) \(span)\(pattern)"
        case let .arrow(tail, tip):
            return "arrow from \(location(tail)) to \(location(tip))"
        case let .zigzag(turns, _):
            return "zigzag \(span), \(turns) turns\(size)"
        case let .wave(amplitude, wavelength):
            return "wave \(span)\(size), amplitude \(number(amplitude)), wavelength \(number(wavelength)) beats"
        case let .line(slope, start, end):
            return "\(slope > 0 ? "rising" : "falling") line \(span), \(number(start)) → \(number(end))"
        case let .x(crossing):
            return "X at \(location(crossing))"
        case .unknown:
            return "unknown mark \(span)"
        }
    }
}
