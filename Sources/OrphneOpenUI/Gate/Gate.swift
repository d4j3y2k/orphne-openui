import Foundation
import OpenUILang

// The gate: what stands between text a writer produced and what the instrument plays.
//
// Every patch goes through it, whoever wrote it: a template, the on-device model, a cloud model or a hand edit.
// It runs the six steps below in order and stops at the first step that finds a
// problem. A patch that fails changes nothing; the gate's messages are what a repair turn sends back.
//
//   1. extract     the statement lines, dropping prose and code fences
//   2. reconcile   a patch's root lists are unioned with the current ones; only `name = null` deletes
//   3. orphans     a patch statement root would not reach is an error, and each one is parsed on its own
//   4. parse       merge, then the OpenUI parser: any error, unresolved name or orphan fails
//   5. values      our own rules (`ValueRules`), with every switch both ways and every computed-with fader end to end
//   6. native      the instrument's own check of the compiled config
//
// Step 7, "did it do what was asked", needs the mark readings and comes with the writers.

/// Checks a patch, from any writer, before it reaches the instrument: six steps (`GateStep`), in order, stopping
/// at the first that finds a problem. A patch that fails changes nothing, and `GateResult.messages` are what a
/// repair turn sends back. The gate is a pure function of its inputs: create one and call `check`.
public struct Gate: Sendable {
    /// What the gate needs to know about the instrument: a snapshot, so the gate itself is a pure function and
    /// can run off the main actor.
    public struct Canvas: Sendable, Equatable {
        /// The canvas: lanes, drawn marks, loop length and tempo.
        public var description: CanvasDescription
        /// The ink targets each lane accepts, by lane name.
        public var targets: [String: [Target]]
        /// The controls that are the whole canvas's (`FreehandInstrumentAPI.canvasControls`): a fader on one of
        /// them names no lane.
        public var canvasTargets: Set<ControlTarget>

        /// A snapshot from values, for tests and for checking off the main actor.
        public init(description: CanvasDescription, targets: [String: [Target]], canvasTargets: Set<ControlTarget> = []) {
            self.description = description
            self.targets = targets
            self.canvasTargets = canvasTargets
        }

        /// Reads the snapshot from the instrument.
        @MainActor public init(api: any FreehandInstrumentAPI, section: UUID) {
            let description = api.describe(section: section)
            self.description = description
            self.targets = Dictionary(description.lanes.map { ($0.name, api.availableTargets(lane: $0.name)) },
                                      uniquingKeysWith: { first, _ in first })
            self.canvasTargets = Set(api.canvasControls(section: section).filter { $0.lane == nil }.map(\.target))
        }
    }

    /// The OpenUI Lang library programs are parsed with: Orphne's components.
    public var parser: OpenUILang.Library
    /// The numeric limits a program must stay within.
    public var limits: GateLimits

    /// A gate for Orphne's library with the standard limits, unless you pass others.
    public init(parser: OpenUILang.Library = OrphneLibrary.parser, limits: GateLimits = .standard) {
        self.parser = parser
        self.limits = limits
    }

    /// Checks a patch against the current program.
    ///
    /// - Parameters:
    ///   - reply: what the writer produced: OpenUI Lang, possibly with prose or code fences around it.
    ///   - base: the current program, or nil when `reply` is a whole program (a first program, or a preset).
    ///   - state: the performer's current `$variable` values.
    ///   - canvas: the instrument snapshot.
    ///   - validate: step 6, the instrument's own check. The default accepts everything.
    public func check(_ reply: String, base: String?, state: ProgramState = [:], canvas: Canvas,
                      validate: (FreehandConfig) -> [FreehandIssue] = { _ in [] }) -> GateResult {
        var result = GateResult(issues: [], patch: [], program: nil, config: nil, notes: [], keptInRoot: [])

        // 1. Extract.
        var patch = ProgramText.statements(in: reply)
        result.patch = patch
        result.issues = extractIssues(patch)
        if !result.passed { return result }

        // 2. Reconcile root.
        result.issues = rootIssues(patch)
        if !result.passed { return result }
        let baseStatements = base.map { ProgramText.statements(in: $0) } ?? []
        let hasBase = !baseStatements.isEmpty
        if hasBase {
            let outcome = RootReconcile.reconcile(base: baseStatements, patch: patch, rootComponent: OrphneLibrary.rootName)
            patch = outcome.patch
            result.patch = patch
            result.keptInRoot = outcome.kept
            result.notes.append(contentsOf: outcome.notes)
        }

        // 3. Orphans, before the merge can drop them.
        let patchText = ProgramText.join(patch)
        let program = hasBase ? mergeStatements(LangText(ProgramText.join(baseStatements)), LangText(patchText)).string : patchText
        result.program = program
        let merged = ProgramText.statements(in: program)
        result.issues = orphanIssues(patch: patch, base: baseStatements, merged: merged, notes: &result.notes)
        if !result.passed { return result }

        // 4. Merge and parse.
        let parsed = parser.parse(LangText(program))
        result.issues = parseIssues(parsed, statements: merged)
        if !result.passed { return result }

        // 5. Our value rules.
        let (config, issues) = valueIssues(parsed, statements: merged, state: state, canvas: canvas, notes: &result.notes)
        result.issues = issues
        if !result.passed { return result }

        // 6. The instrument's own check.
        guard let config else { return result }
        result.issues = validate(config).map {
            GateIssue(step: .native, code: "native", statement: $0.statement, message: $0.message)
        }
        if result.passed { result.config = config }
        return result
    }

    /// Checks a patch against the current program, asking the instrument directly.
    @MainActor
    public func check(_ reply: String, base: String?, state: ProgramState = [:], api: any FreehandInstrumentAPI, section: UUID) -> GateResult {
        check(reply, base: base, state: state, canvas: Canvas(api: api, section: section)) { api.validate($0, section: section) }
    }

    // MARK: 1. Extract

    private func extractIssues(_ patch: [ProgramStatement]) -> [GateIssue] {
        guard !patch.isEmpty else {
            return [GateIssue(step: .extract, code: "empty", message: "the reply holds no OpenUI Lang statements")]
        }
        var issues: [GateIssue] = []
        var counts: [String: Int] = [:]
        for statement in patch { counts[statement.name, default: 0] += 1 }
        var reported = Set<String>()
        for statement in patch {
            if !statement.isComplete {
                issues.append(GateIssue(step: .extract, code: "incomplete", statement: statement.name,
                                        message: "the statement is cut off: a string or a bracket is still open"))
            }
            if let count = counts[statement.name], count > 1, reported.insert(statement.name).inserted {
                issues.append(GateIssue(step: .extract, code: "duplicate", statement: statement.name,
                                        message: "defined \(count) times; define each name once"))
            }
            let named = ProgramText.namedArguments(in: statement.expression)
            if !named.isEmpty {
                let list = named.map { "`\($0):`" }.joined(separator: ", ")
                issues.append(GateIssue(step: .extract, code: "named-argument", statement: statement.name,
                                        message: "arguments are positional: write the values in order, without \(list)"))
            }
        }
        return issues
    }

    // MARK: 2. Root

    /// Root's lists can only be merged with the current ones when they are written out. A root built some other
    /// way would replace them, and the merge would then quietly drop whatever it no longer reaches.
    private func rootIssues(_ patch: [ProgramStatement]) -> [GateIssue] {
        guard let root = patch.last(where: { $0.name == "root" }) else { return [] }
        let shape = "`root = \(OrphneLibrary.rootName)([lanes], [inks], [slices], [reads], [controls])`"
        if root.isDeletion {
            return [GateIssue(step: .reconcileRoot, code: "root", statement: "root", message: "root cannot be deleted; to remove something, write `name = null` for it")]
        }
        if RootReconcile.lists(of: root, rootComponent: OrphneLibrary.rootName) == nil {
            return [GateIssue(step: .reconcileRoot, code: "root", statement: "root",
                              message: "write root as \(shape), with each of the five lists written out in brackets")]
        }
        return []
    }

    // MARK: 3. Orphans

    private func orphanIssues(patch: [ProgramStatement], base: [ProgramStatement], merged: [ProgramStatement],
                              notes: inout [String]) -> [GateIssue] {
        var issues: [GateIssue] = []
        let written = patch.filter { !$0.isState && !$0.isDeletion }

        // `mergeStatements` drops what root cannot reach. A patch statement that would go that way is almost always
        // a new reading or control the writer forgot to list in root.
        let baseNames = Set(base.map(\.name))
        if !base.isEmpty {
            let kept = Set(merged.map(\.name))
            for statement in written where !kept.contains(statement.name) {
                issues.append(GateIssue(
                    step: .orphans, code: "unreachable", statement: statement.name,
                    message: "nothing reachable from root uses it, so the merge would drop it. If it is a new reading or control, re-declare root with it in Patch's list"))
            }
            for statement in patch where statement.isDeletion && !baseNames.contains(statement.name) {
                notes.append("\(statement.name) = null deletes nothing: the program has no \(statement.name)")
            }
        }

        // The parser never evaluates a statement root cannot reach, so a bad type or enum value there goes unseen.
        // Parse every patch statement in a program whose root reaches all of them. Only unresolved names are
        // ignored here: step 4 reports those against the real root.
        let names = written.map(\.name).filter { $0 != "root" }
        if !names.isEmpty {
            var overlay: [String: ProgramStatement] = [:]
            var order: [String] = []
            for statement in base + patch where statement.name != "root" {
                if overlay[statement.name] == nil { order.append(statement.name) }
                overlay[statement.name] = statement
            }
            let deleted = Set(patch.filter(\.isDeletion).map(\.name))
            let probe = order.filter { !deleted.contains($0) }.compactMap { overlay[$0]?.text }
                + ["root = [\(names.joined(separator: ", "))]"]
            let parsed = parser.parse(LangText(probe.joined(separator: "\n")))
            let own = Set(names)
            // A name nothing defines leaves a hole the parser reports as a missing argument. Say what is wrong.
            let undefined = Self.undefinedNames(parsed.meta.unresolved, in: written.filter { $0.name != "root" }, step: .orphans)
            issues.append(contentsOf: undefined.issues)
            for error in parsed.meta.errors where error.code != .noRoot {
                guard let statement = error.statementId, own.contains(statement) else { continue }
                if error.code == .nullRequired, undefined.statements.contains(statement) { continue }
                issues.append(GateIssue(step: .orphans, code: error.code.rawValue, statement: statement, path: error.path, message: error.message))
            }
        }
        return issues
    }

    /// One issue for each use of a name no statement defines, and the statements that use one.
    private static func undefinedNames(_ unresolved: [String], in statements: [ProgramStatement], step: GateStep)
    -> (issues: [GateIssue], statements: Set<String>) {
        guard !unresolved.isEmpty else { return ([], []) }
        var issues: [GateIssue] = []
        var users = Set<String>()
        var found = Set<String>()
        for statement in statements where !statement.isState {
            for name in ProgramText.references(in: statement.expression).statements where unresolved.contains(name) {
                issues.append(GateIssue(step: step, code: "unresolved", statement: statement.name,
                                        message: "`\(name)` is not defined: no statement has that name"))
                users.insert(statement.name)
                found.insert(name)
            }
        }
        for name in unresolved where !found.contains(name) {
            issues.append(GateIssue(step: step, code: "unresolved", message: "`\(name)` is used but not defined anywhere"))
        }
        return (issues, users)
    }

    // MARK: 4. Parse

    private func parseIssues(_ parsed: ParseResult, statements: [ProgramStatement]) -> [GateIssue] {
        let undefined = Self.undefinedNames(parsed.meta.unresolved, in: statements, step: .parse)
        var issues = undefined.issues
        for error in parsed.meta.errors {
            if error.code == .nullRequired, let statement = error.statementId, undefined.statements.contains(statement) { continue }
            issues.append(GateIssue(step: .parse, code: error.code.rawValue, statement: error.statementId, path: error.path, message: error.message))
        }
        if parsed.meta.incomplete {
            issues.append(GateIssue(step: .parse, code: "incomplete", message: "the program is cut off"))
        }
        if let root = parsed.root {
            if root.typeName != OrphneLibrary.rootName {
                issues.append(GateIssue(step: .parse, code: "root", statement: "root",
                                        message: "root must be a \(OrphneLibrary.rootName), not \(root.typeName)"))
            }
        } else if !parsed.meta.errors.contains(where: { $0.code == .noRoot || $0.statementId == "root" }) {
            issues.append(GateIssue(step: .parse, code: "root", message: "there is no `root = \(OrphneLibrary.rootName)(...)` statement"))
        }
        for name in parsed.meta.orphaned {
            issues.append(GateIssue(step: .parse, code: "unreachable", statement: name, message: "nothing reachable from root uses it"))
        }
        for query in parsed.queryStatements {
            issues.append(GateIssue(step: .parse, code: "tools", statement: query.statementId, message: "a patch has no Query: there are no tools"))
        }
        for mutation in parsed.mutationStatements {
            issues.append(GateIssue(step: .parse, code: "tools", statement: mutation.statementId, message: "a patch has no Mutation: there are no tools"))
        }
        return issues
    }

    // MARK: 5. Values

    private func valueIssues(_ parsed: ParseResult, statements: [ProgramStatement], state: ProgramState, canvas: Canvas,
                             notes: inout [String]) -> (FreehandConfig?, [GateIssue]) {
        var issues: [GateIssue] = []
        func add(_ code: String, _ statement: String?, _ message: String) {
            issues.append(GateIssue(step: .values, code: code, statement: statement, message: message))
        }
        if parsed.meta.statementCount > limits.maxStatements {
            add("cap", nil, "\(parsed.meta.statementCount) statements; at most \(limits.maxStatements)")
        }

        // Each $variable is declared once, with a literal.
        var declared: [String: ProgramState.Value] = [:]
        for statement in statements where statement.isState {
            if let literal = Self.literal(statement.expression) {
                declared[statement.name] = literal
            } else {
                add("state", statement.name, "a $variable is declared with a plain number, or true or false; got `\(statement.expression)`")
            }
        }
        for name in parsed.stateDeclarations.keys where !statements.contains(where: { $0.name == name }) {
            add("state", name, "it is used but never declared; add `\(name) = <its starting value>`")
        }
        if !issues.isEmpty { return (nil, issues) }

        // The values the program is evaluated with: each declared default, or the performer's value when it
        // has one of the same type. A value left over from an older program is ignored.
        var values = declared
        for (name, value) in state.values {
            switch (declared[name], value) {
            case (.number?, .number), (.bool?, .bool): values[name] = value
            default: break
            }
        }

        var seen = Set<String>()
        var seenPlaces = Set<String>()
        var bindings: [BindingUse] = []
        let followers = Self.followers(in: statements)
        /// Compiles the program with one set of values and collects what is wrong with the result. `suffix` says
        /// which position of a control shows the problem, when it is not the live one.
        func evaluate(_ evaluated: [String: ProgramState.Value], suffix: String) -> FreehandConfig? {
            let compiled = compile(parsed, values: evaluated)
            var found = compiled.runtime.map {
                GateIssue(step: .values, code: $0.code.rawValue, statement: $0.statementId, path: $0.path, message: $0.message)
            }
            if let program = compiled.program {
                // A variable of the wrong type is reported once, below, against the variable.
                found += program.issues.filter { !$0.isVariable }.map {
                    GateIssue(step: .values, code: "type-mismatch", statement: $0.statement, path: $0.path,
                              message: "\($0.path.map { "field \"\($0)\" " } ?? "")\($0.message)")
                }
                // Value rules only mean something for a tree that fits the library.
                if program.issues.isEmpty { found += ValueRules.check(program.config, canvas: canvas, limits: limits, followers: followers) }
                for use in program.bindings where !bindings.contains(use) { bindings.append(use) }
            } else {
                found.append(GateIssue(step: .values, code: "root", message: "root does not evaluate to a component"))
            }
            // One problem shows up again at every position that has it: report it where it was first seen.
            var places: [String] = []
            for issue in found where seen.insert(issue.description).inserted {
                let place = "\(issue.statement ?? "")|\(issue.path ?? "")|\(issue.code)"
                places.append(place)
                if seenPlaces.contains(place) { continue }
                var issue = issue
                issue.message += suffix
                issues.append(issue)
            }
            seenPlaces.formUnion(places)
            return compiled.program?.config
        }

        // Every switch a statement computes with, both ways, so a ternary cannot hide a bad value on the branch
        // that is not showing. A switch that is only bound to its Toggle changes nothing else in either
        // position, so its other position is not tried.
        let computed = Set(statements.filter { !$0.isState }.flatMap { ProgramText.computedVariables(in: $0.expression) })
        let switches = statements.filter(\.isState).map(\.name).filter {
            if case .bool? = declared[$0] { computed.contains($0) } else { false }
        }
        var liveConfig: FreehandConfig? = nil
        for (index, flips) in Self.combinations(of: switches, current: values).enumerated() {
            var evaluated = values
            for (name, on) in flips { evaluated[name] = .bool(on) }
            let differing = flips.filter { values[$0.name] != .bool($0.on) }
            let suffix = differing.isEmpty ? "" : " (with \(differing.map { "\($0.name) = \($0.on)" }.joined(separator: ", ")))"
            let config = evaluate(evaluated, suffix: suffix)
            if index == 0 { liveConfig = config }
        }

        // A variable no control is bound to is held by the first fader that computes from it alone (`holds`):
        // that fader's hand moves it, 0 to 1, and it is swept like any other.
        for (statement, variable) in Self.holds(in: statements, declared: declared, bindings: bindings).sorted(by: { $0.key < $1.key }) {
            bindings.append(BindingUse(variable: variable, statement: statement, argument: "value", range: Self.heldTravel, integral: false))
        }

        // Every number other statements compute with, across its control's travel. `1 - $build` is one fader
        // driving a second thing: it has to hold at both ends, and at a point between them (which is where a
        // computed whole number, such as a stutter rate, shows that it was not rounded).
        for name in statements.filter(\.isState).map(\.name) where computed.contains(name) {
            guard case .number(let live)? = values[name] else { continue }
            for point in Self.sweepPoints(of: name, in: bindings) where point != live {
                var evaluated = values
                evaluated[name] = .number(point)
                _ = evaluate(evaluated, suffix: " (with \(name) = \(format(point)))")
            }
        }

        // A declared starting value sits within the range of whatever it is bound to.
        for use in bindings {
            guard let value = declared[use.variable] else { continue }
            let place = "\(use.statement)'s \(use.argument)"
            switch (value, use.range) {
            case (.number(let n), let range?):
                if !range.contains(n) {
                    add("state", use.variable, "\(use.variable) = \(format(n)) is outside \(format(range.lowerBound))-\(format(range.upperBound)), the range of \(place)")
                } else if use.integral, n != n.rounded() {
                    add("state", use.variable, "\(use.variable) = \(format(n)) must be a whole number for \(place)")
                }
            case (.bool, nil):
                break
            case (.bool, _?):
                add("state", use.variable, "\(use.variable) is true/false but \(place) takes a number")
            case (.number, nil):
                add("state", use.variable, "\(use.variable) is a number but \(place) takes true or false")
            }
        }
        // A variable nothing reads is harmless, and after a deletion it is expected: say so, and leave it.
        let read = Set(statements.filter { !$0.isState }.flatMap { ProgramText.references(in: $0.expression).variables })
        for name in statements.filter(\.isState).map(\.name) where !read.contains(name) {
            notes.append("\(name) is declared but nothing uses it")
        }
        return (liveConfig, issues)
    }

    private struct Compiled {
        var program: CompiledProgram?
        var runtime: [OpenUIError]
    }

    // MARK: A control moves

    /// A program that has passed the gate, parsed once and kept, so that it can be evaluated again with other
    /// values while the performer drags a control. The text does not change during a drag: only the values do.
    public struct Live {
        /// The program's text.
        public let program: String
        /// The variables other statements compute with (`1 - 0.8 * $build`): moving one changes more than the
        /// places it is bound to.
        public let computed: Set<String>
        /// The faders that hold a variable through what they compute with it (`Gate.holds`), by statement.
        public let holds: [String: String]
        let parsed: ParseResult
        let declared: [String: ProgramState.Value]
        let canvas: Canvas
        let followers: Set<String>
    }

    /// The statements that compute with a `$variable`: see `ValueRules.check`.
    static func followers(in statements: [ProgramStatement]) -> Set<String> {
        Set(statements.filter { !$0.isState && !ProgramText.computedVariables(in: $0.expression).isEmpty }.map(\.name))
    }

    /// How far the hand moves a variable it holds through a fader's expression: it is an amount, none to all.
    public static let heldTravel: ClosedRange<Double> = 0...1

    /// The faders that hold a `$variable` through what they compute with it, by statement.
    ///
    /// `Fader("Underwater", "lpf", 1 - 0.4 * $underwater)` drives the filter down as its variable goes up. When no
    /// control is bound to `$underwater` itself, nothing could move it, so this fader does: the hand sets the
    /// variable (0 to 1) and the filter gets what the expression makes of it. That is how a word's own fader
    /// can mean "more of the word" on a target that has to fall. It is the first Fader statement computing from
    /// that variable alone; any other is a follower, as before, and so is every fader whose variable some
    /// control is bound to.
    static func holds(in statements: [ProgramStatement], declared: [String: ProgramState.Value], bindings: [BindingUse]) -> [String: String] {
        let bound = Set(bindings.map(\.variable))
        var out: [String: String] = [:]
        var held = Set<String>()
        for statement in statements where !statement.isState {
            guard let arguments = ProgramText.arguments(of: statement.expression, callee: "Fader"), arguments.count >= 3 else { continue }
            let read = Set(ProgramText.references(in: arguments[2]).variables)
            guard read.count == 1, let variable = read.first, Set(ProgramText.references(in: statement.expression).variables) == read,
                  !bound.contains(variable), !held.contains(variable), case .number? = declared[variable] else { continue }
            out[statement.name] = variable
            held.insert(variable)
        }
        return out
    }

    /// Parses `program`, which is live and so has passed every step of `check`, for `config(of:state:)`.
    public func live(_ program: String, canvas: Canvas) -> Live {
        let statements = ProgramText.statements(in: program)
        var declared: [String: ProgramState.Value] = [:]
        for statement in statements where statement.isState {
            if let literal = Self.literal(statement.expression) { declared[statement.name] = literal }
        }
        let computed = Set(statements.filter { !$0.isState }.flatMap { ProgramText.computedVariables(in: $0.expression) })
        let parsed = parser.parse(LangText(program))
        let holds = Self.holds(in: statements, declared: declared, bindings: compile(parsed, values: declared).program?.bindings ?? [])
        return Live(program: program, computed: computed, holds: holds, parsed: parsed, declared: declared, canvas: canvas,
                    followers: Self.followers(in: statements))
    }

    /// The config the program compiles to with these values: one evaluation of the kept parse, and our value
    /// rules on the result. It parses nothing, sweeps nothing and does not ask the instrument, all of which
    /// `check` did when the program went live. Nil when the result does not hold: the caller then runs `check`,
    /// which says why.
    public func config(of live: Live, state: ProgramState) -> FreehandConfig? {
        var values = live.declared
        for (name, value) in state.values {
            switch (live.declared[name], value) {
            case (.number?, .number), (.bool?, .bool): values[name] = value
            default: break
            }
        }
        let compiled = compile(live.parsed, values: values)
        guard compiled.runtime.isEmpty, let program = compiled.program, program.issues.isEmpty,
              ValueRules.check(program.config, canvas: live.canvas, limits: limits, followers: live.followers).isEmpty else { return nil }
        return program.config
    }

    private func compile(_ parsed: ParseResult, values: [String: ProgramState.Value]) -> Compiled {
        var store = Store()
        store.initialize(defaults: parsed.stateDeclarations, persisted: Self.object(values))
        let errors = ErrorSink()
        let context = EvaluationContext(state: store.snapshot, reportError: { errors.append($0) })
        guard let root = parsed.evaluateRoot(context) else { return Compiled(program: nil, runtime: errors.all) }
        return Compiled(program: ProgramCompiler.compile(root: root, state: store.snapshot), runtime: errors.all)
    }

    /// The switch positions to evaluate: the live ones first, then every other combination (up to four
    /// switches), or beyond that each switch flipped on its own plus all on and all off.
    static func combinations(of switches: [String], current: [String: ProgramState.Value]) -> [[(name: String, on: Bool)]] {
        func isOn(_ name: String) -> Bool { if case .bool(true)? = current[name] { true } else { false } }
        let live = switches.map { (name: $0, on: isOn($0)) }
        guard !switches.isEmpty else { return [live] }
        var out = [live]
        if switches.count <= 4 {
            for mask in 0..<(1 << switches.count) {
                let combo = switches.enumerated().map { (name: $0.element, on: mask & (1 << $0.offset) != 0) }
                if !combo.elementsEqual(live, by: { $0 == $1 }) { out.append(combo) }
            }
        } else {
            for flipped in switches { out.append(live.map { (name: $0.name, on: $0.name == flipped ? !$0.on : $0.on) }) }
            out.append(switches.map { (name: $0, on: true) })
            out.append(switches.map { (name: $0, on: false) })
        }
        return out
    }

    /// Where a number variable is tried besides its live value: both ends of the range of the controls it is
    /// bound to, and one point between. A variable no control moves never changes, so it has no points.
    static func sweepPoints(of variable: String, in bindings: [BindingUse]) -> [Double] {
        let uses = bindings.filter { $0.variable == variable && $0.range != nil }
        guard let low = uses.compactMap(\.range?.lowerBound).min(), let high = uses.compactMap(\.range?.upperBound).max(), low < high else { return [] }
        var between = low + (high - low) * 0.37
        if uses.contains(where: \.integral) { between = between.rounded() }
        return between == low || between == high ? [low, high] : [low, high, between]
    }

    /// A plain number, `true` or `false`; nil for anything else.
    static func literal(_ expression: String) -> ProgramState.Value? {
        if expression == "true" { return .bool(true) }
        if expression == "false" { return .bool(false) }
        guard !expression.isEmpty, expression.allSatisfy({ $0.isASCII && ($0.isNumber || "+-.eE".contains($0)) }),
              let number = Double(expression), number.isFinite else { return nil }
        return .number(number)
    }

    static func object(_ values: [String: ProgramState.Value]) -> PropObject {
        PropObject(values.sorted { $0.key < $1.key }.map { name, value in
            switch value {
            case .number(let n): (name, PropValue.number(n))
            case .bool(let b): (name, PropValue.bool(b))
            }
        })
    }
}

/// Collects the runtime errors of one evaluation. The evaluator calls it synchronously on the caller's thread.
private final class ErrorSink: @unchecked Sendable {
    private let lock = NSLock()
    private var errors: [OpenUIError] = []

    func append(_ error: OpenUIError) {
        lock.lock()
        errors.append(error)
        lock.unlock()
    }

    var all: [OpenUIError] {
        lock.lock()
        defer { lock.unlock() }
        return errors
    }
}
