import CoreGraphics
import Foundation

/// A snapshot of the palette at pen-down. All frames and stroke points share one coordinate
/// space. Chips can wrap, move and disappear without changing their instrument IDs.
public struct InstrumentChipRecognizer<ID: Hashable & Sendable>: Equatable, Sendable {
    /// What a stroke over the palette asks for.
    public enum Gesture: Equatable, Sendable {
        /// One-shot scope for the next written word. Visibility changes only
        /// for enclosed instruments that were previously hidden.
        case target(Set<ID>)
        /// An explicit palette action, never produced by a stroke.
        case showOnly(Set<ID>)
        /// An explicit palette action, never produced by a stroke.
        case hide(ID)
        /// An explicit palette action, never produced by a stroke.
        case reveal(ID)
        /// Mute or unmute one instrument. `gesture(for:)` never returns it: it is for a host's own buttons and menus,
        /// so they can act through the same path.
        case toggleMute(ID)
        /// An explicit palette action, never produced by a stroke.
        case showAll
    }

    /// The palette's frame. A stroke has to start inside it.
    public let bounds: CGRect
    /// Each instrument's chip frame, by instrument ID.
    public let chips: [ID: CGRect]
    /// The frame of the chip that stands for the hidden instruments, when the palette shows one.
    public let hidden: CGRect?
    /// Kept for clients that share the reader between pens. Both select.
    public let markPen: Bool

    public init(bounds: CGRect, chips: [ID: CGRect], hidden: CGRect? = nil, markPen: Bool = true) {
        self.bounds = bounds
        self.chips = chips
        self.hidden = hidden
        self.markPen = markPen
    }

    /// Only a loop selects chips. Visibility and mute are explicit controls.
    public func gesture(for strokes: [MarkStroke]) -> Gesture? {
        guard strokes.count == 1, let first = MarkPath(strokes[0], index: 0),
              bounds.contains(first.points[0]),
              bounds.insetBy(dx: -8, dy: -8).contains(first.bounds) else { return nil }
        let paths = [first]
        // A loop across wrapped chips can be diagonal and fill very little of its bounding
        // box. Test the actual outline so a chip in an empty corner stays out.
        let extent = first.bounds
        if extent.width >= 24, extent.height >= 18,
           hypot(first.chord.x / extent.width, first.chord.y / extent.height) <= 0.5,
           Enclosure(paths, seam: min(first.length * 0.16, 40), minimumFill: 0.30) != nil {
            let ring = first.simple + [first.simple[0]]
            func surrounds(_ chip: CGRect) -> Bool {
                Enclosure.contains(CGPoint(x: chip.midX, y: chip.midY), ring)
            }
            let enclosed = Set(chips.compactMap { surrounds($0.value) ? $0.key : nil })
            guard !enclosed.isEmpty, hidden.map(surrounds) != true else { return nil }
            return .target(enclosed)
        }
        return nil
    }
}
