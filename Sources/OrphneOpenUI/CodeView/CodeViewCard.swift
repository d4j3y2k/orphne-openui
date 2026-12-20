import SwiftUI

// The live code view, v1: the peek card. It draws a `CodeViewState` and knows nothing else: no pipeline, no
// instrument. It is read-only; the app has no text input.

/// The live code view's card: the header, then the program's rows as `CodeViewState` has them. Read-only.
/// Keep the state in the host, feed it the pipeline's events, and redraw the card with it.
public struct CodeViewCard: View {
    private let state: CodeViewState
    private let maxRows: Int

    /// A card for `state`, showing at most `maxRows` rows.
    public init(_ state: CodeViewState, maxRows: Int = 8) {
        self.state = state
        self.maxRows = maxRows
    }

    public var body: some View {
        let rows = state.rows.prefix(maxRows)
        VStack(alignment: .leading, spacing: 3) {
            header
            if state.rows.isEmpty {
                Text("draw a mark with the mark pen")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.45))
            }
            ForEach(rows) { row in
                CodeRow(row: row)
            }
            if state.rows.count > maxRows {
                Text("+\(state.rows.count - maxRows) more")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.45))
            }
            ForEach(state.notes, id: \.self) { note in
                Text("╰ \(note)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(CodePalette.failed)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(width: 400, alignment: .leading)
        .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.14), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("openui.codeview")
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text(state.title.isEmpty ? "{ } program" : state.title)
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 6)
            if let author = state.author {
                Text(author.label).foregroundStyle(CodePalette.component)
                    .lineLimit(1)
                    .layoutPriority(1)
            }
            Text(state.phase.label)
                .foregroundStyle(phaseColour)
                .lineLimit(1)
                .layoutPriority(2)
                .accessibilityIdentifier("openui.codeview.status")
        }
        .font(.system(size: 10, weight: .semibold, design: .monospaced))
        .padding(.bottom, 2)
    }

    private var phaseColour: Color {
        switch state.phase {
        case .applied, .restored: CodePalette.added
        case .notApplied, .keptOld: CodePalette.failed
        case .usedOnDevice, .held, .dropped, .repairing: CodePalette.changed
        case .following: CodePalette.live
        case .idle, .writing, .checking: .white.opacity(0.6)
        }
    }
}

/// Keep the native text's wrapping, first baseline and VoiceOver reading.
/// The small, transparent picture never participates in the row's layout.
private struct CodeStatement: View {
    let source: String
    @Environment(\.displayScale) private var scale
    @State private var size: CGSize = .zero
    @State private var ready: (CodeInkRequest, CGImage)?

    var body: some View {
        let request = CodeInkRequest(source: source, size: size, scale: scale)
        let ink = ready?.0 == request ? ready?.1 : nil
        Text(verbatim: source)
            .foregroundStyle(ink == nil ? CodePalette.plain : Color.clear)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .overlay(alignment: .topLeading) {
                if let ink {
                    Image(decorative: ink, scale: scale)
                        .allowsHitTesting(false)
                }
            }
            .accessibilityLabel(Text(verbatim: source))
            .task(id: request) {
                guard size != .zero, ink == nil else { return }
                guard let picture = await CodeInkPainter.shared.image(for: request), !Task.isCancelled else { return }
                ready = (request, picture)
            }
    }
}

struct CodeRow: View {
    let row: CodeViewState.Row

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(row.change.gutter)
                    .foregroundStyle(gutterColour)
                    .frame(width: 9, alignment: .leading)
                statement
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let annotation = row.annotation {
                    if row.isFollowing {
                        // The live values make one column down the card's right side, whatever the text's length.
                        Spacer(minLength: 4)
                        LiveValue(text: annotation)
                    } else {
                        Text(annotation).foregroundStyle(CodePalette.annotation)
                    }
                }
                ForEach(row.tags, id: \.self) { tag in
                    Text(tag)
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(CodePalette.changed)
                }
                if row.isFollowing == false || row.annotation == nil { Spacer(minLength: 4) }
                Text(row.status == .writing ? "" : row.status.glyph)
                    .foregroundStyle(statusColour)
            }
            ForEach(row.reasons, id: \.self) { reason in
                Text("  ╰ \(reason)")
                    .foregroundStyle(row.status == .ghost ? CodePalette.failed.opacity(0.6) : CodePalette.failed)
                    .lineLimit(2)
            }
        }
        .font(.system(size: 11, design: .monospaced))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("openui.codeview.row.\(row.name)")
    }

    @ViewBuilder private var statement: some View {
        switch row.status {
        case .writing: Text(row.text + "▌").foregroundStyle(.white.opacity(0.5))
        case .ghost: Text(row.text).strikethrough().foregroundStyle(.white.opacity(0.35))
        default: CodeStatement(source: row.text)
        }
    }

    private var gutterColour: Color {
        switch row.change {
        case .added: CodePalette.added
        case .changed: CodePalette.changed
        case .removed: CodePalette.failed
        case .unchanged: .clear
        }
    }

    private var statusColour: Color {
        switch row.status {
        case .passed: CodePalette.added
        case .failed: CodePalette.failed
        default: .white.opacity(0.55)
        }
    }
}

/// What a statement comes to while the performer holds the control it reads: a filled tag that lights each time
/// the value changes, beside text that does not change at all.
struct LiveValue: View {
    let text: String
    @State private var lit = false

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .bold, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(.black)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(CodePalette.live.opacity(lit ? 1 : 0.72), in: RoundedRectangle(cornerRadius: 4))
            .fixedSize()
            .onChange(of: text) { _, _ in
                lit = true
                withAnimation(.easeOut(duration: 0.5)) { lit = false }
            }
    }
}

enum CodePalette {
    static let added = Color(red: 0.45, green: 0.86, blue: 0.55)
    static let changed = Color(red: 0.98, green: 0.74, blue: 0.32)
    static let failed = Color(red: 1.0, green: 0.42, blue: 0.40)
    static let component = Color(red: 0.55, green: 0.78, blue: 1.0)
    static let annotation = Color(red: 0.93, green: 0.55, blue: 0.95).opacity(0.85)
    /// A value the performer is driving now.
    static let live = Color(red: 1.0, green: 0.42, blue: 0.84)
    static let plain = Color.white.opacity(0.88)
}

/// A small highlighter for OpenUI Lang: component names, `$variables`, strings and numbers.
enum CodeHighlighter {
    enum Kind: Equatable { case plain, component, variable, string, number }

    /// The text cut into coloured runs.
    static func runs(_ text: String) -> [(text: String, kind: Kind)] {
        var out: [(String, Kind)] = []
        let characters = Array(text)
        var index = 0
        func take(_ kind: Kind, while test: (Character) -> Bool, first: Int = 1) {
            var end = index + first
            while end < characters.count, test(characters[end]) { end += 1 }
            out.append((String(characters[index..<end]), kind))
            index = end
        }
        while index < characters.count {
            let c = characters[index]
            if c == "\"" {
                var end = index + 1
                while end < characters.count, characters[end] != "\"" { end += characters[end] == "\\" ? 2 : 1 }
                end = min(end + 1, characters.count)
                out.append((String(characters[index..<end]), .string))
                index = end
            } else if c == "$" || c == "@" {
                take(.variable) { $0.isLetter || $0.isNumber || $0 == "_" }
            } else if c.isNumber {
                take(.number) { $0.isNumber || $0 == "." }
            } else if c.isLetter || c == "_" {
                var end = index + 1
                while end < characters.count, characters[end].isLetter || characters[end].isNumber || characters[end] == "_" { end += 1 }
                let word = String(characters[index..<end])
                let isCall = end < characters.count && characters[end] == "(" && c.isUppercase
                out.append((word, isCall ? .component : .plain))
                index = end
            } else {
                take(.plain) { !($0.isLetter || $0.isNumber || $0 == "\"" || $0 == "$" || $0 == "@" || $0 == "_") }
            }
        }
        return out
    }
}
