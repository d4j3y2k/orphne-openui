// Summon, for a word the table does not know: something that picks targets for it. A router never writes program
// text. It makes a closed choice, and the panel is built by the same code as for a known word.

/// Picks the targets a written word asks for.
public protocol SummonRouter: Sendable {
    /// Shown in the code view as the patch's author.
    var name: String { get }

    /// Up to three of `choices` for `word`, most wanted first, or none when the word asks for nothing here.
    ///
    /// - Parameters:
    ///   - lane: the lane the word was written over, or nil for every lane.
    ///   - family: that lane's instrument family ("hat", "kick"), if it has one.
    ///   - choices: what the lane can do. Anything else in the answer is ignored.
    func targets(for word: String, lane: String?, family: String?, choices: [ControlTarget]) async throws -> [ControlTarget]
}

/// A router that answers from a table, for tests and previews. No model is involved.
public struct RecordedRouter: SummonRouter {
    /// The name shown as the patch's author.
    public var name: String
    /// The targets for each word. A word not in the table gets none.
    public var answers: [String: [ControlTarget]]
    /// How long each answer takes.
    public var delay: Duration
    /// Thrown instead of answering, if set.
    public var failure: WriterError?

    /// A router that answers from `answers`.
    public init(name: String = "recorded-router", answers: [String: [ControlTarget]] = [:], delay: Duration = .zero, failure: WriterError? = nil) {
        self.name = name
        self.answers = answers
        self.delay = delay
        self.failure = failure
    }

    /// The table's answer for `word`, after `delay`, or `failure` if it is set.
    public func targets(for word: String, lane: String?, family: String?, choices: [ControlTarget]) async throws -> [ControlTarget] {
        if delay > .zero { try await Task.sleep(for: delay) }
        if let failure { throw failure }
        return answers[word] ?? []
    }
}
