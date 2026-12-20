import Foundation
import Observation

// The program of one section canvas: its text, the performer's values, the compiled config, and the versions
// behind them. Everything that changes the instrument goes through here, and nothing gets in without passing
// the gate, so a bad patch leaves the old program playing and leaves no undo entry.

/// One control the performer can move: a fader on a reading's amount, a fader in the rack, or a switch.
public struct LiveControl: Sendable, Equatable, Identifiable {
    /// The statement it comes from: a reading (`r7`) or a control. `FreehandInstrumentAPI.setControl` takes it.
    public var id: String
    /// The name shown on the control.
    public var label: String
    /// The `$variable` it moves.
    public var variable: String
    /// A fader's travel; nil for a switch.
    public var range: ClosedRange<Double>?
    /// A fader that moves in whole steps (a stutter rate, a transpose, an octave).
    public var step: Double?
    /// Where it is now: a fader's position, or 0 / 1 for a switch.
    public var value: Double
    /// The beats it covers on the canvas: a reading's span or a pin's. Nil for a control in the rack.
    public var span: BeatSpan?
    /// The lane it belongs to, when it has one.
    public var lane: String?
    /// True for a reading's own fader.
    public var isReading: Bool
    /// The summoned panel it sits in, if any.
    public var panel: String? = nil
    /// True for a fader that follows another's variable (`0.2 + 0.6 * $dreamy`): it shows where it stands and
    /// is not moved by hand. Its `variable` is empty.
    public var follows = false
    /// For a fader that holds its variable through what it computes with it (`1 - 0.4 * $underwater`): what its
    /// target gets now. `value` is then the variable's own, which is where the hand has it. Nil for any other.
    public var drives: Double? = nil
}

/// Why a `ProgramStore` could not start.
public enum ProgramStoreError: Error, Equatable {
    /// The first program did not pass the gate.
    case rejected([GateIssue])
}

/// The program of one section canvas: its text, the performer's values, the compiled config and the versions
/// behind them. Everything that changes the instrument goes through it, and nothing gets in without passing
/// the gate: a bad patch leaves the old program playing and no undo entry.
@MainActor
@Observable
public final class ProgramStore {
    /// One program that was live, as it was when the next one replaced it.
    public struct Version: Sendable, Equatable, Identifiable {
        public var id: Int
        /// The program text.
        public var program: String
        /// The performer's values.
        public var state: ProgramState
        /// The program compiled with those values.
        public var config: FreehandConfig
        /// Who wrote it.
        public var author: PatchAuthor
        /// The mark it was written for, if any.
        public var mark: String?
        /// Versions written for one gesture share a group, and one undo removes them together: a template's
        /// reading and the cloud writer's refinement of it.
        public var group: Int
        /// When it started to sound.
        public var moment: ApplyMoment
        /// What the gate noticed without failing.
        public var notes: [String]
    }

    /// The section canvas the program is for.
    public let section: UUID
    /// The program text. Only a gated patch or an undo changes it; moving a control never does.
    public private(set) var program: String
    /// The performer's values: only the variables they have moved.
    public private(set) var state: ProgramState
    /// The program compiled with those values: what the instrument plays.
    public private(set) var config: FreehandConfig {
        didSet {
            if oldValue.panels != config.panels { panels = config.panels }
        }
    }
    /// The current panel list. A toolbar can observe this separately from moving values in `config`.
    public private(set) var panels: [FreehandConfig.Panel]
    /// Every version, oldest first. The last one is live.
    public private(set) var versions: [Version]

    /// Optional host policy for a new word when all panel slots are occupied.
    /// The host chooses a panel, supplies the explanation if it cannot make
    /// room, and keeps that panel's values around the synchronous commit.
    /// It can decline by leaving the commit uncalled. Probes never call it.
    @ObservationIgnored public var panelOverflow: (() -> (panel: String, message: String, keeping: (_ commit: () -> Bool) -> Bool))?

    @ObservationIgnored private let api: any FreehandInstrumentAPI
    @ObservationIgnored private let gate: Gate
    @ObservationIgnored private var nextVersion = 1
    @ObservationIgnored private var nextGroup = 1

    /// How a control move was worked out. A drag is a tick every few milliseconds on the main actor, so the
    /// cheapest way that gives the same config is taken.
    public enum MovePath: Sendable, Equatable {
        /// The variable is only bound (a fader's value, a roll's rate): its places in the config are set. Nothing
        /// is parsed or evaluated.
        case direct
        /// Other statements compute with it: the kept parse is evaluated once with the new value.
        case evaluated
        /// The whole gate, when neither of the others can answer.
        case checked
    }
    /// How the last `setValue` that changed something was worked out.
    @ObservationIgnored public private(set) var lastMove: MovePath?
    /// When set, a drag hands the instrument a recompiled config at most this often (the first at once, the
    /// last always). Nil: every move does. Bound places are always told at once through `setControl`.
    @ObservationIgnored public var applyInterval: Duration?
    @ObservationIgnored private var live: Gate.Live?
    @ObservationIgnored private var lastApply: ContinuousClock.Instant?
    /// The move that is waiting for `applyInterval`, if one is. Readable inside the module so that tests wait for
    /// it, not for a length of time.
    @ObservationIgnored private(set) var pendingApply: Task<Void, Never>?

    /// Starts from a whole program, which must pass the gate. It becomes version 0 and is handed to the instrument.
    public init(program: String, state: ProgramState = [:], api: any FreehandInstrumentAPI, section: UUID, gate: Gate = Gate()) throws {
        self.api = api
        self.gate = gate
        self.section = section
        let result = gate.check(program, base: nil, state: state, api: api, section: section)
        guard result.passed, let config = result.config, let text = result.program else {
            throw ProgramStoreError.rejected(result.issues)
        }
        try api.apply(config, section: section, at: .nextBar)
        self.program = text
        self.state = state
        self.config = config
        self.panels = config.panels
        self.versions = [Version(id: 0, program: text, state: state, config: config, author: .preset, mark: nil, group: 0,
                                 moment: .nextBar, notes: result.notes)]
    }

    /// The live version.
    public var current: Version { versions[versions.count - 1] }
    /// True when there is an earlier version to go back to.
    public var canUndo: Bool { versions.count > 1 }

    /// A new undo group, for the patches of one gesture.
    public func newGroup() -> Int {
        defer { nextGroup += 1 }
        return nextGroup
    }

    /// Whether any live version belongs to the group: false once the performer has undone it.
    public func holds(group: Int) -> Bool { versions.contains { $0.group == group } }

    /// Gates a patch against the current program and, if it passes, makes the result live at `moment` as a new
    /// version. If it fails, or the instrument refuses it, nothing changes: the old program plays on and there
    /// is no undo entry. A patch that leaves the program as it is passes without a new version.
    @discardableResult
    public func submit(_ reply: String, author: PatchAuthor, mark: String? = nil, group: Int? = nil, at moment: ApplyMoment = .nextBar) -> GateResult {
        var result = gate.check(reply, base: program, state: state, api: api, section: section)
        guard result.passed, let config = result.config, let merged = result.program else { return result }
        guard merged != program || config != self.config else { return result }
        dropPendingApply()
        willStep?(group != nil && group == current.group)
        do {
            try api.apply(config, section: section, at: moment)
        } catch {
            result.config = nil
            result.issues = [GateIssue(step: .native, code: "native", message: "the instrument refused the patch: \(error)")]
            return result
        }
        program = merged
        self.config = config
        // A value the performer set for a variable the patch deleted goes with it. Otherwise a later variable of
        // the same name would start where the old one was left. Undo still has it: the earlier version keeps its values.
        let declared = Set(ProgramText.statements(in: merged).filter(\.isState).map(\.name))
        state.values = state.values.filter { declared.contains($0.key) }
        versions.append(Version(id: nextVersion, program: merged, state: state, config: config, author: author, mark: mark,
                                group: group ?? newGroup(), moment: moment, notes: result.notes))
        nextVersion += 1
        return result
    }

    /// Gates a patch and folds it into the current version, with no undo entry of its own. For housekeeping
    /// that is not a step of the performer's, such as taking in a lane the canvas gained: undo should not stop
    /// on it. If it fails, or the instrument refuses it, nothing changes.
    @discardableResult
    public func amend(_ reply: String) -> GateResult {
        var result = gate.check(reply, base: program, state: state, api: api, section: section)
        guard result.passed, let config = result.config, let merged = result.program else { return result }
        guard merged != program || config != self.config else { return result }
        dropPendingApply()
        do {
            try api.apply(config, section: section, at: .nextBeat)
        } catch {
            result.config = nil
            result.issues = [GateIssue(step: .native, code: "native", message: "the instrument refused the patch: \(error)")]
            return result
        }
        program = merged
        self.config = config
        versions[versions.count - 1].program = merged
        versions[versions.count - 1].config = config
        return result
    }

    /// Give a native control its own undo step alongside the program.
    /// The host keeps the changed value under this version id.
    public func recordNativeEdit() -> Int {
        willStep?(false)   // ONE HISTORY: a version of its own is a step of its own
        let group = newGroup()
        versions.append(Version(id: nextVersion, program: program, state: state, config: config,
                                author: .hand, mark: nil, group: group, moment: .nextBeat, notes: []))
        nextVersion += 1
        return current.id
    }

    /// Forgets every version but the live one: there is nothing to undo. For when the canvas changed under the
    /// program so that its older versions can no longer be played (a lane they name is gone).
    public func forgetHistory() {
        versions = [current]
    }

    /// ONE HISTORY (Dec 16): called just before the store takes a new version, before the instrument is given it.
    /// The host's history brackets the step from here (the app's undo stack is the one order of steps).
    /// `continuing` is true when the version joins the live version's group: the same gesture, so the same step.
    @ObservationIgnored public var willStep: ((_ continuing: Bool) -> Void)?

    /// REDO: versions an `undo` removed are live again at `moment`, exactly as they were: their text, values and
    /// compiled config. The caller kept them (`versions`, before the undo) and gives them back in order. False,
    /// with nothing changed, when they do not follow the live version or the instrument refuses the newest.
    @discardableResult
    public func restore(_ undone: [Version], at moment: ApplyMoment = .nextBeat) -> Bool {
        guard let target = undone.last, let first = undone.first, first.id > current.id, target.id < nextVersion else { return false }
        dropPendingApply()
        do {
            try api.apply(target.config, section: section, at: moment)
        } catch {
            return false
        }
        versions += undone
        program = target.program
        state = target.state
        config = target.config
        return true
    }

    /// Goes back one gesture: the versions of the newest group are removed, and the one before them is live
    /// again at `moment`, with its text, its values and its compiled config exactly as they were.
    @discardableResult
    public func undo(at moment: ApplyMoment = .nextBar) -> Bool {
        guard canUndo else { return false }
        let group = current.group
        var kept = versions
        while kept.count > 1, kept[kept.count - 1].group == group { kept.removeLast() }
        let target = kept[kept.count - 1]
        dropPendingApply()
        do {
            try api.apply(target.config, section: section, at: moment)
        } catch {
            return false
        }
        versions = kept
        program = target.program
        state = target.state
        config = target.config
        return true
    }

    // MARK: Controls

    /// What a variable holds now: the performer's value, or else what the program declares.
    public func value(of variable: String) -> ProgramState.Value? {
        if let moved = state[variable] { return moved }
        return declaredValue(of: variable)
    }

    /// The original setting for a reading or expression-driven fader.
    public func declaredValue(of variable: String) -> ProgramState.Value? {
        if live?.program == program, let value = live?.declared[variable] { return value }
        guard let declared = ProgramText.statements(in: program).last(where: { $0.name == variable })?.expression else { return nil }
        if declared == "true" { return .bool(true) }
        if declared == "false" { return .bool(false) }
        return Double(declared).map { .number($0) }
    }

    /// The controls the live program has, readings' own faders first.
    public var controls: [LiveControl] {
        if live?.program != program { live = gate.live(program, canvas: Gate.Canvas(api: api, section: section)) }
        guard let live, !live.holds.isEmpty else { return Self.controls(of: config) }
        var values: [String: Double] = [:]
        for variable in live.holds.values {
            if case .number(let n)? = state[variable] ?? live.declared[variable] { values[variable] = n }
        }
        return Self.controls(of: config, holds: live.holds, values: values)
    }

    /// The controls a compiled program gives the performer. Also what a panel that is still being written would
    /// show (`MarkPipeline.preview`).
    ///
    /// - Parameters:
    ///   - holds: the faders that hold a variable through what they compute with it (`Gate.Live.holds`).
    ///   - values: what each of those variables holds now.
    public nonisolated static func controls(of config: FreehandConfig, holds: [String: String] = [:], values: [String: Double] = [:]) -> [LiveControl] {
        var out: [LiveControl] = []
        for op in config.ops {
            guard let variable = op.variable else { continue }
            let (range, step, value): (ClosedRange<Double>, Double?, Double)
            switch op.action {
            case .stutter(let rate): (range, step, value) = (ProgramCompiler.Range.stutterRate, 1, Double(rate))
            case .accent(let amount), .feel(_, let amount): (range, step, value) = (ProgramCompiler.Range.amount, nil, amount)
            default: continue
            }
            out.append(LiveControl(id: op.id, label: op.says, variable: variable, range: range, step: step, value: value,
                                   span: op.span, lane: op.lane, isReading: true))
        }
        for control in config.controls {
            guard let variable = control.variable else {
                if case .fader(_, let lane) = control.kind, control.id == control.statement, let held = holds[control.id], let at = values[held] {
                    // The hand moves the variable; the target gets what the fader's expression makes of it.
                    let travel = Gate.heldTravel
                    out.append(LiveControl(id: control.id, label: control.label, variable: held, range: travel, step: nil,
                                           value: min(max(at, travel.lowerBound), travel.upperBound), span: control.span, lane: lane,
                                           isReading: false, panel: control.panel, drives: control.value))
                } else if case .fader(let target, let lane) = control.kind {
                    out.append(LiveControl(id: control.id, label: control.label, variable: "", range: ControlRange.of(target), step: nil,
                                           value: control.value, span: control.span, lane: lane, isReading: false, panel: control.panel, follows: true))
                }
                continue
            }
            switch control.kind {
            case .fader(let target, let lane):
                out.append(LiveControl(id: control.id, label: control.label, variable: variable, range: ControlRange.of(target), step: ControlTarget.counted.contains(target) ? 1 : nil,
                                       value: control.value, span: control.span, lane: lane, isReading: false, panel: control.panel))
            case .toggle:
                out.append(LiveControl(id: control.id, label: control.label, variable: variable, range: nil, step: nil,
                                       value: control.value, span: control.span, lane: nil, isReading: false, panel: control.panel))
            }
        }
        return out
    }

    /// The performer moves a control. The value is saved beside the program (the text never changes), the config
    /// is recompiled with it, and the instrument is told through `setControl`. When other statements compute
    /// with the variable (`1 - 0.8 * $build`), the recompiled config is applied as well, at the next beat.
    ///
    /// A number is held within the travel of the controls bound to the variable (and to whole steps, for a
    /// stutter rate). Returns false, and changes nothing, if the program does not hold with that value.
    ///
    /// The program is not gated again on every tick of a drag (`MovePath`). It passed the gate when it went
    /// live, with every computed-with variable swept across its control's travel, and a move changes values only.
    ///
    /// - Parameter undoable: true for a discrete edit by hand (a fader's thumb put back to its default): the
    ///   value becomes a version of its own, which `undo` takes back. By default a move changes the newest
    ///   version, as each tick of a drag does.
    @discardableResult
    public func setValue(_ value: ProgramState.Value, for variable: String, undoable: Bool = false) -> Bool {
        // A fader that follows another has no variable to set.
        guard variable.hasPrefix("$") else { return false }
        var value = value
        if case .number(var n) = value {
            for control in controls where control.variable == variable && !control.follows {
                if let range = control.range { n = min(max(n, range.lowerBound), range.upperBound) }
                if let step = control.step, step > 0 { n = (n / step).rounded() * step }
            }
            value = .number(n)
        }
        guard self.value(of: variable) != value else { return true }
        var next = state
        next[variable] = value
        let number: Double
        switch value {
        case .number(let n): number = n
        case .bool(let b): number = b ? 1 : 0
        }
        if live?.program != program { live = gate.live(program, canvas: Gate.Canvas(api: api, section: section)) }
        guard let live else { return false }
        let computes = live.computed.contains(variable)
        let config: FreehandConfig
        if !computes, let rebound = Self.rebound(self.config, variable: variable, to: number) {
            (config, lastMove) = (rebound, .direct)
        } else if let evaluated = gate.config(of: live, state: next) {
            (config, lastMove) = (evaluated, .evaluated)
        } else {
            let result = gate.check(program, base: nil, state: next, api: api, section: section)
            guard result.passed, let checked = result.config else { return false }
            (config, lastMove) = (checked, .checked)
        }
        let before = self.config.controls
        // A thumb reset is a discrete hand edit. Preserve the old position
        // only once validation succeeded, leaving ordinary drag history alone.
        if undoable {
            willStep?(false)
            let group = newGroup()
            versions.append(Version(id: nextVersion, program: program, state: next, config: config,
                                    author: .hand, mark: nil, group: group, moment: .nextBeat, notes: []))
            nextVersion += 1
        }
        state = next
        self.config = config
        versions[versions.count - 1].state = next
        versions[versions.count - 1].config = config
        // (A fader that holds the variable through an expression is told with the followers, below: its target
        // gets what the expression makes of the value, not the value.)
        for control in controls where control.variable == variable && control.drives == nil {
            api.setControl(control.id, value: number)
        }
        // The faders that follow it move with it, as directly as it does.
        if computes {
            for control in config.controls where control.variable == nil {
                if before.first(where: { $0.id == control.id })?.value != control.value { api.setControl(control.id, value: control.value) }
            }
        }
        if computes { applyMoved() }
        return true
    }

    /// The config with a bound variable's new value in each place it is bound, as the compiler would put it
    /// there: held in that place's range, a roll's rate whole. Nil when the variable is bound nowhere.
    static func rebound(_ config: FreehandConfig, variable: String, to value: Double) -> FreehandConfig? {
        var config = config
        var found = false
        func held(_ range: ClosedRange<Double>) -> Double { min(max(value, range.lowerBound), range.upperBound) }
        for index in config.ops.indices where config.ops[index].variable == variable {
            switch config.ops[index].action {
            case .stutter: config.ops[index].action = .stutter(rate: Int(held(ProgramCompiler.Range.stutterRate).rounded()))
            case .accent: config.ops[index].action = .accent(amount: held(ProgramCompiler.Range.amount))
            case .feel(let kind, _): config.ops[index].action = .feel(kind: kind, amount: held(ProgramCompiler.Range.amount))
            default: return nil   // bound somewhere this does not know: let the program say
            }
            found = true
        }
        for index in config.controls.indices where config.controls[index].variable == variable {
            switch config.controls[index].kind {
            case .fader(let target, _): config.controls[index].value = held(ControlRange.of(target))
            case .toggle: config.controls[index].value = value >= 0.5 ? 1 : 0
            }
            found = true
        }
        return found ? config : nil
    }

    /// Hands the instrument the config a move recompiled, at the next beat: now, or within `applyInterval` of
    /// the last time when one is set. The one that is waiting applies whatever is live by then.
    private func applyMoved() {
        guard let applyInterval else {
            try? api.apply(config, section: section, at: .nextBeat)
            return
        }
        guard pendingApply == nil else { return }
        let now = ContinuousClock.now
        let wait = lastApply.map { applyInterval - (now - $0) } ?? .zero
        guard wait > .zero else {
            lastApply = now
            try? api.apply(config, section: section, at: .nextBeat)
            return
        }
        pendingApply = Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard let self, !Task.isCancelled else { return }
            self.pendingApply = nil
            self.lastApply = .now
            try? self.api.apply(self.config, section: self.section, at: .nextBeat)
        }
    }

    /// A patch or an undo applies a config of its own: a move's that is still waiting is not needed.
    private func dropPendingApply() {
        pendingApply?.cancel()
        pendingApply = nil
    }

    /// Hands the instrument a move's recompiled config now, if one is waiting (`applyInterval`).
    public func applyPendingMove() {
        guard pendingApply != nil else { return }
        dropPendingApply()
        lastApply = .now
        try? api.apply(config, section: section, at: .nextBeat)
    }
}
