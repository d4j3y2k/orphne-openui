#if canImport(UIKit)
import SwiftUI
import UIKit

// A tool swipe can land one finger on the end of a slider and the other
// two on the canvas. Check the window event before the first knob jump.
@MainActor private func partOfSwipe(_ touch: UITouch, in event: UIEvent) -> Bool {
    guard touch.type == .direct, let all = event.allTouches, all.count >= 3 else { return false }
    return all.lazy.filter {
        $0.type == .direct && $0.phase != .ended && $0.phase != .cancelled && $0.majorRadius < 36
    }.prefix(3).count == 3
}

/// Claim only touches that land inside the slider. Recognizing on down leaves the
/// surrounding panel free to scroll or flick everywhere else. A pan recognizer
/// would wait for a movement threshold, and a scroll view can defer UIControl
/// touches even after the knob has been hit.
private final class SliderContact: UIGestureRecognizer {
    private var contact: UITouch?
    private(set) var point = CGPoint.zero

    private func sample(_ touch: UITouch) {
        point = touch.type == .pencil ? touch.preciseLocation(in: view) : touch.location(in: view)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard contact == nil, let slider = view as? UISlider, slider.isEnabled,
              let touch = touches.first, slider.bounds.contains(touch.location(in: slider)) else {
            if contact == nil { state = .failed }
            return
        }
        if partOfSwipe(touch, in: event) {
            // Consume the contact so UISlider's native tracking cannot take
            // it instead. No .began means no scrub, edit or history bracket.
            state = .recognized
            return
        }
        contact = touch
        sample(touch)
        state = .began
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let contact, touches.contains(contact) else { return }
        sample(contact)
        state = .changed
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let contact, touches.contains(contact) else { return }
        sample(contact)
        state = .ended
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        if let contact, touches.contains(contact) { state = .cancelled }
    }

    override func reset() {
        contact = nil
        super.reset()
    }
}

/// Watch taps in parallel with tracking. No failure dependency in either
/// direction, even when the enclosing panel has its own flick gesture.
private final class ThumbDoubleTap: UITapGestureRecognizer {
    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let slider = view as? TrackingSlider, slider.isEnabled, let touch = touches.first,
              !partOfSwipe(touch, in: event), slider.thumbTarget.contains(touch.location(in: slider)) else {
            state = .failed
            return
        }
        super.touchesBegan(touches, with: event)
    }
}

/// Retain the platform drawing, adjustable accessibility element and control
/// events. Only the input path differs. Hit geometry comes from this slider's
/// own thumb and track (which vary between system versions and control sizes).
public final class TrackingSlider: UISlider {
    /// The value lands on a multiple of this from the minimum. Nil for a continuous slider.
    public var step: Double?
    /// Where a double tap on the thumb puts the value, and the resting point a scrub ticks on as it passes.
    public var defaultValue: Double = 0.5
    /// How the label shown while scrubbing finely writes the value (`Fine · 1/8`). Nil writes a percentage.
    public var format: ((Double) -> String)?
    /// Commit a discrete reset independently of UIKit's final valueChanged on lift.
    public var onReset: (() -> Void)?
    /// True while a touch is moving the value, from touch-down to lift. A host leaves the value alone meanwhile.
    public var isScrubbing: Bool { scrub != nil }
    private var scrub: SliderScrub?
    private var travel: CGFloat = 0
    private let feedback = UISelectionFeedbackGenerator()
    private var fineLabel: UILabel?

    /// At least 44 pt tall, the least a finger can hit.
    public override var intrinsicContentSize: CGSize {
        var size = super.intrinsicContentSize
        size.height = max(44, size.height)
        return size
    }

    /// Where a touch takes the thumb: the thumb, widened to 44 by 44 pt and kept within the slider at either end.
    public var thumbTarget: CGRect {
        let knob = thumbRect(forBounds: bounds, trackRect: trackRect(forBounds: bounds), value: value)
        let width = max(knob.width, 44)
        let height = max(knob.height, 44)
        return CGRect(x: max(bounds.minX, min(bounds.maxX - width, knob.midX - width / 2)),
                      y: bounds.midY - height / 2, width: width, height: height)
    }

    /// A slider that follows a touch from touch-down, scrubs more finely away from the track, and puts the default
    /// value back on a double tap of its thumb.
    public override init(frame: CGRect) {
        super.init(frame: frame)
        install()
    }

    /// The same, from a storyboard or nib.
    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        install()
    }

    private func install() {
        let tap = ThumbDoubleTap(target: self, action: #selector(resetThumb))
        tap.numberOfTapsRequired = 2
        tap.cancelsTouchesInView = false
        tap.delaysTouchesBegan = false
        tap.delaysTouchesEnded = false
        tap.requiresExclusiveTouchType = true
        addGestureRecognizer(tap)
        let contact = SliderContact(target: self, action: #selector(follow(_:)))
        contact.delaysTouchesBegan = true
        addGestureRecognizer(contact)
    }

    @objc private func resetThumb() {
        // The tap and the final tracking event may be delivered in either
        // order. Do not let an outstanding lift reapply the last drag delta.
        finish()
        apply(Float(defaultValue), resetting: true)
    }

    /// Only touches inside the slider's bounds are its own: the hit area is the visible frame reported to the mark
    /// pen, and a thumb that sticks out is given no second gesture owner.
    public override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard bounds.contains(point), super.hitTest(point, with: event) != nil else { return nil }
        return self
    }

    @objc private func follow(_ touch: SliderContact) {
        switch touch.state {
        case .began:
            let track = trackRect(forBounds: bounds)
            let low = thumbRect(forBounds: bounds, trackRect: track, value: minimumValue).midX
            let high = thumbRect(forBounds: bounds, trackRect: track, value: maximumValue).midX
            travel = high - low
            let knobStart = thumbTarget.contains(touch.point)
            let span = maximumValue - minimumValue
            let fraction = span > 0 ? CGFloat((value - minimumValue) / span) : 0
            scrub = SliderScrub(fraction: fraction, x: touch.point.x)
            sendActions(for: .touchDown)
            if !knobStart, travel != 0 {
                scrub = SliderScrub(fraction: fraction, x: low + fraction * travel)
                move(to: touch.point)
            }
            feedback.prepare()
        case .changed:
            move(to: touch.point)
        case .ended:
            guard isScrubbing else { return }
            move(to: touch.point)
            finish()
            sendActions(for: bounds.contains(touch.point) ? .touchUpInside : .touchUpOutside)
        case .cancelled, .failed:
            if isScrubbing {
                finish()
                sendActions(for: .touchCancel)
            }
        default: break
        }
    }

    private func move(to point: CGPoint) {
        guard let previous = scrub?.fraction else { return }
        let distance = point.y - bounds.midY
        scrub?.move(x: point.x, distance: distance, travel: travel)
        if let fraction = scrub?.fraction, fraction != previous {
            apply(minimumValue + Float(fraction) * (maximumValue - minimumValue))
        }
        if abs(distance) >= 60 {
            showFineValue()
        } else {
            fineLabel?.removeFromSuperview()
            fineLabel = nil
        }
    }

    private func showFineValue() {
        let label: UILabel
        if let fineLabel { label = fineLabel }
        else {
            label = UILabel()
            label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            label.textColor = .label
            label.backgroundColor = .secondarySystemBackground
            label.textAlignment = .center
            label.adjustsFontSizeToFitWidth = true
            label.isUserInteractionEnabled = false
            label.accessibilityIdentifier = "slider.fine"
            addSubview(label)
            fineLabel = label
        }
        label.frame = CGRect(x: 0, y: bounds.minY, width: bounds.width, height: 14)
        let text = format?(Double(value)) ?? "\(Int((value * 100).rounded()))%"
        label.text = "Fine · " + text
    }

    private func finish() {
        scrub = nil
        fineLabel?.removeFromSuperview()
        fineLabel = nil
    }

    private func apply(_ candidate: Float, resetting: Bool = false) {
        var next = candidate
        if let step, step > 0 {
            let unit = Float(step)
            next = minimumValue + ((candidate - minimumValue) / unit).rounded() * unit
        }
        next = min(maximumValue, max(minimumValue, next))
        guard next != value || resetting else { return }
        let tick = (isScrubbing || resetting) && SliderScrub.ticks(from: value, to: next, range: minimumValue...maximumValue,
                                                    resting: Float(defaultValue))
        // Position just this slider before sending the value into the model.
        UIView.performWithoutAnimation {
            setValue(next, animated: false)
            layoutIfNeeded()
        }
        if resetting, let onReset { onReset() }
        else { sendActions(for: .valueChanged) }
        if tick { feedback.selectionChanged() }
    }

    // Route an accessibility adjustment through the same valueChanged action
    // even when there is no tracking touch to open a workbench edit.
    private var increment: Float { step.map { Float($0) } ?? (maximumValue - minimumValue) / 10 }
    /// One step up (a tenth of the range when there is no step), sent as a touch's change is.
    public override func accessibilityIncrement() { if isEnabled { apply(value + increment) } }
    /// One step down, the same way.
    public override func accessibilityDecrement() { if isEnabled { apply(value - increment) } }
}

/// The binding version used for written controls. The tracking slider owns its
/// value until lift, including while a playback update replaces the binding.
public struct TrackingFader: UIViewRepresentable {
    @Binding private var value: Double
    private let range: ClosedRange<Double>
    private let step: Double?

    private let defaultValue: Double
    private let format: ((Double) -> String)?
    private let reset: (() -> Void)?
    private let overlayThumbDiameter: CGFloat?
    private let tracking: ((Bool) -> Void)?

    /// A fader for `value` within `range`, landing on multiples of `step` if there is one. A double tap on its thumb
    /// calls `reset`, or with none puts `defaultValue` back. `format` writes the value while scrubbing finely.
    /// Pass `overlayThumbDiameter` to use invisible tracking over a custom fill that draws its own thumb.
    /// `tracking` brackets continuous touches, including the last delivered value. Discrete actions bypass it.
    public init(value: Binding<Double>, in range: ClosedRange<Double>, step: Double? = nil,
                defaultValue: Double = 0.5, format: ((Double) -> String)? = nil,
                overlayThumbDiameter: CGFloat? = nil, tracking: ((Bool) -> Void)? = nil, reset: (() -> Void)? = nil) {
        self.overlayThumbDiameter = overlayThumbDiameter
        self.tracking = tracking
        self.defaultValue = defaultValue
        self.format = format
        self.reset = reset
        _value = value
        self.range = range
        self.step = step
    }

    /// Carries the slider's changes into the binding.
    @MainActor public final class Coordinator: NSObject {
        fileprivate var binding: Binding<Double>
        fileprivate var tracking: ((Bool) -> Void)?
        private var finishTracking: ((Bool) -> Void)?
        fileprivate init(_ binding: Binding<Double>, tracking: ((Bool) -> Void)?) {
            self.binding = binding
            self.tracking = tracking
        }
        private var link: CADisplayLink?
        private var sent = false
        private var pending: Double?

        // UIKit can dispatch a backlog of touch events before it presents
        // another frame. The knob still tracks every sample. Send the first
        // movement immediately and keep the latest continuous value for
        // that refresh. Steppers and accessibility actions stay discrete.
        @objc func begin(_ slider: TrackingSlider) {
            guard slider.step == nil, link == nil else { return }
            let clock = CADisplayLink(target: self, selector: #selector(refresh))
            if let fps = slider.window?.windowScene?.screen.maximumFramesPerSecond {
                clock.preferredFramesPerSecond = fps
            }
            clock.add(to: .main, forMode: .common)
            link = clock
            finishTracking = tracking
            tracking?(true)
        }

        @objc func change(_ slider: TrackingSlider) {
            let next = Double(slider.value)
            if sent { pending = next; return }
            sent = link != nil
            binding.wrappedValue = next
        }

        @objc func refresh() {
            sent = pending != nil
            if let pending {
                self.pending = nil
                binding.wrappedValue = pending
            }
        }

        @objc func end() {
            link?.invalidate()
            link = nil
            sent = false
            let finished = finishTracking
            finishTracking = nil
            if let pending {
                self.pending = nil
                binding.wrappedValue = pending
            }
            finished?(false)
        }

        func cancel() {
            pending = nil
            end()
        }
    }

    /// The coordinator for this fader's binding.
    public func makeCoordinator() -> Coordinator { Coordinator($value, tracking: tracking) }
    /// A `TrackingSlider` whose changes reach the binding.
    public func makeUIView(context: Context) -> TrackingSlider {
        let slider = TrackingSlider(frame: .zero)
        if let diameter = overlayThumbDiameter, diameter > 0 {
            let clear = UIGraphicsImageRenderer(size: CGSize(width: diameter, height: diameter)).image { _ in }
            slider.setThumbImage(clear, for: .normal)
            slider.setThumbImage(clear, for: .highlighted)
            slider.minimumTrackTintColor = .clear
            slider.maximumTrackTintColor = .clear
            slider.setMinimumTrackImage(UIImage(), for: .normal)
            slider.setMaximumTrackImage(UIImage(), for: .normal)
        }
        slider.addTarget(context.coordinator, action: #selector(Coordinator.begin), for: .touchDown)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.change), for: .valueChanged)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.end), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        return slider
    }

    /// Brings the slider up to date, except its value and range while a touch is moving it.
    public func updateUIView(_ slider: TrackingSlider, context: Context) {
        context.coordinator.binding = $value
        context.coordinator.tracking = tracking
        slider.onReset = { [weak coordinator = context.coordinator] in
            coordinator?.cancel()
            if let reset { reset() } else { value = defaultValue }
        }
        slider.format = format
        slider.defaultValue = defaultValue
        slider.isEnabled = context.environment.isEnabled
        guard !slider.isScrubbing else { return }
        slider.step = step
        slider.minimumValue = Float(range.lowerBound)
        slider.maximumValue = Float(range.upperBound)
        slider.value = Float(value)
    }

    /// A transparent overlay uses the entire proposed bar as its touch area.
    public func sizeThatFits(_ proposal: ProposedViewSize, uiView: TrackingSlider, context: Context) -> CGSize? {
        guard overlayThumbDiameter != nil else { return nil }
        let size = uiView.intrinsicContentSize
        return CGSize(width: proposal.width ?? size.width, height: proposal.height ?? size.height)
    }

    /// Stop refreshes and discard buffered motion when the binding goes away.
    public static func dismantleUIView(_ slider: TrackingSlider, coordinator: Coordinator) {
        coordinator.cancel()
    }
}
#endif
