// Summon, for a word a writer wrote the panel for: which way the word pushes a target, and turning round a
// fader that goes the other way.
//
// A writer asked with no thinking now and then binds a word's own fader straight to the thing the word takes
// away: `Fader("Underwater", "lpf", $underwater)`. Pushing "Underwater" up then opens the filter, which is
// backwards. Nothing a gate checks is wrong with that line, so this is checked here, from a small table, after
// the reply is whole and before the gate sees it. It is data and arithmetic: no model reads or writes it.

import Foundation

/// Which way a word pushes a target, and turning round a fader a writer bound the wrong way: "Underwater" on
/// the low-pass filter should close it, not open it. Checked after the reply is whole and before the gate.
public enum SummonDirection {
    /// Words whose meaning says which way a target goes as there is more of the word: 1 up, -1 down. Plain
    /// forms only: "darker" and "darkest" are found under "dark".
    static let table: [(direction: Int, targets: [ControlTarget], words: [String])] = [
        (-1, [.lpf], ["dark", "dim", "muffled", "muffle", "underwater", "submerged", "sunken", "drowned", "murky", "muddy", "dull", "warm",
                      "mellow", "soft", "distant", "far", "faraway", "foggy", "hazy", "dreamy", "smothered", "deep", "damp", "woolly", "wooly",
                      "closed", "sleepy", "smoky", "cloudy", "veiled", "buried", "dusty", "lofi"]),
        (1, [.lpf], ["bright", "airy", "crisp", "clear", "sharp", "shiny", "sparkly", "sparkling", "open", "glassy", "icy", "brilliant", "fizzy"]),
        (1, [.hpf], ["thin", "tinny", "telephone", "radio", "small", "tiny", "hollow", "light"]),
        (-1, [.hpf], ["full", "fat", "heavy", "big", "huge", "bassy", "thick", "warm", "deep"]),
        (-1, [.gain, .level, .velocity], ["quiet", "soft", "gentle", "calm", "hushed", "faint", "delicate", "subtle"]),
        (1, [.gain, .level, .velocity], ["loud", "big", "huge", "strong", "bold", "massive"]),
        (-1, [.room, .roomDepth, .roomSize, .delay, .delayFeedback, .tail], ["dry", "close", "intimate", "dead", "tight"]),
        (1, [.room, .roomDepth, .roomSize], ["dreamy", "wet", "distant", "far", "faraway", "huge", "wide", "spacey", "spacious", "cathedral",
                                              "washed", "washy", "underwater", "submerged", "hazy", "foggy", "cavernous", "deep"]),
        (-1, [.decay], ["short", "tight", "choppy", "staccato", "snappy", "clipped"]),
        (1, [.decay, .tail], ["long", "ringing", "sustained", "smooth"]),
        (1, [.drive], ["angry", "dirty", "nasty", "aggressive", "crunchy", "gritty", "harsh", "heavy", "fuzzy", "hot", "punchy", "mean"]),
        (-1, [.drive], ["clean", "pure", "gentle", "soft", "calm"]),
    ]

    /// Which way each target goes as there is more of the word. Empty for a word the table does not have, which
    /// is most of them: then nothing is checked.
    public static func wanted(for written: String) -> [ControlTarget: Int] {
        let word = SummonLexicon.normalized(written)
        var forms = [word]
        func stem(_ ending: String, _ put: String = "") {
            guard word.hasSuffix(ending), word.count - ending.count >= 3 else { return }
            let cut = String(word.dropLast(ending.count))
            forms.append(cut + put)
            // "bigger" is "big", "closer" is "close".
            if put.isEmpty, let last = cut.last, cut.dropLast().last == last { forms.append(String(cut.dropLast())) }
            if put.isEmpty { forms.append(cut + "e") }
        }
        stem("iest", "y"); stem("ier", "y"); stem("est"); stem("er")
        for form in forms {
            var found: [ControlTarget: Int] = [:]
            for row in table where row.words.contains(form) {
                for target in row.targets { found[target] = row.direction }
            }
            if !found.isEmpty { return found }
        }
        return [:]
    }

    /// One fader that was turned round.
    public struct Turned: Sendable, Equatable {
        /// The statement the fader is written in.
        public var statement: String
        /// The fader's label.
        public var label: String
        /// What it drives.
        public var target: ControlTarget
        /// What its value was computed as, and what it is now.
        public var was: String
        /// What it is computed as now.
        public var now: String
        /// True for the word's own fader; false for one that follows it.
        public var leads: Bool
    }

    /// A word's patch with each fader that goes against the word turned round.
    ///
    /// Only the faders that move with the word's own are looked at: its own (the one labelled with the word)
    /// and the ones computed from its variable. A fader with a variable of its own is whatever its label says.
    /// Each is tried at none of the word and at all of it; one whose target then moves against the table is
    /// rewritten as a line from where the target stands now, through where the writer put it, the right way:
    /// `1 - 0.43 * $underwater` for a filter the writer had set to 0.7 at 0.7 of the word.
    ///
    /// - Parameters:
    ///   - choices: what was offered, for where each target stands now.
    ///   - measure: the value each control's target gets, by statement, with these variables set so; nil when
    ///     the patch does not hold there (then nothing is changed, and the gate says why).
    public static func corrected(_ patch: [ProgramStatement], word: String, choices: [SummonPrompt.Choice],
                                 measure: (_ values: [String: Double]) -> [String: Double]?) -> (patch: [ProgramStatement], turned: [Turned]) {
        let wanted = wanted(for: word)
        guard !wanted.isEmpty else { return (patch, []) }
        struct Found {
            var index: Int
            var arguments: [String]
            var label: String
            var target: ControlTarget
            var variable: String
        }
        var declared: [String: Double] = [:]
        for statement in patch where statement.isState { declared[statement.name] = Double(statement.expression) }
        let faders: [Found] = patch.enumerated().compactMap { index, statement in
            guard !statement.isState, let arguments = ProgramText.arguments(of: statement.expression, callee: "Fader"), arguments.count >= 3,
                  let target = ControlTarget(rawValue: unquoted(arguments[1])) else { return nil }
            let read = Set(ProgramText.references(in: arguments[2]).variables)
            guard read.count == 1, let variable = read.first, declared[variable] != nil else { return nil }
            return Found(index: index, arguments: arguments, label: unquoted(arguments[0]), target: target, variable: variable)
        }
        let plain = SummonLexicon.normalized(word)
        func isWords(_ label: String) -> Bool {
            let label = SummonLexicon.normalized(label)
            return label == plain || zip(label, plain).prefix { $0 == $1 }.count >= min(4, plain.count)
        }
        let own = faders.first { isWords($0.label) }
        guard let leader = own?.variable ?? declared.keys.sorted().first(where: { name in faders.filter { $0.variable == name }.count >= 2 }) else {
            return (patch, [])
        }
        let moving = faders.filter { $0.variable == leader && wanted[$0.target] != nil }
        guard !moving.isEmpty, let none = measure([leader: 0]), let all = measure([leader: 1]), let start = measure([:]) else { return (patch, []) }

        var out = patch
        var turned: [Turned] = []
        let amount = min(max(declared[leader] ?? 0.5, 0), 1)
        for fader in moving {
            let name = patch[fader.index].name
            guard let direction = wanted[fader.target], let low = none[name], let high = all[name], (high - low) * Double(direction) < -1e-9 else { continue }
            let range = ControlRange.of(fader.target)
            let span = range.upperBound - range.lowerBound
            let end = direction < 0 ? range.lowerBound : range.upperBound
            // From where the target stands now; from the far end when it is already as far that way as it goes.
            var from = choices.first { $0.target == fader.target }?.value ?? (direction < 0 ? range.upperBound : range.lowerBound)
            if abs(end - from) < 0.1 * span { from = direction < 0 ? range.upperBound : range.lowerBound }
            let room = abs(end - from)
            // Through where the writer put it, when that is the right side of where it stands; else half the way.
            let put = start[name] ?? from
            var slope = room * 0.5
            if (put - from) * Double(direction) > 0.02 * span, amount >= 0.1 { slope = min(abs(put - from) / amount, room) }
            slope = max((slope * 100).rounded(.down) / 100, 0.01)
            let value = "\(format(from)) \(direction < 0 ? "-" : "+") \(format(slope)) * \(leader)"
            var arguments = fader.arguments
            arguments[2] = value
            out[fader.index] = ProgramStatement(name: name, expression: "Fader(\(arguments.joined(separator: ", ")))")
            turned.append(Turned(statement: name, label: fader.label, target: fader.target, was: fader.arguments[2], now: value,
                                 leads: own.map { patch[$0.index].name == name } ?? false))
        }
        guard !turned.isEmpty else { return (patch, []) }
        // The word's own fader holds the variable when nothing is bound to it any more (`Gate.holds` takes the
        // first fader that computes from it), so it goes ahead of its followers; and what it holds is an amount.
        let stillBound = out.contains { statement in
            ProgramText.arguments(of: statement.expression, callee: "Fader").map { $0.count >= 3 && $0[2].trimmingCharacters(in: .whitespaces) == leader } ?? false
        }
        if !stillBound {
            if let own, let first = faders.filter({ $0.variable == leader }).map(\.index).min(), first != own.index {
                let moved = out.remove(at: own.index)
                out.insert(moved, at: first)
            }
            if let at = out.firstIndex(where: { $0.name == leader }), declared[leader] != amount {
                out[at] = ProgramStatement(name: leader, expression: format(amount))
            }
        }
        return (out, turned)
    }

    static func unquoted(_ text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard text.count >= 2, let first = text.first, first == text.last, first == "\"" || first == "'" else { return text }
        return String(text.dropFirst().dropLast())
    }
}
