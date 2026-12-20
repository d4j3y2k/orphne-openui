import Foundation
import OrphneOpenUI

/// The host keeps the IDs inside the circle. Only those hits go through the panel's controls.
/// The rest keep the original program. The toy computes hit parameters without playing audio.
@MainActor
final class KickSelection: FreehandInstrumentAPI {
    private let toy: ToyInstrument
    private let outside: [ToyStroke]

    init(kicks: [ToyStroke], selected: Set<String>) {
        let canvas = CanvasDescription(loopBeats: 4, tempo: 120, lanes: [.init(name: "kick", family: "kick")])
        toy = ToyInstrument(canvas: canvas, strokes: kicks.filter { selected.contains($0.id) })
        outside = kicks.filter { !selected.contains($0.id) }
    }

    func describe(section: UUID) -> CanvasDescription { toy.canvas }
    func availableTargets(lane: String) -> [Target] { toy.availableTargets(lane: lane) }

    // The kick's delay has a time and a feedback amount as well as the send on each hit.
    func canvasControls(section: UUID) -> [CanvasControl] {
        func control(_ target: ControlTarget, startingAt initial: Double) -> CanvasControl {
            let current = toy.live?.controls.first { $0.kind == .fader(target: target, lane: "kick") }
            return CanvasControl(target, lane: "kick", value: current?.value ?? initial)
        }
        return [control(.delay, startingAt: 0), control(.delayTime, startingAt: 0.79),
                control(.delayFeedback, startingAt: 0.5)]
    }

    func validate(_ config: FreehandConfig, section: UUID) -> [FreehandIssue] {
        toy.validate(config, section: section)
    }

    func preview(_ config: FreehandConfig, section: UUID) -> [HitSummary] {
        combined(toy.preview(config, section: section), original: toy.history.first?.config ?? config)
    }

    func apply(_ config: FreehandConfig, section: UUID, at moment: ApplyMoment) throws {
        try toy.apply(config, section: section, at: moment)
    }

    func setControl(_ id: String, value: Double) {
        toy.setControl(id, value: value)
    }

    func hits() -> [HitSummary] {
        guard let original = toy.history.first?.config else { return [] }
        return combined(toy.liveHits(), original: original)
    }

    private func combined(_ selected: [HitSummary], original: FreehandConfig) -> [HitSummary] {
        let rest = ToyEngine.hits(strokes: outside, config: original, canvas: toy.canvas)
        return (selected + rest).sorted { $0.beat < $1.beat }
    }
}
