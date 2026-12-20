import Foundation

// The live code view's model: what the card shows, as a pure function of the pipeline's events. No SwiftUI
// here, so a recorded event stream can be replayed and compared in a test, row by row.

/// What the live code view shows: a header and one row per statement of the patch in flight, built only from
/// `PipelineEvent`s. Apply each event as it arrives (`apply(_:)`), or rebuild the view from a recording
/// (`replay(_:)`).
public struct CodeViewState: Sendable, Equatable {
    /// One statement on the card.
    public struct Row: Sendable, Equatable, Identifiable {
        /// How far the statement has got, from being written to passing the gate.
        public enum Status: String, Sendable, Equatable {
            /// Still being written: grey, with a caret.
            case writing
            /// Whole and well-formed by itself: `·`. Not ✓ yet; the patch is checked as one piece.
            case parsed
            /// The patch passed the gate: `✓`.
            case passed
            /// Rejected: `✗`, with the reasons below.
            case failed
            /// A rejected line a repair replaced, or a patch that was not used: thin and struck through.
            case ghost

            /// The mark shown before the statement.
            public var glyph: String {
                switch self {
                case .writing: "▌"
                case .parsed: "·"
                case .passed: "✓"
                case .failed: "✗"
                case .ghost: " "
                }
            }
        }

        /// How the statement differs from the program it was written against.
        public enum Change: String, Sendable, Equatable {
            /// A new statement, a replaced one, a deleted one (`name = null`), or one as it was.
            case added, changed, removed, unchanged

            /// The diff mark shown in the gutter.
            public var gutter: String {
                switch self {
                case .added: "+"
                case .changed: "~"
                case .removed: "−"
                case .unchanged: " "
                }
            }
        }

        /// Unique among the rows on the card.
        public var id: String
        /// The statement's name (`r7`, `root`, `$roll`).
        public var name: String
        /// The statement as shown. Root is shortened to the lists that changed.
        public var text: String
        /// How far the statement has got.
        public var status: Status
        /// How it differs from the program it was written against.
        public var change: Change
        /// Who wrote it.
        public var author: PatchAuthor
        /// The gate's reasons, in the words a repair turn sends.
        public var reasons: [String] = []
        /// For a replaced statement, the line it replaces.
        public var before: String?
        /// Small tags: `kept` on a root that kept items the writer left out.
        public var tags: [String] = []
        /// For a `$variable`: the performer's live value, `▸ 5 (you)`. For a statement that reads one: what its
        /// argument comes to now, `▸ ×4` or `▸ 0.20`.
        public var annotation: String?
        /// True while the performer holds the control this row's value comes from (`CodeViewState.following`).
        public var isFollowing = false
    }

    /// The control the performer has hold of: its variable, and the statements that read it.
    public struct Following: Sendable, Equatable {
        /// The `$variable` the control moves.
        public var variable: String
        /// The variable's declaration and every statement that reads it, as they stand in the program.
        public var statements: [String]
    }

    /// Where the patch in flight is: the status at the end of the header.
    public enum Phase: Sendable, Equatable {
        /// Nothing in flight.
        case idle
        /// A writer is producing the patch.
        case writing
        /// The patch is whole and the gate is checking it.
        case checking
        /// The patch passed and is version `version` of the program, sounding from `moment`.
        case applied(version: Int, moment: ApplyMoment)
        /// The program came back with the song: live as it was saved.
        case restored
        /// The gate rejected the patch. A repair may follow.
        case notApplied
        /// The writer is on its repair attempt with this number.
        case repairing(Int)
        /// The cloud writer's patch was not used and the on-device reading stays. `reason` is "offline" when the
        /// network is down.
        case usedOnDevice(reason: String)
        /// The patch passed but changes more than a refinement may, so it waits for the performer.
        case held(reason: String)
        /// Nothing was applied for this mark (`PipelineEvent.rejected`): the program that was playing stays.
        case keptOld(reason: String)
        /// The reply came too late to use: its reading was undone or erased, or the program changed meanwhile.
        case dropped(reason: String)
        /// The performer is moving a control, and `count` statements take their values from it. No writer runs.
        case following(variable: String, count: Int)

        /// The status as the header shows it, such as `✓ live · next bar`.
        public var label: String {
            switch self {
            case .idle: ""
            case .writing: "writing…"
            case .checking: "checking"
            case .applied(_, let moment):
                switch moment {
                case .nextBeat: "✓ live · next beat"
                case .nextBar: "✓ live · next bar"
                case .nextLoopTop: "✓ live · loop top"
                }
            case .restored: "✓ live"
            case .notApplied: "✗ not applied"
            case .repairing(let n): "↻ repair \(n)…"
            case .usedOnDevice(let reason): reason == "offline" ? "offline · on-iPad reading" : "used the on-iPad reading"
            case .held: "held · a bigger change"
            case .keptOld: "kept the old program"
            case .dropped: "arrived late, not used"
            case .following(_, let count):
                count == 0 ? "you · no model call" : "you · \(count) \(count == 1 ? "line follows" : "lines follow") · no model call"
            }
        }
    }

    /// The header: `zigzag · hat · beats 7–8`.
    public private(set) var title = ""
    /// Who is writing, or wrote, the patch in flight.
    public private(set) var author: PatchAuthor?
    /// Where the patch in flight is.
    public private(set) var phase: Phase = .idle
    /// The rows, top to bottom.
    public var rows: [Row] { ghosts.isEmpty ? merged : merged + ghosts }
    /// A reason that belongs to the whole patch, not to one statement.
    public private(set) var notes: [String] = []
    /// The performer's live values, by variable.
    public private(set) var liveValues: [String: ProgramState.Value] = [:]
    /// The control the performer has hold of, from the first move until the next patch or undo. Its rows show
    /// what they come to as it moves; their text stays as written.
    public private(set) var following: Following?

    /// The header line: title, author and status.
    public var header: String {
        [title, author?.label, phase.label].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private enum Output: Sendable { case rate, start, end }
    private var outputs: [String: Output] = [:]
    private var mark: String?
    private var base: [ProgramStatement] = []
    /// Rows of patches already applied for this mark.
    private var settled: [Row] = []
    /// Rows of the patch in flight.
    private var pending: [Row] = []
    private var ghosts: [Row] = []
    private var buffer = ""
    private var completed = 0
    private var serial = 0

    /// An empty view: no rows, nothing in flight.
    public init() {}

    /// The state after a whole stream of events.
    public static func replay(_ events: [PipelineEvent]) -> CodeViewState {
        var state = CodeViewState()
        for event in events { state.apply(event) }
        return state
    }

    private var merged: [Row] {
        var out = settled
        for row in pending {
            if let index = out.firstIndex(where: { $0.name == row.name }) {
                out[index] = row
            } else {
                out.append(row)
            }
        }
        return out.map(annotated)
    }

    private func annotated(_ row: Row) -> Row {
        var row = row
        if let following, row.change != .removed, row.status != .ghost {
            row.isFollowing = row.name == following.variable || following.statements.contains(row.name)
        }
        guard row.name.hasPrefix("$"), let value = liveValues[row.name] else { return row }
        switch value {
        case .number(let n): row.annotation = "▸ \(format(n.rounded(toPlaces: 2))) (you)"
        case .bool(let b): row.annotation = "▸ \(b ? "on" : "off") (you)"
        }
        return row
    }

    /// Find the computed arguments once per patch. Slider ticks only read values
    /// the compiler has already produced for playback.
    private mutating func findOutputs() {
        outputs = [:]
        for row in settled where row.text.contains("$") && row.change != .removed {
            guard let expression = ProgramText.statements(in: row.text).first?.expression,
                  !ProgramText.computedVariables(in: expression).isEmpty else { continue }
            if let ramp = ProgramText.arguments(of: expression, callee: "Ramp"), ramp.count == 8 {
                outputs[row.name] = ProgramText.computedVariables(in: ramp[6]).isEmpty ? .end : .start
            } else if ProgramText.arguments(of: expression, callee: "Stutter") != nil {
                outputs[row.name] = .rate
            }
        }
    }

    /// Record these annotations alongside the fader move so replay needs no compiler.
    ///
    /// Computed arguments always have one. While the performer holds a control, the places its variable is only
    /// bound to have one too (the fader itself, a roll's own rate), so every statement that reads it shows a value.
    public func evaluations(in config: FreehandConfig) -> PipelineEvent? {
        let bound = Set(following?.statements ?? [])
        guard !outputs.isEmpty || !bound.isEmpty else { return nil }
        var values: [String: String] = [:]
        func amount(_ n: Double) -> String { "▸ " + String(format: "%.2f", n) }
        for op in config.ops {
            if let output = outputs[op.id] {
                switch (output, op.action) {
                case (.rate, .stutter(let n)): values[op.id] = "▸ ×\(n)"
                case (.start, .ramp(_, let n, _)), (.end, .ramp(_, _, let n)): values[op.id] = amount(n)
                default: break
                }
            } else if bound.contains(op.id), op.variable == following?.variable {
                switch op.action {
                case .stutter(let n): values[op.id] = "▸ ×\(n)"
                case .accent(let n), .feel(_, let n): values[op.id] = amount(n)
                default: break
                }
            }
        }
        // A control's line is its own statement, or its panel's when it is written inside the panel.
        for control in config.controls where bound.contains(control.statement) {
            switch control.kind {
            case .fader(let target, _):
                if control.variable == following?.variable || (control.variable == nil && control.id == control.statement) {
                    // The held fader itself, or one that follows it.
                    values[control.statement] = amount(control.value)
                } else if control.id == control.statement, values[control.statement] == nil {
                    // A fader the held switch points somewhere else (`$deep ? "tail" : "room"`).
                    values[control.statement] = "▸ \(target.rawValue)"
                }
            case .toggle:
                if control.variable == following?.variable { values[control.statement] = control.value >= 0.5 ? "▸ on" : "▸ off" }
            }
        }
        return values.isEmpty ? nil : .evaluated(values)
    }

    /// The event that makes the card follow a control the performer took hold of, or nil when it follows that
    /// variable already.
    public func follow(_ variable: String, in program: String) -> PipelineEvent? {
        guard following?.variable != variable else { return nil }
        return .following(variable: variable, statements: ProgramText.dependents(of: variable, in: program).map(\.text))
    }

    /// Updates the view with the next event from the pipeline, or from a recording.
    public mutating func apply(_ event: PipelineEvent) {
        switch event {
        case .patchStarted(let mark, let title, let author, let base):
            if mark == nil || mark != self.mark {
                settled = []
                outputs = [:]
                ghosts = []
            }
            self.mark = mark
            self.title = title
            self.author = author
            self.base = ProgramText.statements(in: base)
            following = nil
            pending = []
            notes = []
            buffer = ""
            completed = 0
            phase = .writing

        case .chunk(let text):
            buffer += text
            pending.removeAll { $0.status == .writing }
            let statements = ProgramText.statements(in: buffer)
            if statements.count > completed, let tail = statements.last {
                pending.append(row(for: tail, status: .writing))
            }

        case .statementComplete(let name, let text, let issues):
            completed += 1
            pending.removeAll { $0.status == .writing }
            let statement = ProgramText.statements(in: text).first ?? ProgramStatement(name: name, expression: "")
            var row = row(for: statement, status: issues.isEmpty ? .parsed : .failed)
            row.reasons = issues.map(\.message)
            if let index = pending.firstIndex(where: { $0.name == name }) {
                // A repair's line replaces the one it fixes; the rejected line stays as a ghost with its reason.
                var old = pending[index]
                if old.status == .failed {
                    old.status = .ghost
                    old.id = nextID(name)
                    ghosts.append(old)
                }
                pending[index] = row
            } else {
                pending.append(row)
            }

        case .gateResult(let passed, let issues, let kept):
            pending.removeAll { $0.status == .writing }
            notes = issues.filter { $0.statement == nil }.map(\.message)
            for index in pending.indices {
                let own = issues.filter { $0.statement == pending[index].name }
                if passed {
                    pending[index].status = .passed
                } else if !own.isEmpty {
                    pending[index].status = .failed
                    pending[index].reasons = own.map(\.message)
                } else if pending[index].status == .failed, pending[index].reasons.isEmpty == false {
                    // Keep a statement-level ✗ the stream already showed.
                } else {
                    pending[index].status = .parsed
                }
                // A template leaves root's other lists empty on purpose; the tag is for a model's root.
                if pending[index].name == "root", !kept.isEmpty, case .model? = author, !pending[index].tags.contains("kept") {
                    pending[index].tags.append("kept")
                }
            }
            phase = passed ? .checking : .notApplied

        case .repairStarted(let n):
            phase = .repairing(n)
            buffer = ""
            completed = 0

        case .applied(let version, let moment):
            settled = merged.map {
                var row = $0
                if row.status == .parsed { row.status = .passed }
                return row
            }
            pending = []
            findOutputs()
            phase = .applied(version: version, moment: moment)

        case .fallback(let reason):
            discardPending()
            phase = .usedOnDevice(reason: reason)

        case .held(let reason):
            discardPending()
            phase = .held(reason: reason)

        case .rejected(let reason):
            if settled.isEmpty {
                // Nothing was applied for this mark: the rejected rows stay, red, as the whole story.
                pending.removeAll { $0.status == .writing }
            } else {
                discardPending()
            }
            phase = .keptOld(reason: reason)

        case .dropped(let reason):
            discardPending()
            phase = .dropped(reason: reason)

        case .undone(let version, let statements, let state):
            self = CodeViewState()
            title = "undo · v\(version)"
            liveValues = state.values
            for line in statements {
                guard let statement = ProgramText.statements(in: line).first else { continue }
                var restored = row(for: statement, status: .passed)
                restored.change = .unchanged
                settled.append(restored)
            }
            findOutputs()

        case .restored(let statements, let state):
            self = CodeViewState()
            title = "saved with the song"
            liveValues = state.values
            for line in statements {
                guard let statement = ProgramText.statements(in: line).first else { continue }
                var restored = row(for: statement, status: .passed)
                restored.change = .unchanged
                settled.append(restored)
            }
            findOutputs()
            phase = .restored

        case .evaluated(let values):
            for index in settled.indices {
                if let annotation = values[settled[index].name] { settled[index].annotation = annotation }
            }

        case .controlMoved(let variable, let value):
            liveValues[variable] = value

        case .following(let variable, let statements):
            let lines = statements.compactMap { ProgramText.statements(in: $0).first }
            let shown = Set(settled.filter { $0.change != .removed }.map(\.name))
            // A patch still being written keeps the card. Otherwise, when the card is showing some other mark's
            // lines, it turns to this control's: the declaration, then every statement that reads it.
            if pending.isEmpty, !Set(lines.map(\.name)).isSubset(of: shown) {
                mark = nil
                title = variable
                author = nil
                base = lines
                ghosts = []
                notes = []
                settled = lines.map { row(for: $0, status: .passed) }
                findOutputs()
            }
            following = Following(variable: variable, statements: lines.filter { !$0.isState }.map(\.name))
            if pending.isEmpty { phase = .following(variable: variable, count: lines.filter { !$0.isState }.count) }
        }
    }

    /// The patch in flight is not used: its rows become ghosts below the rows that are live.
    private mutating func discardPending() {
        for var row in pending where row.status != .writing {
            row.status = .ghost
            row.id = nextID(row.name)
            ghosts.append(row)
        }
        pending = []
    }

    private mutating func nextID(_ name: String) -> String {
        serial += 1
        return "\(name)#\(serial)"
    }

    private func row(for statement: ProgramStatement, status: Row.Status) -> Row {
        let old = base.last { $0.name == statement.name }
        let author = author ?? .hand
        if statement.isDeletion {
            return Row(id: statement.name, name: statement.name, text: old?.text ?? statement.text, status: status, change: .removed, author: author)
        }
        var row = Row(id: statement.name, name: statement.name, text: statement.text, status: status,
                      change: old == nil ? .added : (old?.expression == statement.expression ? .unchanged : .changed), author: author)
        if row.change == .changed { row.before = old?.text }
        if statement.name == "root", status != .writing {
            row.text = Self.rootSummary(statement, base: old)
            // A patch's root that only adds to the lists is not a rewrite of root.
            if old != nil { row.change = .changed }
        }
        return row
    }

    static let rootLabels = ["lanes", "inks", "slices", "reads", "controls"]

    /// Root, shortened to the lists the patch adds to: `root = Patch(… reads: [+r7] …)`. The labels are the
    /// view's; OpenUI Lang arguments are positional.
    static func rootSummary(_ root: ProgramStatement, base: ProgramStatement?) -> String {
        guard let lists = RootReconcile.lists(of: root, rootComponent: OrphneLibrary.rootName) else { return root.text }
        let old = base.flatMap { RootReconcile.lists(of: $0, rootComponent: OrphneLibrary.rootName) }
        guard let old else { return root.text }
        var parts: [String] = []
        for (index, items) in lists.enumerated() where index < rootLabels.count {
            let before = index < old.count ? Set(old[index]) : []
            let added = items.filter { !before.contains($0) }
            if !added.isEmpty { parts.append("\(rootLabels[index]): [\(added.map { "+\($0)" }.joined(separator: ", "))]") }
        }
        return parts.isEmpty ? "root = \(OrphneLibrary.rootName)(…)" : "root = \(OrphneLibrary.rootName)(… \(parts.joined(separator: " … ")) …)"
    }
}
