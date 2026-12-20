// What the gate reports.

/// The gate's steps, in the order they run. The first step that finds a problem stops the gate.
public enum GateStep: Int, Sendable, Codable, Comparable {
    /// 1. Take the statement lines out of the reply.
    case extract = 1
    /// 2. Merge the patch's root with the current one.
    case reconcileRoot
    /// 3. Find patch statements nothing would reach, and parse every patch statement on its own.
    case orphans
    /// 4. Merge and parse the whole program.
    case parse
    /// 5. Our value rules.
    case values
    /// 6. The instrument's own check.
    case native

    public static func < (a: GateStep, b: GateStep) -> Bool { a.rawValue < b.rawValue }
}

/// One reason a patch was not applied. `description` is the sentence the code view shows and a repair turn
/// sends back to the model.
public struct GateIssue: Sendable, Equatable, Codable, CustomStringConvertible {
    /// The step that found the problem.
    public var step: GateStep
    /// A short tag for the kind of problem: `unreachable`, `type-mismatch`, `span`...
    public var code: String
    /// The statement the problem is in, when it is in one.
    public var statement: String?
    /// The argument, as a path (`/to`), when the problem is in one.
    public var path: String?
    /// What is wrong, in a sentence.
    public var message: String

    /// An issue found at `step`, tagged `code`, in `statement` and its argument `path` when it is in one.
    public init(step: GateStep, code: String, statement: String? = nil, path: String? = nil, message: String) {
        self.step = step
        self.code = code
        self.statement = statement
        self.path = path
        self.message = message
    }

    public var description: String {
        "\(statement.map { "\($0): " } ?? "")\(message) [\(code)]"
    }
}

/// The gate's verdict on one patch.
public struct GateResult: Sendable, Equatable {
    /// True when every step passed: the program can be queued for the next bar.
    public var passed: Bool { issues.isEmpty }
    /// Why it failed. Every issue is from the same step: the first one that found a problem.
    public var issues: [GateIssue]
    /// The step that failed, or nil.
    public var failedStep: GateStep? { issues.first?.step }
    /// The statements the gate read from the reply, with its root reconciled.
    public var patch: [ProgramStatement]
    /// The whole program after the merge. Nil when the gate stopped before it had one.
    public var program: String?
    /// The program compiled with the performer's current values. Set only when the gate passed.
    public var config: FreehandConfig?
    /// What the gate adjusted or noticed without failing: items it kept in root, unused variables.
    public var notes: [String]
    /// The names root kept that the patch's root left out.
    public var keptInRoot: [String]

    /// The issues as the lines a repair turn sends.
    public var messages: [String] { issues.map(\.description) }
}

/// The gate's numeric limits.
public struct GateLimits: Sendable, Equatable {
    /// Statements in a whole program.
    public var maxStatements = 60
    /// Faders and switches on one canvas.
    public var maxControls = 12
    /// Controls pinned to a span of the canvas.
    public var maxPins = 8
    /// Summoned panels on one canvas, and controls in one panel.
    public var maxPanels = 4
    /// Controls in one summoned panel.
    public var maxPanelControls = 6
    /// Characters in a reading's `says`, the gloss shown on its badge.
    public var maxSaysLength = 32
    /// How far a reading's span may reach past its marks, in beats: one 16th.
    public var scopeTolerance = 0.25
    /// The share of a mark's beats a lane must hold for a reading to sit on it: a quarter. The mark's first lane
    /// always counts. This keeps a mark that barely dips into the next lane from reaching it.
    public var minLaneCoverage = 0.25

    /// The standard limits.
    public init() {}

    /// The limits the gate uses unless it is given others.
    public static let standard = GateLimits()

    /// WHAT THE CAPS COUNT: rows, as the performer sees them. A fader written once for each of several instruments
    /// (a word on circled chips, or on hits of several instruments) is one row: the same label, the same target and
    /// the same `$variable` (or, for a fader that follows another, the same value). Every other control is its own.
    public static func rows(_ controls: [FreehandConfig.Control]) -> Int {
        var seen = Set<String>()
        var count = 0
        for control in controls {
            guard case .fader(let target, let lane?) = control.kind, lane.isEmpty == false else {
                count += 1
                continue
            }
            let moved = control.variable ?? "=\(control.value)"
            if seen.insert([control.label, target.rawValue, moved].joined(separator: "\u{1}")).inserted { count += 1 }
        }
        return count
    }
}

/// The performer's values: what each `$variable` holds now. Saved beside the program, never written into it.
public struct ProgramState: Sendable, Equatable, Codable, ExpressibleByDictionaryLiteral {
    /// A variable's value: a number (a fader) or a Boolean (a switch). Encoded as a bare JSON number or Boolean.
    public enum Value: Sendable, Equatable, Codable {
        case number(Double)
        case bool(Bool)

        public init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let bool = try? container.decode(Bool.self) {
                self = .bool(bool)
            } else {
                self = .number(try container.decode(Double.self))
            }
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .number(let n): try container.encode(n)
            case .bool(let b): try container.encode(b)
            }
        }
    }

    /// Values by variable name, `$` included.
    public var values: [String: Value]

    /// State holding `values`, keyed by variable name with its `$`.
    public init(_ values: [String: Value] = [:]) { self.values = values }

    /// State from a literal such as `["$roll": .number(3)]`. A repeated name keeps its last value.
    public init(dictionaryLiteral elements: (String, Value)...) {
        values = Dictionary(elements, uniquingKeysWith: { _, last in last })
    }

    /// The value of the variable `name` (with its `$`), or nil if it has none.
    public subscript(name: String) -> Value? {
        get { values[name] }
        set { values[name] = newValue }
    }

    public init(from decoder: Decoder) throws {
        values = try decoder.singleValueContainer().decode([String: Value].self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(values)
    }
}
