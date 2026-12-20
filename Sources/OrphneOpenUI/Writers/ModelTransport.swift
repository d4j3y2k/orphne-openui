import Foundation

// The seam to a model that writes patches. The pipeline only ever sees text arriving; which provider and model
// sends it is a transport's business, so switching either is a change of one value.

/// One turn of the conversation a writer is sent.
public struct WriterTurn: Sendable, Equatable, Codable {
    /// Who said the turn.
    public enum Role: String, Sendable, Codable { case user, assistant }
    /// Who said it.
    public var role: Role
    /// What was said.
    public var text: String

    /// A turn of `text` by `role`.
    public init(_ role: Role, _ text: String) {
        self.role = role
        self.text = text
    }
}

/// What a writer is sent: the system prompt and the turns so far.
public struct WriterRequest: Sendable, Equatable {
    /// The system prompt.
    public var system: String
    /// The conversation so far: the request, then any reply and repair turns.
    public var turns: [WriterTurn]
    /// How hard to think about this request, in the provider's own word ("none", "low"), or nil for the
    /// transport's setting. A word's panel asks for the least: it is short, and the performer is waiting.
    public var effort: String?
    /// The most the reply may hold, or nil for the transport's own limit.
    public var maxOutputTokens: Int?

    /// A request with the transport's own effort and limit unless given.
    public init(system: String, turns: [WriterTurn], effort: String? = nil, maxOutputTokens: Int? = nil) {
        self.system = system
        self.turns = turns
        self.effort = effort
        self.maxOutputTokens = maxOutputTokens
    }
}

/// What one reply cost, as its provider counted it.
public struct WriterUsage: Sendable, Equatable {
    /// Input tokens.
    public var input: Int
    /// How much of the input the provider had kept from an earlier request (prompt caching).
    public var cached: Int
    /// Output tokens, thinking included.
    public var output: Int
    /// How much of the output was thinking that is never sent.
    public var reasoning: Int

    /// Token counts as the provider reported them.
    public init(input: Int, cached: Int, output: Int, reasoning: Int) {
        self.input = input
        self.cached = cached
        self.output = output
        self.reasoning = reasoning
    }
}

/// A model that streams its reply as text.
public protocol ModelTransport: Sendable {
    /// The name the code view shows as the author (`gpt-5.6-terra`).
    var modelName: String { get }
    /// The reply, piece by piece as it arrives. Cancelling the consuming task stops the request.
    func stream(_ request: WriterRequest) -> AsyncThrowingStream<String, Error>
}

/// Why a writer gave no usable reply. `description` is one plain sentence for the code view; it never holds a key.
public enum WriterError: Error, Equatable, CustomStringConvertible {
    case noKey
    case http(status: Int, code: String?, message: String)
    case refused(String)
    case incomplete(String)
    case network(String)
    /// Nothing arrived for the stall time, or the whole reply took too long.
    case timedOut
    case empty

    public var description: String {
        switch self {
        case .noKey: "no API key is saved"
        case .http(let status, let code, let message):
            switch (status, code) {
            case (401, _): "the key was rejected (401)"
            case (404, "model_not_found"): "this key cannot use that model (404)"
            case (429, "insufficient_quota"), (429, "credit_balance_exhausted"): "the key has no API credit (429)"
            case (429, _): "rate limit (429)"
            default: "API error \(status)\(code.map { " \($0)" } ?? ""): \(message)"
            }
        case .refused(let reason): "the model declined: \(reason)"
        case .incomplete(let reason): "the reply stopped early (\(reason))"
        case .network(let reason): "couldn't reach the API (\(reason))"
        case .timedOut: "the writer took too long"
        case .empty: "the model wrote nothing"
        }
    }
}

/// A transport that replays a recorded reply: for the package's demo and its tests. No network, no key.
public struct RecordedTransport: ModelTransport {
    /// The name the code view shows as the patch's author.
    public var modelName: String
    /// One list of chunks per call, in order: the first answer, then the repair. The last list repeats.
    public var replies: [[String]]
    /// The wait before the first chunk of each reply.
    public var delay: Duration
    /// The wait between chunks.
    public var chunkDelay: Duration
    private let calls = CallCounter()

    /// A transport that sends `replies`, one list of chunks per call.
    public init(modelName: String = "recorded", replies: [[String]], delay: Duration = .zero, chunkDelay: Duration = .zero) {
        self.modelName = modelName
        self.replies = replies
        self.delay = delay
        self.chunkDelay = chunkDelay
    }

    /// The requests this transport has been sent, oldest first.
    public var requests: [WriterRequest] { calls.requests }

    /// How many replies were let go of before their end: their reader stopped listening (the pipeline fell back,
    /// or the word was taken away), and the rest was never sent. Inside the module, for the tests.
    var cancelled: Int { calls.cancelled }

    public func stream(_ request: WriterRequest) -> AsyncThrowingStream<String, Error> {
        let index = calls.record(request)
        let chunks = replies.isEmpty ? [] : replies[min(index, replies.count - 1)]
        let (delay, chunkDelay, calls) = (delay, chunkDelay, calls)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    if delay > .zero { try await Task.sleep(for: delay) }
                    for chunk in chunks {
                        if chunkDelay > .zero { try await Task.sleep(for: chunkDelay) }
                        try Task.checkCancellation()
                        continuation.yield(chunk)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { termination in
                if case .cancelled = termination { calls.cancel() }
                task.cancel()
            }
        }
    }

    private final class CallCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [WriterRequest] = []
        private var stopped = 0
        var requests: [WriterRequest] { lock.withLock { all } }
        var cancelled: Int { lock.withLock { stopped } }
        func cancel() { lock.withLock { stopped += 1 } }
        func record(_ request: WriterRequest) -> Int {
            lock.withLock {
                all.append(request)
                return all.count - 1
            }
        }
    }
}
