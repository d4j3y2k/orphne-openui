import Foundation

/// A stand-in instrument: a canvas with a few lanes and drawn strokes, and the toy engine behind
/// `FreehandInstrumentAPI`. The package's tests and demo run against it, so neither needs the app.
@MainActor
public final class ToyInstrument: FreehandInstrumentAPI {
    /// The canvas the toy describes.
    public var canvas: CanvasDescription
    /// What is drawn: hits in lanes and effect-ink marks.
    public var strokes: [ToyStroke]
    /// Lanes the toy refuses to change. This stands for a rule only the instrument knows (a frozen or bounced
    /// block), so the gate's native step has something of its own to reject.
    public var frozenLanes: Set<String> = []

    /// The config that is playing.
    public private(set) var live: FreehandConfig?
    /// Every applied config and when it was asked to start, oldest first. One entry is one undo step.
    public private(set) var history: [(config: FreehandConfig, moment: ApplyMoment)] = []
    /// Every control move, oldest first.
    public private(set) var controlMoves: [(id: String, value: Double)] = []

    /// A toy over `canvas` with `strokes` drawn on it.
    public init(canvas: CanvasDescription, strokes: [ToyStroke] = []) {
        self.canvas = canvas
        self.strokes = strokes
    }

    public func describe(section: UUID) -> CanvasDescription { canvas }

    /// The lanes the toy offers to add: one of each family it knows, less the ones on the canvas.
    public var offeredLanes = ["snare", "clap", "open hat", "hat", "kick", "tom", "bass"]
    /// The lanes added through `addLane`, which `removeLane` may take back.
    public private(set) var addedLanes: [String] = []

    public func addableLanes(section: UUID) -> [String] {
        offeredLanes.filter { canvas.lane(named: $0) == nil }
    }

    public func addLane(named name: String, section: UUID) throws {
        guard addableLanes(section: section).contains(name) else { throw LaneError.cannotAdd(name) }
        canvas.lanes.append(.init(name: name, family: name == "open hat" ? "hat" : name))
        addedLanes.append(name)
    }

    @discardableResult
    public func removeLane(named name: String, section: UUID) -> Bool {
        guard addedLanes.contains(name), !strokes.contains(where: { $0.lane == name }) else { return false }
        canvas.lanes.removeAll { $0.name == name }
        addedLanes.removeAll { $0 == name }
        return true
    }

    public func availableTargets(lane: String) -> [Target] {
        ToyEngine.targets(family: canvas.lane(named: lane)?.family ?? lane)
    }

    public func validate(_ config: FreehandConfig, section: UUID) -> [FreehandIssue] {
        var issues: [FreehandIssue] = []
        for lane in config.lanes {
            if canvas.lane(named: lane.name) == nil {
                issues.append(FreehandIssue(statement: lane.id, message: "there is no lane \"\(lane.name)\""))
            }
            if frozenLanes.contains(lane.name) {
                issues.append(FreehandIssue(statement: lane.id, message: "\"\(lane.name)\" is frozen and cannot be changed"))
            }
        }
        for ink in config.inks {
            if !(ink.min >= 0 && ink.min < ink.max && ink.max <= 1) {
                issues.append(FreehandIssue(statement: ink.id, message: "min and max must satisfy 0 <= min < max <= 1"))
            }
            if !config.lanes.isEmpty, !config.lanes.contains(where: { availableTargets(lane: $0.name).contains(ink.target) }) {
                issues.append(FreehandIssue(statement: ink.id, message: "\"\(ink.target.rawValue)\" does not apply to any lane here"))
            }
        }
        let spans = config.ops.map { ($0.id, $0.span) } + config.controls.compactMap { control in control.span.map { (control.id, $0) } }
        for (id, span) in spans where !(span.from >= 0 && span.from < span.to && span.to <= canvas.loopBeats) {
            issues.append(FreehandIssue(statement: id, message: "beats \(format(span.from))-\(format(span.to)) are outside the loop"))
        }
        return issues
    }

    public func preview(_ config: FreehandConfig, section: UUID) -> [HitSummary] {
        ToyEngine.hits(strokes: strokes, config: config, canvas: canvas)
    }

    public func apply(_ config: FreehandConfig, section: UUID, at moment: ApplyMoment) throws {
        let issues = validate(config, section: section)
        guard issues.isEmpty else { throw ToyInstrumentError.rejected(issues) }
        live = config
        history.append((config, moment))
    }

    /// `id` is a control's statement name, or a reading's when the reading has its own fader.
    public func setControl(_ id: String, value: Double) {
        controlMoves.append((id, value))
        if let index = live?.controls.firstIndex(where: { $0.id == id }) {
            live?.controls[index].value = value
        }
        if let index = live?.ops.firstIndex(where: { $0.id == id }), let op = live?.ops[index] {
            switch op.action {
            case .stutter: live?.ops[index].action = .stutter(rate: Int(value.rounded()))
            case .accent: live?.ops[index].action = .accent(amount: value)
            case .feel(let kind, _): live?.ops[index].action = .feel(kind: kind, amount: value)
            default: break
            }
        }
    }

    /// The hits the live config plays now.
    public func liveHits() -> [HitSummary] {
        live.map { ToyEngine.hits(strokes: strokes, config: $0, canvas: canvas) } ?? []
    }
}

/// Why the toy refused a config.
public enum ToyInstrumentError: Error, Equatable {
    /// `apply` was given a config `validate` rejects.
    case rejected([FreehandIssue])
}

extension ToyInstrument {
    /// A demo canvas: two bars at 90 BPM with a hat lane and a kick lane, a loose groove drawn in
    /// two lanes with two effect inks over it, and one drawn mark of each starter kind.
    public static func demo() -> ToyInstrument {
        ToyInstrument(canvas: demoCanvas, strokes: demoStrokes)
    }

    /// The demo's canvas, without its strokes.
    public nonisolated static let demoCanvas = CanvasDescription(
        loopBeats: 8,
        tempo: 90,
        lanes: [
            .init(name: "hat", family: "hat"),
            .init(name: "kick", family: "kick"),
        ],
        marks: [
            .init(id: "m1", kind: .box, span: BeatSpan(from: 0, to: 4), lanes: ["hat"]),
            .init(id: "m2", kind: .arrow, span: BeatSpan(from: 2, to: 6), lanes: ["hat", "kick"]),
            .init(id: "m3", kind: .wave, span: BeatSpan(from: 4, to: 8), lanes: ["hat"]),
            .init(id: "m4", kind: .line, span: BeatSpan(from: 6, to: 8), lanes: ["hat", "kick"]),
            .init(id: "m5", kind: .circle, span: BeatSpan(from: 0, to: 0.5), lanes: ["kick"]),
            .init(id: "m6", kind: .x, span: BeatSpan(from: 2, to: 3), lanes: ["kick"]),
            .init(id: "m7", kind: .zigzag, span: BeatSpan(from: 7, to: 8), lanes: ["hat"]),
        ])

    /// A loose two-bar groove: timing is a little off the grid on purpose.
    public nonisolated static let demoStrokes: [ToyStroke] = {
        var out: [ToyStroke] = []
        func hit(_ lane: String, _ beat: Double, _ height: Double) {
            out.append(ToyStroke(id: "s\(out.count + 1)", lane: lane, beat: beat, height: height))
        }
        func ink(_ colour: InkColour, _ beat: Double, _ height: Double) {
            out.append(ToyStroke(id: "s\(out.count + 1)", ink: colour, beat: beat, height: height))
        }
        // The hat lane: 8ths, loud on the beat and soft between, plus a few ghost notes.
        let nudge = [0, 0.02, -0.01, 0.035, 0, 0.015, -0.02, 0.04]
        for i in 0..<16 { hit("hat", max(0, Double(i) * 0.5 + nudge[i % 8]), i % 2 == 0 ? 0.78 : 0.36) }
        for beat in [1.77, 3.74, 5.27, 7.76] { hit("hat", beat, 0.18) }
        // The kick lane. 5.62 sits between 8ths on purpose: a grid moves it, "free" does not.
        for (beat, height) in [(0, 0.9), (1.78, 0.55), (2.5, 0.75), (4, 0.9), (5.62, 0.5), (6.5, 0.8)] { hit("kick", beat, height) }
        // Indigo and cyan: effect inks, shared by every lane. Each holds until the next mark of its colour.
        for (beat, height) in [(0, 0.12), (3.45, 0.85), (4, 0.3), (6.95, 0.8)] { ink(.indigo, beat, height) }
        for (beat, height) in [(0, 0.05), (3.45, 0.65), (4, 0.04), (7.45, 0.75)] { ink(.cyan, beat, height) }
        return out
    }()
}
