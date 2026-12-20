/// A span of beats on the canvas, `from` inclusive to `to` exclusive.
public struct BeatSpan: Sendable, Hashable, Codable {
    /// The first beat, inclusive.
    public var from: Double
    /// The end, exclusive.
    public var to: Double

    /// The beats from `from` up to `to`.
    public init(from: Double, to: Double) {
        self.from = from
        self.to = to
    }

    /// The span's length in beats.
    public var length: Double { to - from }

    /// True when `beat` is at or after `from` and before `to`.
    public func contains(_ beat: Double) -> Bool { beat >= from && beat < to }
}
