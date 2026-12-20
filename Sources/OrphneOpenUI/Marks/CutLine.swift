import CoreGraphics
import Foundation

/// An upright line drawn across a block: "cut the block here".
///
/// The cut rule is separate from `MarkRecognizer.recognize`, whose readings it does not change: an upright stroke
/// is narrower than any ramp `recognize` accepts, so it reads there as unknown, and the cut rule takes that free
/// space. A host that wants cuts asks `MarkRecognizer.cuts` first and gives `recognize` the strokes that are left.
public struct MarkCut: Equatable, Sendable {
    /// The stroke, as an index in the supplied array.
    public let strokeIndex: Int
    /// Where the block is cut: the line's x halfway up its height, unsnapped.
    public let x: Double
    /// The beat at `x`.
    public let beat: Double
    /// The line's extent, canvas points, y down.
    public let top: Double
    /// The line's lower end.
    public let bottom: Double
    /// The lanes the line crosses by at least half their height, top to bottom. Never empty.
    public let lanes: [String]
    /// The blocks of those lanes that hold the cut's beat. Empty when the canvas names no blocks.
    public let blockIDs: [String]
    /// How straight and upright the line is, 0-1.
    public let confidence: Double

    /// A cut as `MarkRecognizer.cuts` reports it.
    public init(strokeIndex: Int, x: Double, beat: Double, top: Double, bottom: Double,
                lanes: [String], blockIDs: [String], confidence: Double) {
        self.strokeIndex = strokeIndex
        self.x = x
        self.beat = beat
        self.top = top
        self.bottom = bottom
        self.lanes = lanes
        self.blockIDs = blockIDs
        self.confidence = confidence
    }
}

extension MarkRecognizer {
    /// Upright strokes are ink. Retain this entry point for clients of earlier releases.
    public static func cuts(_ strokes: [MarkStroke], in canvas: MarkCanvas) -> [MarkCut] { [] }
}
