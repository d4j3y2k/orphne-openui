import OpenUILang

// The compiler: an evaluated program tree -> a `FreehandConfig`.
//
// It reads the tree the headless runtime evaluates (`ParseResult.evaluateRoot`), not what a rendered view
// published. So a candidate program can be compiled offscreen and compared with the live one before anything is
// shown, and the sound never depends on a view.
//
// The OpenUI parser has already checked argument counts, types and enum values for everything it could see when
// it parsed. It cannot see what a runtime expression will produce: `Ink("cyan", $dub ? "delay" : "bogus", 0, 1)`
// parses, and evaluates to an ink with the target "bogus". So the compiler checks every value again as it reads it.

/// A value in the tree that does not fit the library.
public struct CompileIssue: Sendable, Equatable {
    /// The statement the value is in.
    public var statement: String?
    /// The argument, as a path (`/target`).
    public var path: String?
    /// What is wrong, in a sentence.
    public var message: String
    /// True when the problem is the `$variable` bound to the argument (it holds no value of the right type),
    /// not the argument itself.
    public var isVariable = false
}

/// One place a `$variable` is bound to a two-way argument, and the values that argument accepts.
public struct BindingUse: Sendable, Equatable {
    /// The bound `$variable`.
    public var variable: String
    /// The statement that binds it.
    public var statement: String
    /// The argument it is bound to: `rate`, `amount`, a fader's `value` or a switch's `on`.
    public var argument: String
    /// The accepted range; nil for a switch.
    public var range: ClosedRange<Double>?
    /// The argument takes whole numbers only.
    public var integral: Bool
    /// True for a switch: the argument takes a Boolean.
    public var isSwitch: Bool { range == nil }
}

/// What `ProgramCompiler.compile(root:state:)` makes of a program: the config, the bindings, and any issues.
public struct CompiledProgram: Sendable, Equatable {
    /// The program as plain values for the instrument.
    public var config: FreehandConfig
    /// Every `$variable` a control or a reading is bound to.
    public var bindings: [BindingUse]
    /// Empty when the tree fits the library.
    public var issues: [CompileIssue]
}

/// Compiles an evaluated program tree into a `FreehandConfig`. It checks every value again as it reads it,
/// because a runtime expression can produce what the parser could not see (`$dub ? "delay" : "bogus"`).
public enum ProgramCompiler {
    /// Compiles an evaluated `Patch` tree.
    ///
    /// - Parameters:
    ///   - root: the tree from `ParseResult.evaluateRoot`.
    ///   - state: the `$variable` values the tree was evaluated with. A bound argument takes its value from here,
    ///     held within the argument's range: the performer moves these, so they are never an error.
    public static func compile(root: ElementNode, state: PropObject) -> CompiledProgram {
        var reader = Reader(state: state)
        let config = reader.patch(root)
        return CompiledProgram(config: config, bindings: reader.bindings, issues: reader.issues)
    }

    /// The ranges of the two-way arguments.
    public enum Range {
        /// How many times each hit plays in a `Stutter`: 1 (as drawn) to 8.
        public static let stutterRate: ClosedRange<Double> = 1...8
        /// A `Feel` or `Accent` amount.
        public static let amount: ClosedRange<Double> = 0...1
    }
}

private struct Reader {
    let state: PropObject
    var issues: [CompileIssue] = []
    var bindings: [BindingUse] = []

    // MARK: Components

    mutating func patch(_ root: ElementNode) -> FreehandConfig {
        var config = FreehandConfig()
        guard root.typeName == OrphneLibrary.rootName else {
            issue(root, nil, "root must be a \(OrphneLibrary.rootName), not \(root.typeName)")
            return config
        }
        for element in elements(root, "lanes", ["Lane"]) {
            if let lane = lane(element) { config.lanes.append(lane) }
        }
        for element in elements(root, "inks", ["Ink"]) {
            if let ink = ink(element) { config.inks.append(ink) }
        }
        for element in elements(root, "slices", ["Slices"]) {
            if let slices = slices(element) { config.slices.append(slices) }
        }
        for element in elements(root, "reads", ["Stutter", "Repeat", "Copy", "Feel", "Ramp", "Accent", "Mute"]) {
            if let op = reading(element) { config.ops.append(op) }
        }
        for element in elements(root, "controls", ["Fader", "Toggle", "Pin", "Panel"]) {
            if element.typeName == "Panel" {
                panel(element, into: &config)
            } else if let control = control(element, id: id(element), span: nil) {
                config.controls.append(control)
            }
        }
        return config
    }

    mutating func lane(_ el: ElementNode) -> FreehandConfig.Lane? {
        guard let name = string(el, "name"), let grid: LaneGrid = choice(el, "grid"),
              let snap = number(el, "snap") else { return nil }
        return .init(id: id(el), name: name, grid: grid, snap: snap, swingMs: optionalNumber(el, "swingMs") ?? 0,
                     key: optionalChoice(el, "key"), scale: optionalChoice(el, "scale"))
    }

    mutating func ink(_ el: ElementNode) -> FreehandConfig.Ink? {
        guard let colour: InkColour = choice(el, "colour"), let target: Target = choice(el, "target"),
              let min = number(el, "min"), let max = number(el, "max") else { return nil }
        let hold: Hold = optionalChoice(el, "hold") ?? .step
        return .init(id: id(el), colour: colour, target: target, min: min, max: max, hold: hold)
    }

    mutating func slices(_ el: ElementNode) -> FreehandConfig.Slices? {
        guard let lane = laneName(el, "lane") else { return nil }
        var groups: [FreehandConfig.SliceGroup] = []
        for group in elements(el, "groups", ["SliceGroup"]) {
            guard let indices = numbers(group, "slices") else { continue }
            var whole: [Int] = []
            for (offset, value) in indices.enumerated() {
                if let index = Int(exactly: value) {
                    whole.append(index)
                } else {
                    issue(el, "/groups/slices/\(offset)", "slice \(format(value)) is not a whole number: slices are indices from 0")
                }
            }
            let mode: SliceMode = optionalChoice(group, "mode") ?? .play
            groups.append(.init(slices: whole, sound: optionalString(group, "sound"), mode: mode))
        }
        return .init(id: id(el), lane: lane, groups: groups)
    }

    mutating func reading(_ el: ElementNode) -> FreehandOp? {
        guard let marks = strings(el, "marks"), let says = string(el, "says"), let lane = laneName(el, "lane"),
              let from = number(el, "from"), let to = number(el, "to") else { return nil }
        var variable: String? = nil
        let action: FreehandOp.Action
        switch el.typeName {
        case "Stutter":
            guard let rate = bound(el, "rate", range: ProgramCompiler.Range.stutterRate, integral: true) else { return nil }
            variable = rate.variable
            // A literal that is not whole is kept from becoming a neighbour silently: the gate reports it.
            guard let whole = Int(exactly: rate.value) else {
                issue(el, "/rate", "rate \(format(rate.value)) is not a whole number; round a computed rate with @Round(...)")
                return nil
            }
            action = .stutter(rate: whole)
        case "Repeat":
            action = .repeatCell(steps: optionalNumbers(el, "steps"), until: optionalNumber(el, "until"))
        case "Copy":
            guard let at = number(el, "at") else { return nil }
            let mode: CopyMode = optionalChoice(el, "mode") ?? .copy
            action = .copy(at: at, mode: mode, toLane: optionalLaneName(el, "toLane"))
        case "Feel":
            guard let kind: FeelKind = choice(el, "kind"),
                  let amount = bound(el, "amount", range: ProgramCompiler.Range.amount, integral: false) else { return nil }
            variable = amount.variable
            action = .feel(kind: kind, amount: amount.value)
        case "Ramp":
            guard let target: RampTarget = choice(el, "target"), let start = number(el, "start"), let end = number(el, "end") else { return nil }
            action = .ramp(target: target, start: start, end: end)
        case "Accent":
            guard let amount = bound(el, "amount", range: ProgramCompiler.Range.amount, integral: false) else { return nil }
            variable = amount.variable
            action = .accent(amount: amount.value)
        case "Mute":
            action = .mute
        default:
            return nil
        }
        return FreehandOp(id: id(el), marks: marks, says: says, lane: lane, span: BeatSpan(from: from, to: to), action: action, variable: variable)
    }

    /// A summoned panel: its controls join the patch's controls, and the panel records which they are.
    mutating func panel(_ el: ElementNode, into config: inout FreehandConfig) {
        guard let marks = strings(el, "marks"), let title = string(el, "title") else { return }
        let panelID = id(el)
        var ids: [String] = []
        for (index, inner) in elements(el, "controls", ["Fader", "Toggle"]).enumerated() {
            // A control written inside the panel has no statement of its own: it is `p3.1`, and its problems are p3's.
            let own = inner.statementId
            guard var control = control(inner, id: own ?? "\(panelID).\(index + 1)", span: nil, statement: own ?? panelID) else { continue }
            control.panel = panelID
            config.controls.append(control)
            ids.append(control.id)
        }
        config.panels.append(.init(id: panelID, marks: marks, title: title, controls: ids))
    }

    mutating func control(_ el: ElementNode, id: String, span: BeatSpan?, statement: String? = nil) -> FreehandConfig.Control? {
        switch el.typeName {
        case "Pin":
            guard let from = number(el, "from"), let to = number(el, "to") else { return nil }
            guard let inner = element(el, "control", ["Fader", "Toggle"]) else { return nil }
            return control(inner, id: id, span: BeatSpan(from: from, to: to), statement: statement)
        case "Fader":
            guard let label = string(el, "label"), let target: ControlTarget = choice(el, "target") else { return nil }
            // A transpose or an octave moves by whole steps: its fader lands on them.
            guard let value = bound(el, "value", range: ControlRange.of(target), integral: ControlTarget.counted.contains(target),
                                    statement: statement ?? id) else { return nil }
            return .init(id: id, label: label, kind: .fader(target: target, lane: optionalLaneName(el, "lane")), value: value.value,
                         span: span, variable: value.variable)
        case "Toggle":
            guard let label = string(el, "label") else { return nil }
            guard let on = boundSwitch(el, "on", statement: statement ?? id) else { return nil }
            return .init(id: id, label: label, kind: .toggle, value: on.value ? 1 : 0, span: span, variable: on.variable)
        default:
            return nil
        }
    }

    // MARK: Values

    func id(_ el: ElementNode) -> String { el.statementId ?? el.componentId ?? el.typeName }

    mutating func issue(_ el: ElementNode, _ path: String?, _ message: String, variable: Bool = false) {
        issues.append(CompileIssue(statement: el.statementId ?? el.componentId, path: path, message: message, isVariable: variable))
    }

    /// A required argument. A missing one was already reported by the parser, which then leaves the whole
    /// element out of the tree; reaching here without it means the tree was built some other way.
    mutating func required(_ el: ElementNode, _ name: String) -> PropValue? {
        guard let value = el.props[name], !value.isAbsent else {
            issue(el, "/\(name)", "\(el.typeName) has no `\(name)`")
            return nil
        }
        return value
    }

    func optional(_ el: ElementNode, _ name: String) -> PropValue? {
        guard let value = el.props[name], !value.isAbsent else { return nil }
        if case .null = value.kind { return nil }
        return value
    }

    mutating func finite(_ el: ElementNode, _ path: String, _ value: PropValue) -> Double? {
        guard case .number(let n) = value.kind else {
            issue(el, path, "expects a number but got \(describe(value))")
            return nil
        }
        guard n.isFinite else {
            issue(el, path, "\(n) is not a finite number")
            return nil
        }
        return n
    }

    mutating func number(_ el: ElementNode, _ name: String) -> Double? {
        required(el, name).flatMap { finite(el, "/\(name)", $0) }
    }

    mutating func optionalNumber(_ el: ElementNode, _ name: String) -> Double? {
        optional(el, name).flatMap { finite(el, "/\(name)", $0) }
    }

    mutating func text(_ el: ElementNode, _ path: String, _ value: PropValue) -> String? {
        guard case .string(let s) = value.kind else {
            issue(el, path, "expects a string but got \(describe(value))")
            return nil
        }
        return s.string
    }

    mutating func string(_ el: ElementNode, _ name: String) -> String? {
        required(el, name).flatMap { text(el, "/\(name)", $0) }
    }

    mutating func optionalString(_ el: ElementNode, _ name: String) -> String? {
        optional(el, name).flatMap { text(el, "/\(name)", $0) }
    }

    mutating func choice<T: RawRepresentable & CaseIterable>(_ el: ElementNode, _ name: String) -> T? where T.RawValue == String {
        required(el, name).flatMap { choiceValue(el, name, $0) }
    }

    mutating func optionalChoice<T: RawRepresentable & CaseIterable>(_ el: ElementNode, _ name: String) -> T? where T.RawValue == String {
        optional(el, name).flatMap { choiceValue(el, name, $0) }
    }

    private mutating func choiceValue<T: RawRepresentable & CaseIterable>(_ el: ElementNode, _ name: String, _ value: PropValue) -> T?
    where T.RawValue == String {
        if case .string(let s) = value.kind, let match = T(rawValue: s.string) { return match }
        let allowed = T.allCases.map { "\"\($0.rawValue)\"" }.joined(separator: ", ")
        issue(el, "/\(name)", "expects one of [\(allowed)] but got \(describe(value))")
        return nil
    }

    mutating func list(_ el: ElementNode, _ name: String, required isRequired: Bool = true) -> [PropValue]? {
        guard let value = isRequired ? required(el, name) : optional(el, name) else { return nil }
        guard case .array(let array) = value.kind else {
            issue(el, "/\(name)", "expects a list but got \(describe(value))")
            return nil
        }
        return array.items
    }

    mutating func numbers(_ el: ElementNode, _ name: String) -> [Double]? {
        guard let items = list(el, name) else { return nil }
        return items.enumerated().compactMap { finite(el, "/\(name)/\($0.offset)", $0.element) }
    }

    mutating func optionalNumbers(_ el: ElementNode, _ name: String) -> [Double]? {
        guard let items = list(el, name, required: false) else { return nil }
        return items.enumerated().compactMap { finite(el, "/\(name)/\($0.offset)", $0.element) }
    }

    mutating func strings(_ el: ElementNode, _ name: String) -> [String]? {
        guard let items = list(el, name) else { return nil }
        return items.enumerated().compactMap { text(el, "/\(name)/\($0.offset)", $0.element) }
    }

    /// The elements of a list argument, each one of `types`.
    mutating func elements(_ el: ElementNode, _ name: String, _ types: Set<String>) -> [ElementNode] {
        guard let items = list(el, name) else { return [] }
        var out: [ElementNode] = []
        for (offset, item) in items.enumerated() {
            if case .element(let child) = item.kind, types.contains(child.typeName) {
                out.append(child)
            } else {
                issue(el, "/\(name)/\(offset)", "expects \(types.sorted().joined(separator: " | ")) but got \(describe(item))")
            }
        }
        return out
    }

    mutating func element(_ el: ElementNode, _ name: String, _ types: Set<String>) -> ElementNode? {
        guard let value = required(el, name) else { return nil }
        if case .element(let child) = value.kind, types.contains(child.typeName) { return child }
        issue(el, "/\(name)", "expects \(types.sorted().joined(separator: " | ")) but got \(describe(value))")
        return nil
    }

    /// The name of the lane a `Lane` argument means.
    mutating func laneName(_ el: ElementNode, _ name: String) -> String? {
        guard let lane = element(el, name, ["Lane"]) else { return nil }
        return string(lane, "name")
    }

    mutating func optionalLaneName(_ el: ElementNode, _ name: String) -> String? {
        guard optional(el, name) != nil else { return nil }
        return laneName(el, name)
    }

    /// A two-way number: a bound `$variable` (its current value, held in range) or a literal (as written).
    mutating func bound(_ el: ElementNode, _ name: String, range: ClosedRange<Double>, integral: Bool, statement: String? = nil)
    -> (value: Double, variable: String?)? {
        guard let value = required(el, name) else { return nil }
        guard case .binding(let binding) = value.kind else {
            return finite(el, "/\(name)", value).map { ($0, nil) }
        }
        bindings.append(BindingUse(variable: binding.target, statement: statement ?? id(el), argument: name, range: range, integral: integral))
        guard let current = state[binding.target], case .number(let n) = current.kind, n.isFinite else {
            issue(el, "/\(name)", "\(binding.target) has no number value", variable: true)
            return nil
        }
        let held = min(max(n, range.lowerBound), range.upperBound)
        return (integral ? held.rounded() : held, binding.target)
    }

    mutating func boundSwitch(_ el: ElementNode, _ name: String, statement: String) -> (value: Bool, variable: String?)? {
        guard let value = required(el, name) else { return nil }
        switch value.kind {
        case .bool(let literal):
            return (literal, nil)
        case .binding(let binding):
            bindings.append(BindingUse(variable: binding.target, statement: statement, argument: name, range: nil, integral: false))
            guard let current = state[binding.target], case .bool(let on) = current.kind else {
                issue(el, "/\(name)", "\(binding.target) has no true/false value", variable: true)
                return nil
            }
            return (on, binding.target)
        default:
            issue(el, "/\(name)", "expects true or false but got \(describe(value))")
            return nil
        }
    }

    func describe(_ value: PropValue) -> String {
        switch value.kind {
        case .null: "null"
        case .bool(let b): "\(b)"
        case .number(let n): format(n)
        case .string(let s): "\"\(s.string)\""
        case .array: "a list"
        case .object: "an object"
        case .element(let e): e.typeName
        case .action: "an action"
        case .binding(let b): b.target
        }
    }
}

/// A number as a program would write it: `8`, not `8.0`.
func format(_ value: Double) -> String {
    if value.isFinite, value == value.rounded(), abs(value) < 1e15 { return String(Int64(value)) }
    return String(value)
}
