import SwiftUI

/// The picture on a reading's badge: the mark it came from.
public enum ReadingGlyph: Sendable {
    case zigzag, box, arrow, wave, rise, fall, circle, cross

    var symbol: String {
        switch self {
        case .zigzag: "bolt.horizontal"
        case .box: "square.dashed"
        case .arrow: "arrow.right"
        case .wave: "water.waves"
        case .rise: "arrow.up.right"
        case .fall: "arrow.down.right"
        case .circle: "circle"
        case .cross: "xmark"
        }
    }
}

/// A reading on the canvas: the mark's glyph, what it was read as, and an optional small control.
public struct ReadingBadge<Accessory: View>: View {
    private let says: String
    private let glyph: ReadingGlyph
    private let accessory: Accessory

    /// A badge that reads `says`, after the mark's `glyph`, with a small control after it.
    public init(_ says: String, glyph: ReadingGlyph, @ViewBuilder accessory: () -> Accessory) {
        self.says = says
        self.glyph = glyph
        self.accessory = accessory()
    }

    public var body: some View {
        HStack(spacing: 6) {
            Image(systemName: glyph.symbol).imageScale(.small)
            Text(says).font(.caption2.weight(.semibold)).lineLimit(1)
            accessory
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.thinMaterial, in: Capsule())
        .fixedSize()
    }
}

extension ReadingBadge where Accessory == EmptyView {
    /// A badge with no control.
    public init(_ says: String, glyph: ReadingGlyph) {
        self.init(says, glyph: glyph) { EmptyView() }
    }
}

/// The small fader on a badge or in the rack.
public struct MiniFader: View {
    private let value: Binding<Double>
    private let range: ClosedRange<Double>
    private let step: Double?
    private let defaultValue: Double
    private let format: ((Double) -> String)?
    private let reset: (() -> Void)?

    /// A fader over `range`, snapping to `step` when one is given. On iOS it is a `TrackingFader`: a double tap on
    /// its thumb calls `reset`, or with none puts `defaultValue` back, and `format` writes the value while it is
    /// scrubbed finely. Elsewhere it is a system slider, and those three are not used.
    public init(_ value: Binding<Double>, in range: ClosedRange<Double>, step: Double? = nil,
                defaultValue: Double = 0.5, format: ((Double) -> String)? = nil, reset: (() -> Void)? = nil) {
        self.value = value
        self.range = range
        self.step = step
        self.defaultValue = defaultValue
        self.format = format
        self.reset = reset
    }

    // Snap the raw thumb position before rounding to a step. A saved value or
    // follower near an end still displays its exact value. Keep each step reachable.
    var drag: Binding<Double> {
        let edge = min((range.upperBound - range.lowerBound) * 0.05, (step ?? .infinity) / 2)
        return Binding(get: { value.wrappedValue }, set: { next in
            let snapped: Double
            if next <= range.lowerBound + edge { snapped = range.lowerBound }
            else if next >= range.upperBound - edge { snapped = range.upperBound }
            else if let step, step > 0 {
                snapped = min(range.upperBound, range.lowerBound + ((next - range.lowerBound) / step).rounded() * step)
            } else { snapped = next }
            if snapped != value.wrappedValue { value.wrappedValue = snapped }
        })
    }

    public var body: some View {
        #if canImport(UIKit)
        // A full-track grab reaches either endpoint directly. A 5% magnet
        // would swallow the first few points when leaving either end.
        TrackingFader(value: value, in: range, step: step, defaultValue: defaultValue, format: format, reset: reset)
            .frame(width: 88, height: 44)
        #else
        Group {
            if let step {
                Slider(value: drag, in: range)
                    .accessibilityAdjustableAction { direction in
                        switch direction {
                        case .increment: drag.wrappedValue = value.wrappedValue + step
                        case .decrement: drag.wrappedValue = value.wrappedValue - step
                        @unknown default: break
                        }
                    }
            } else {
                Slider(value: drag, in: range)
            }
        }
        .controlSize(.mini)
        .frame(width: 88)
        #endif
    }
}
