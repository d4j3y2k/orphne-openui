import OpenUI
import SwiftUI

/// The whole instrument patch for one canvas, and the root of every program: `root = Patch(lanes, inks, slices, reads, controls)`. Always write all five lists; an empty one is `[]`. A reading or control only exists if its list names it.
@OpenUIComponent
public struct Patch: View {
    public var lanes: [Lane]
    public var inks: [Ink]
    public var slices: [Slices]
    public var reads: [Reading]
    public var controls: [PatchControl]

    @Environment(\.orphneTimeline) private var timeline

    public var body: some View {
        if let timeline {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .topLeading) {
                    Color.clear.frame(width: timeline.width, height: 1)
                    ForEach(Array(reads.indices), id: \.self) { index in
                        let x = timeline.x(beat: reads[index].span.from)
                        reads[index].badge
                            .alignmentGuide(.leading) { _ in -x }
                    }
                    ForEach(Array(controls.indices), id: \.self) { index in
                        if let span = controls[index].span {
                            let x = timeline.x(beat: span.from)
                            let width = max(44, timeline.x(beat: span.to) - x)
                            let top = timeline.pinnedControlsTop
                            controls[index].view
                                .frame(width: width, alignment: .leading)
                                .alignmentGuide(.leading) { _ in -x }
                                .alignmentGuide(.top) { _ in -top }
                        }
                    }
                }
                rack(pinnedToo: false)
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(reads.indices), id: \.self) { reads[$0].badge }
                rack(pinnedToo: true)
            }
        }
    }

    /// The docked rack: every control that is not pinned (or every control, when there is no canvas to pin to).
    @ViewBuilder private func rack(pinnedToo: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ForEach(Array(controls.indices), id: \.self) { index in
                if pinnedToo || controls[index].span == nil {
                    controls[index].view.frame(minWidth: 88, maxWidth: 160, alignment: .leading)
                }
            }
        }
    }
}

/// How beats map onto the canvas under a `Patch`. The canvas sets it (`.environment(\.orphneTimeline, ...)`), so
/// badges and pinned controls sit on the drawing where their marks are. Without one, a patch draws as a plain
/// list, which is what previews and the demo use.
public struct OrphneTimeline: Sendable, Equatable {
    /// The loop length in beats.
    public var loopBeats: Double
    /// The canvas width in points.
    public var width: CGFloat
    /// Where the row of pinned controls starts, in points below the badges.
    public var pinnedControlsTop: CGFloat

    /// A loop of `loopBeats` drawn `width` points wide.
    public init(loopBeats: Double, width: CGFloat, pinnedControlsTop: CGFloat = 36) {
        self.loopBeats = loopBeats
        self.width = width
        self.pinnedControlsTop = pinnedControlsTop
    }

    /// The x position of a beat.
    public func x(beat: Double) -> CGFloat {
        guard loopBeats > 0 else { return 0 }
        return CGFloat(min(max(beat / loopBeats, 0), 1)) * width
    }
}

extension EnvironmentValues {
    /// The canvas timeline a `Patch` lays its badges and pinned controls out on.
    @Entry public var orphneTimeline: OrphneTimeline? = nil
}
