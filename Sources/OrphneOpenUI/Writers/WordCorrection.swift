// AUTOCORRECT: what handwriting the layer does not know most likely says, among the words it does know. The
// vocabulary is closed (the table's words, the settings, the instruments' names), so a near miss can be put right on
// the iPad at once, with no model and no wait: "fitter" is "filter". It is data and arithmetic: no model reads it.

import Foundation

/// One word the layer knows, for `WordCorrection`.
public struct KnownWord: Sendable, Equatable {
    /// The word, in lower case letters.
    public var text: String
    /// What it does. Words with one meaning never compete with each other ("bpm" and "tempo").
    public var meaning: String
    /// One of the targeted instrument's own words. A competing general reading is offered beside it.
    public var own: Bool
    /// A word that only describes a sound ("darker", "softer") rather than naming a control: written far less often
    /// than a control's name, so a near miss is one of these only when it is clearly nearer.
    public var describes: Bool

    /// `text`, which means `meaning`.
    public init(_ text: String, meaning: String, own: Bool = false, describes: Bool = false) {
        self.text = SummonLexicon.normalized(text)
        self.meaning = meaning
        self.own = own
        self.describes = describes
    }
}

/// What a reading the layer does not know most likely means, among the words it knows.
///
/// Every reading (the reader's own first, then PencilKit's others) is held against every word by an edit distance
/// weighted for handwriting: letters that look alike (f/t, l/t, i/l/1, a/o, r/n, e/c, g/9, rn/m, ll/H) cost little, a
/// dropped or doubled letter a little more, and any other change counts in full and makes the reading weak. One
/// meaning that clearly wins is the word. Two that are close are offered as a choice, and so is a word that changes
/// the sound when it was read weakly: on stage a confident wrong reading is worse than a question. With nothing
/// close, the nearest words are offered.
public enum WordCorrection {
    /// A word the reading may be.
    public struct Candidate: Sendable, Equatable {
        /// The known word.
        public var word: String
        /// The reading with its word put right ("delay 100" for "dclay 100").
        public var phrase: String
        /// The reading it came from.
        public var from: String
        /// How far the reading is from the word (0 when it is the word).
        public var cost: Double
        /// Changes that are no handwriting confusion: another letter, a letter too many.
        public var weak: Int
    }

    /// What the reading is taken to say.
    public enum Verdict: Sendable, Equatable {
        /// One word clearly wins: act on `phrase` at once, and say what was read.
        case corrected(Candidate)
        /// Close words, nearest first, or one word that acts and was read weakly: offered, with nothing applied.
        case choices([String])
        /// Nothing is close: the nearest words, nearest first (none when nothing is near at all).
        case unknown(nearest: [String])
    }

    /// What a reading that is one of PencilKit's other readings, not its first, costs on top.
    static let otherReading = 0.3
    /// What a word that only describes a sound costs on top (`KnownWord.describes`).
    static let describing = 0.3
    /// Two meanings closer than this are a choice, never a guess.
    static let margin = 0.5

    /// The words `first` and `others` most likely mean. Nil when there is no word in them to correct: no run of two
    /// letters or more, or a reading whose word is already one of `words` (it is unknown for another reason).
    ///
    /// - Parameter acts: whether the corrected reading changes the sound when acted on (a mute, a scale, a tempo, a
    ///   value written after a word). Such a reading is taken at once only when it is read strongly.
    public static func verdict(first: String, others: [String] = [], words: [KnownWord],
                               acts: (String) -> Bool = { _ in false }) -> Verdict? {
        // The reader's own reading has to hold a word: digits are a number, and never put right into a word.
        guard let lead = word(in: first), words.contains(where: { $0.text == lead.word }) == false else { return nil }
        let readings = [(first, 0.0)] + others.filter { $0 != first }.map { ($0, otherReading) }
        let found = readings.compactMap { text, extra in word(in: text).map { (text, $0, extra) } }
        return decide(found, among: words, acts: acts)
    }

    /// The first run of two letters or more in `text`, in lower case, and where it is.
    static func word(in text: String) -> (word: String, range: Range<String.Index>)? {
        var start: String.Index?
        var index = text.startIndex
        while index <= text.endIndex {
            let isLetter = index < text.endIndex && text[index].isLetter
            if isLetter, start == nil { start = index }
            if !isLetter, let from = start {
                if text.distance(from: from, to: index) >= 2 { return (text[from..<index].lowercased(), from..<index) }
                start = nil
            }
            if index == text.endIndex { break }
            index = text.index(after: index)
        }
        return nil
    }

    private static func decide(_ found: [(String, (word: String, range: Range<String.Index>), Double)], among words: [KnownWord],
                               acts: (String) -> Bool) -> Verdict {
        var best: [String: Candidate] = [:]
        var near: [(score: Double, word: String, meaning: String)] = []
        for (text, run, extra) in found {
            for known in words where fits(run.word, known.text) {
                let (cost, weak) = distance(run.word, known.text)
                let total = cost + extra + (known.describes ? describing : 0)
                near.append((total / Double(known.text.count), known.text, known.meaning))
                guard total <= offerLimit(known.text), weak <= 2 else { continue }
                if let held = best[known.meaning], held.cost <= total { continue }
                var phrase = text
                phrase.replaceSubrange(run.range, with: known.text)
                best[known.meaning] = Candidate(word: known.text, phrase: phrase, from: text, cost: total, weak: weak)
            }
        }
        let ranked = best.values.sorted { ($0.cost, $0.weak, $0.word) < ($1.cost, $1.weak, $1.word) }
        guard let winner = ranked.first else {
            var seen: Set<String> = []
            var nearest: [String] = []
            for one in near.sorted(by: { $0.score < $1.score }) where one.score <= 0.75 && seen.insert(one.meaning).inserted {
                nearest.append(one.word)
                if nearest.count == 3 { break }
            }
            return .unknown(nearest: nearest)
        }
        // Reserve one place for each vocabulary when a local reading
        // competes with a general one. Give the instrument up to one
        // ordinary substitution of leeway. "mite" can still be pitch
        // beside mute, but "revers" is too far from release to block reverb.
        let own = Set(words.lazy.filter(\.own).map(\.text))
        if let local = ranked.first(where: { own.contains($0.word) }),
           let general = ranked.first(where: { !own.contains($0.word) }),
           general.cost - local.cost < margin, local.cost - general.cost <= 1 + 1e-9 {
            let pair = [local.word, general.word]
            let rest = ranked.filter { !pair.contains($0.word) && $0.cost - winner.cost < margin }
            return .choices(pair + rest.prefix(1).map(\.word))
        }
        let close = ranked.dropFirst().filter { $0.cost - winner.cost < margin }
        if close.isEmpty == false { return .choices(([winner] + close).prefix(3).map(\.word)) }
        let clear = winner.cost <= clearLimit(winner.word, weak: winner.weak) + 1e-9
        if clear, acts(winner.phrase) == false || (winner.cost <= 0.6 && winner.weak == 0) { return .corrected(winner) }
        return .choices([winner.word])
    }

    /// A reading that could be the word at all: not much shorter (no more than two letters dropped, and most of the
    /// word there), nor much longer.
    static func fits(_ read: String, _ word: String) -> Bool {
        read.count >= 2 && word.count >= 2 && read.count >= word.count - 2 && Double(read.count) >= 0.6 * Double(word.count)
            && read.count <= word.count + max(2, word.count / 2)
    }

    /// How near a reading must be to be taken as the word: one cheap change for four letters or fewer, a little more
    /// for five, and three tenths of a change a letter from six. A change that is no handwriting confusion only from
    /// six letters, one, and with no more than one cheap change besides it ("alter" is filter; "kitten" is offered).
    static func clearLimit(_ word: String, weak: Int = 0) -> Double {
        let limit = word.count <= 4 ? 0.6 : (word.count == 5 ? 1.0 : 0.3 * Double(word.count))
        switch weak {
        case 0: return limit
        case 1 where word.count >= 6: return min(limit, 1.6)
        default: return -1
        }
    }

    /// How near a reading must be to be offered as the word.
    static func offerLimit(_ word: String) -> Double { max(0.9, 0.45 * Double(word.count)) }

    // MARK: The distance

    /// Letters that look alike in handwriting, both ways, and what reading one for the other costs.
    static let alike: [Character: [Character: Double]] = {
        var table: [Character: [Character: Double]] = [:]
        for (a, b, cost) in [("f", "t", 0.3), ("l", "t", 0.4), ("i", "l", 0.3), ("i", "1", 0.3), ("l", "1", 0.3), ("a", "o", 0.3),
                             ("r", "n", 0.4), ("e", "c", 0.4), ("g", "9", 0.4), ("o", "0", 0.2)] as [(Character, Character, Double)] {
            table[a, default: [:]][b] = cost
            table[b, default: [:]][a] = cost
        }
        return table
    }()
    /// Letters read as other letters: what was read, what was written, and the cost.
    static let alikeRuns: [(read: [Character], written: [Character], cost: Double)] = [
        (["m"], ["r", "n"], 0.3), (["r", "n"], ["m"], 0.3), (["h"], ["l", "l"], 0.4), (["l", "l"], ["h"], 0.4),
    ]
    /// A letter of the word missing from the reading.
    static let dropped = 0.6
    /// A letter read twice.
    static let doubled = 0.3
    /// Two neighbouring letters read the other way round.
    static let swapped = 0.6

    /// How far `read` is from `word`, both lower case, and how many of the changes are no handwriting confusion.
    public static func distance(_ read: String, _ word: String) -> (cost: Double, weak: Int) {
        let r = Array(read.lowercased()), w = Array(word.lowercased())
        let n = r.count, m = w.count
        var cost = [[Double]](repeating: [Double](repeating: .infinity, count: m + 1), count: n + 1)
        var weak = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
        cost[0][0] = 0
        func relax(_ i: Int, _ j: Int, _ c: Double, _ k: Int) {
            if c < cost[i][j] - 1e-9 || (abs(c - cost[i][j]) < 1e-9 && k < weak[i][j]) {
                cost[i][j] = c
                weak[i][j] = k
            }
        }
        for i in 0...n {
            for j in 0...m {
                let here = cost[i][j], k = weak[i][j]
                guard here.isFinite else { continue }
                if i < n {
                    // A letter too many: cheap when it repeats its neighbour.
                    let repeats = (i > 0 && r[i] == r[i - 1]) || (i + 1 < n && r[i] == r[i + 1])
                    relax(i + 1, j, here + (repeats ? doubled : 1), k + (repeats ? 0 : 1))
                }
                if j < m { relax(i, j + 1, here + dropped, k) }
                if i < n, j < m {
                    if r[i] == w[j] {
                        relax(i + 1, j + 1, here, k)
                    } else if let alike = alike[r[i]]?[w[j]] {
                        relax(i + 1, j + 1, here + alike, k)
                    } else {
                        relax(i + 1, j + 1, here + 1, k + 1)
                    }
                }
                if i + 1 < n, j + 1 < m, r[i] == w[j + 1], r[i + 1] == w[j], r[i] != r[i + 1] {
                    relax(i + 2, j + 2, here + swapped, k)
                }
                for run in alikeRuns where i + run.read.count <= n && j + run.written.count <= m
                    && Array(r[i..<(i + run.read.count)]) == run.read && Array(w[j..<(j + run.written.count)]) == run.written {
                    relax(i + run.read.count, j + run.written.count, here + run.cost, k)
                }
            }
        }
        return (cost[n][m], weak[n][m])
    }
}

extension WordCorrection {
    /// The table's words (`SummonLexicon.ideas`), each meaning its idea and what it summons there: "lpf" is one
    /// filter and "filter" both, so a reading between them is a choice.
    public static let tableWords: [KnownWord] = SummonLexicon.ideas.flatMap { idea in
        idea.words.map { word in
            let targets = SummonLexicon.targets(for: SummonLexicon.Match(idea: idea, word: word, distance: 0))
            return KnownWord(word, meaning: "summon:\(idea.name):" + targets.map(\.rawValue).joined(separator: ","),
                             describes: SummonLexicon.describes(word))
        }
    }
}

extension SummonLexicon {
    /// Whether a word of the table only describes a sound ("darker", "softer", "punchy") rather than naming an
    /// effect or a control ("filter", "decay", "reverb"): its idea's first word, a target's own name and the names of
    /// effects are names; the rest describe.
    public static func describes(_ word: String) -> Bool {
        let word = normalized(word)
        guard let idea = ideas.first(where: { $0.words.contains(word) }) else { return false }
        if idea.words.first == word || ControlTarget(rawValue: word) != nil { return false }
        return ["reverb", "echo", "volume", "lowpass", "highpass", "cutoff", "release", "pitch", "distortion"].contains(word) == false
    }
}
