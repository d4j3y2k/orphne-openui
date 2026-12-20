// Reading OpenUI Lang as text: which statements a reply holds, and what each one is called.
//
// The OpenUI parser keeps its own statement splitter internal, and it is deliberately forgiving: it skips what it
// can't read. The gate needs the opposite, to know exactly which statements a model wrote so that none can go
// missing quietly, so this is a small scanner of our own. It follows the parser's rules for where a statement
// ends (`OpenUILang/Statements.swift`, `split`): at a newline outside every bracket, string and open ternary,
// unless the next line starts with `?`.

/// One `name = expression` statement, as written.
public struct ProgramStatement: Sendable, Equatable {
    /// The name on the left: `root`, `r7`, or a variable such as `$roll`.
    public var name: String
    /// The expression on the right, without comments. It may span lines.
    public var expression: String
    /// False for a statement that ends inside a string or a bracket: the text was cut off.
    public var isComplete: Bool

    /// A statement `name = expression`.
    public init(name: String, expression: String, isComplete: Bool = true) {
        self.name = name
        self.expression = expression
        self.isComplete = isComplete
    }

    /// The statement as one piece of program text.
    public var text: String { "\(name) = \(expression)" }
    /// A `$variable` declaration.
    public var isState: Bool { name.hasPrefix("$") }
    /// `name = null`: in a patch, this deletes the statement called `name`.
    public var isDeletion: Bool { expression == "null" }
}

/// Reads OpenUI Lang as text: the statements a reply or a program holds, by name, and which statements read a
/// variable. A strict scanner, so that no statement a model wrote can go missing without notice.
public enum ProgramText {
    /// The statements in a model's reply or a stored program, in order. Prose, code-fence lines and comments are
    /// dropped. If the text has code fences holding statements, only what is inside them is read.
    public static func statements(in text: String) -> [ProgramStatement] {
        let lines = codeLines(text)
        var out: [ProgramStatement] = []
        var index = 0
        while index < lines.count {
            guard let start = statementStart(lines[index]) else {
                index += 1
                continue
            }
            var scan = ExpressionScan()
            var parts: [String] = []
            var line = String(lines[index][start.expressionStart...])
            while true {
                parts.append(scan.feed(line))
                index += 1
                if !scan.isOpen {
                    // A following line that starts with `?` continues a ternary (blank lines between are skipped).
                    var peek = index
                    while peek < lines.count, lines[peek].allSatisfy(\.isWhitespace) { peek += 1 }
                    guard peek < lines.count, lines[peek].drop(while: \.isWhitespace).first == "?" else { break }
                    index = peek
                }
                guard index < lines.count else { break }
                line = String(lines[index])
            }
            let expression = parts.joined(separator: "\n").trimmingWhitespace()
            guard !expression.isEmpty else { continue }
            out.append(ProgramStatement(name: start.name, expression: expression, isComplete: !scan.isOpen))
        }
        return out
    }

    /// Program text from statements, one per line break.
    public static func join(_ statements: [ProgramStatement]) -> String {
        statements.map(\.text).joined(separator: "\n")
    }

    /// The statements of several patches as one patch, in order of first appearance: a later statement replaces
    /// an earlier one of the same name. A repair turn's lines are added to the first answer's this way.
    public static func accumulate(_ patches: [String]) -> [ProgramStatement] {
        var order: [String] = []
        var byName: [String: ProgramStatement] = [:]
        for statement in patches.flatMap({ statements(in: $0) }) {
            if byName[statement.name] == nil { order.append(statement.name) }
            byName[statement.name] = statement
        }
        return order.compactMap { byName[$0] }
    }

    /// Splits at top-level commas, ignoring commas inside brackets and strings. Pieces are trimmed; an empty
    /// trailing piece is dropped.
    public static func splitTopLevel(_ text: String) -> [String] {
        var out: [String] = []
        var depth = 0
        var quote: Character? = nil
        var current = ""
        var iterator = text.makeIterator()
        while let ch = iterator.next() {
            if let open = quote {
                current.append(ch)
                if ch == "\\" {
                    if let next = iterator.next() { current.append(next) }
                } else if ch == open {
                    quote = nil
                }
                continue
            }
            if ch == "\"" || ch == "'" {
                quote = ch
            } else if "([{".contains(ch) {
                depth += 1
            } else if ")]}".contains(ch) {
                depth -= 1
            }
            if ch == ",", depth == 0 {
                out.append(current.trimmingWhitespace())
                current = ""
            } else {
                current.append(ch)
            }
        }
        let last = current.trimmingWhitespace()
        if !last.isEmpty { out.append(last) }
        return out
    }

    /// The top-level arguments of `callee(...)` when the whole expression is that one call; nil otherwise.
    public static func arguments(of expression: String, callee: String) -> [String]? {
        let trimmed = expression.trimmingWhitespace()
        guard trimmed.hasPrefix(callee) else { return nil }
        let rest = trimmed.dropFirst(callee.count).drop(while: \.isWhitespace)
        guard rest.first == "(", rest.last == ")" else { return nil }
        let inner = String(rest.dropFirst().dropLast())
        // The closing bracket must be the one that opened the call: `Patch(a) + (b)` is not one call.
        var scan = ExpressionScan()
        _ = scan.feed(inner)
        guard !scan.isOpen, !scan.closedBelowStart else { return nil }
        return splitTopLevel(inner)
    }

    /// The names written as `name: value` directly inside a call's brackets. OpenUI Lang arguments are positional,
    /// so any of these is a mistake (the parser reports it only as a storm of type errors).
    public static func namedArguments(in expression: String) -> [String] {
        var found: [String] = []
        var stack: [Character] = []
        var quote: Character? = nil
        let chars = Array(expression)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if let open = quote {
                if ch == "\\" { i += 1 } else if ch == open { quote = nil }
                i += 1
                continue
            }
            if ch == "\"" || ch == "'" {
                quote = ch
            } else if "([{".contains(ch) {
                stack.append(ch)
            } else if ")]}".contains(ch) {
                if !stack.isEmpty { stack.removeLast() }
            }
            if (ch == "(" || ch == ","), stack.last == "(" {
                var j = i + 1
                while j < chars.count, chars[j].isWhitespace { j += 1 }
                let nameStart = j
                while j < chars.count, chars[j].isIdentifierPart { j += 1 }
                if j > nameStart, chars[nameStart].isIdentifierStart {
                    let nameEnd = j
                    while j < chars.count, chars[j].isWhitespace { j += 1 }
                    if j < chars.count, chars[j] == ":" { found.append(String(chars[nameStart..<nameEnd])) }
                }
            }
            i += 1
        }
        return found
    }

    /// What an expression refers to: other statements by name (`hats`) and `$variables`. Component names,
    /// strings, object keys, members after a dot and the literals `true`, `false` and `null` are not references.
    public static func references(in expression: String) -> (statements: [String], variables: [String]) {
        var statements: [String] = []
        var variables: [String] = []
        var quote: Character? = nil
        let chars = Array(expression)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if let open = quote {
                if ch == "\\" { i += 1 } else if ch == open { quote = nil }
                i += 1
                continue
            }
            if ch == "\"" || ch == "'" {
                quote = ch
                i += 1
            } else if ch.isNumber {
                // A number, with any exponent: `1e3` holds no name.
                while i < chars.count, chars[i].isIdentifierPart || chars[i] == "." { i += 1 }
            } else if ch == "$" || ch == "@" || ch.isIdentifierStart {
                let start = i
                i += 1
                while i < chars.count, chars[i].isIdentifierPart { i += 1 }
                let word = String(chars[start..<i])
                var next = i
                while next < chars.count, chars[next].isWhitespace { next += 1 }
                let following = next < chars.count ? chars[next] : nil
                var before = start - 1
                while before >= 0, chars[before].isWhitespace { before -= 1 }
                let preceding = before >= 0 ? chars[before] : nil
                if ch == "$" {
                    if word.count > 1, !variables.contains(word) { variables.append(word) }
                } else if ch == "@" || following == "(" || preceding == "." || ["true", "false", "null"].contains(word) {
                    continue
                } else if following == ":", preceding == "{" || preceding == "," {
                    continue  // an object key
                } else if !statements.contains(word) {
                    statements.append(word)
                }
            } else {
                i += 1
            }
        }
        return (statements, variables)
    }

    /// A `$variable`'s declaration and every statement that reads it, bound or computed with, in program order.
    public static func dependents(of variable: String, in program: String) -> [ProgramStatement] {
        statements(in: program).filter {
            $0.isState ? $0.name == variable : references(in: $0.expression).variables.contains(variable)
        }
    }

    /// The `$variables` an expression computes with: read inside arithmetic, a comparison or a ternary, as in
    /// `1 - $build` or `$dub ? "delay" : "lpf"`. A variable passed whole as an argument (`Fader("Gain", "gain", $g)`)
    /// is bound, not computed with, and is not listed.
    public static func computedVariables(in expression: String) -> [String] {
        var found: [String] = []
        var quote: Character? = nil
        let chars = Array(expression)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if let open = quote {
                if ch == "\\" { i += 1 } else if ch == open { quote = nil }
                i += 1
                continue
            }
            if ch == "\"" || ch == "'" {
                quote = ch
                i += 1
                continue
            }
            guard ch == "$" else {
                i += 1
                continue
            }
            let start = i
            i += 1
            while i < chars.count, chars[i].isIdentifierPart { i += 1 }
            guard i - start > 1 else { continue }
            var before = start - 1
            while before >= 0, chars[before].isWhitespace { before -= 1 }
            var after = i
            while after < chars.count, chars[after].isWhitespace { after += 1 }
            // Whole as an argument or a list item: only brackets and commas touch it.
            let opensAlone = before < 0 || "(,[".contains(chars[before])
            let closesAlone = after >= chars.count || ",)]".contains(chars[after])
            let name = String(chars[start..<i])
            if !(opensAlone && closesAlone), !found.contains(name) { found.append(name) }
        }
        return found
    }

    // MARK: Lines

    /// The lines that may hold statements: inside code fences when the reply has fenced statements, otherwise
    /// every line that is not a fence marker.
    private static func codeLines(_ text: String) -> [Substring] {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            line.last == "\r" ? line.dropLast() : line
        }
        guard lines.contains(where: isFence) else { return lines }
        var inside: [Substring] = []
        var outside: [Substring] = []
        var fenced = false
        for line in lines {
            if isFence(line) {
                fenced.toggle()
            } else if fenced {
                inside.append(line)
            } else {
                outside.append(line)
            }
        }
        return inside.contains(where: { statementStart($0) != nil }) ? inside : outside
    }

    private static func isFence(_ line: Substring) -> Bool {
        line.drop(while: { $0 == " " || $0 == "\t" }).hasPrefix("```")
    }

    /// `name =` at the start of a line (and not `==`): the statement's name and where its expression starts.
    private static func statementStart(_ line: Substring) -> (name: String, expressionStart: Substring.Index)? {
        var i = line.startIndex
        while i < line.endIndex, line[i].isWhitespace { i = line.index(after: i) }
        let nameStart = i
        if i < line.endIndex, line[i] == "$" { i = line.index(after: i) }
        guard i < line.endIndex, line[i].isIdentifierStart else { return nil }
        while i < line.endIndex, line[i].isIdentifierPart { i = line.index(after: i) }
        let nameEnd = i
        while i < line.endIndex, line[i].isWhitespace { i = line.index(after: i) }
        guard i < line.endIndex, line[i] == "=" else { return nil }
        let afterEquals = line.index(after: i)
        if afterEquals < line.endIndex, line[afterEquals] == "=" { return nil }
        return (String(line[nameStart..<nameEnd]), afterEquals)
    }
}

/// Tracks strings, brackets and open ternaries across the lines of one expression, and strips comments.
private struct ExpressionScan {
    private var quote: Character? = nil
    private var depth = 0
    private var ternary = 0
    /// A closing bracket came with nothing open.
    private(set) var closedBelowStart = false

    /// True while the expression cannot end: inside a string, a bracket or a ternary still waiting for its `:`.
    var isOpen: Bool { quote != nil || depth > 0 || ternary > 0 }

    /// Scans one line and returns it without any `//` or `#` comment.
    mutating func feed(_ line: String) -> String {
        var out = ""
        var iterator = line.makeIterator()
        var previous: Character? = nil
        while let ch = iterator.next() {
            if let open = quote {
                out.append(ch)
                if ch == "\\" {
                    if let next = iterator.next() { out.append(next) }
                } else if ch == open {
                    quote = nil
                }
                previous = ch
                continue
            }
            if ch == "#" { break }
            if ch == "/", previous == "/" {
                out.removeLast()
                break
            }
            switch ch {
            case "\"", "'": quote = ch
            case "(", "[", "{": depth += 1
            case ")", "]", "}":
                if depth > 0 { depth -= 1 } else { closedBelowStart = true }
            case "?": if depth == 0 { ternary += 1 }
            case ":": if depth == 0, ternary > 0 { ternary -= 1 }
            default: break
            }
            out.append(ch)
            previous = ch
        }
        return quote == nil ? out.trimmingTrailingWhitespace() : out
    }
}

extension Character {
    var isIdentifierStart: Bool { isASCII && (isLetter || self == "_") }
    var isIdentifierPart: Bool { isASCII && (isLetter || isNumber || self == "_") }
}

extension StringProtocol {
    func trimmingWhitespace() -> String {
        var slice = self[...]
        while let first = slice.first, first.isWhitespace { slice = slice.dropFirst() }
        while let last = slice.last, last.isWhitespace { slice = slice.dropLast() }
        return String(slice)
    }

    func trimmingTrailingWhitespace() -> String {
        var slice = self[...]
        while let last = slice.last, last.isWhitespace { slice = slice.dropLast() }
        return String(slice)
    }
}
