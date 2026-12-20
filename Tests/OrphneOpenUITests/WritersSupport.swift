import Foundation
@testable import OrphneOpenUI

/// The demo canvas's marks as requests, with the geometry a recognizer would have measured.
enum Requests {
    static func request(_ id: String, _ geometry: MarkGeometry, confidence: Double = 0.93) -> MarkRequest {
        MarkRequest(mark: ToyInstrument.demoCanvas.mark(id: id)!, geometry: geometry, confidence: confidence)
    }

    static func writtenRoll(_ id: String, confidence: Double = 1) -> MarkRequest {
        MarkRequest(mark: ToyInstrument.demoCanvas.mark(id: id)!, geometry: .unknown, confidence: confidence, word: "roll")
    }
    static let roll = writtenRoll("m7")
    /// m7: a zigzag over the last beat of the hats.
    static let zigzag = request("m7", .zigzag(turns: 5, height: 0.6))
    /// m6: an X over beats 2-3 of the kick.
    static let x = request("m6", .x(crossing: MarkTarget(x: 0, y: 0, beat: 2.5, lane: "kick", blockIDs: [])))
    /// m5: a circle round the first kick.
    static let circle = request("m5", .circle(dashes: []))
    /// m4: a falling line over beats 6-8, hats first.
    static let fade = request("m4", .line(slopePerBeat: -0.35, startValue: 0.9, endValue: 0.2))
    /// m3: a wavy line over bar 2 of the hats.
    static let wave = request("m3", .wave(amplitude: 0.2, wavelengthBeats: 1))
}

/// A store over the toy instrument, playing program A.
@MainActor
func toyStore(_ program: String = Programs.a) throws -> (store: ProgramStore, toy: ToyInstrument) {
    let toy = ToyInstrument.demo()
    return (try ProgramStore(program: program, api: toy, section: UUID()), toy)
}

/// Collects a pipeline's events.
@MainActor
final class EventLog {
    var events: [PipelineEvent] = []
    func record(_ event: PipelineEvent) { events.append(event) }

    /// The events without the text chunks, as short tags: easier to compare in order.
    var tags: [String] {
        events.compactMap { event in
            switch event {
            case .patchStarted(_, _, let author, _): "start \(author.label)"
            case .chunk: nil
            case .statementComplete(let name, _, let issues): issues.isEmpty ? "done \(name)" : "bad \(name)"
            case .gateResult(let passed, _, _): passed ? "gate ✓" : "gate ✗"
            case .repairStarted(let n): "repair \(n)"
            case .fallback: "fallback"
            case .held: "held"
            case .applied(_, let moment): "applied \(moment.rawValue)"
            case .rejected: "rejected"
            case .dropped: "dropped"
            case .undone: "undo"
            case .restored: "restored"
            case .evaluated: "evaluated"
            case .controlMoved(let variable, _): "moved \(variable)"
            case .following(let variable, _): "following \(variable)"
            }
        }
    }
}

/// Splits text into pieces of `size` characters, as a stream would deliver it.
func pieces(_ text: String, size: Int = 7) -> [String] {
    var out: [String] = []
    var rest = Substring(text)
    while !rest.isEmpty {
        out.append(String(rest.prefix(size)))
        rest = rest.dropFirst(size)
    }
    return out
}

func jsonBytes<T: Encodable>(_ value: T) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return try encoder.encode(value)
}

/// A clock for the pipeline's stall watch that moves only when the test moves it, so a busy machine is never taken
/// for a slow writer. `reads` counts the times it has been read: once it has been read twice more after the test
/// moved it, the watchdog has looked at the new time twice, which is when it would give up.
final class ManualClock: @unchecked Sendable {
    private let lock = NSLock()
    private var time = Duration.zero
    private var count = 0

    /// The time, read as the pipeline reads it.
    var now: Duration { lock.withLock { count += 1; return time } }
    /// How many times the time has been read.
    var reads: Int { lock.withLock { count } }
    /// The clock, for `MarkPipeline.Timing(clock:)`.
    var stallClock: MarkPipeline.StallClock { MarkPipeline.StallClock { [self] in now } }

    func advance(by step: Duration) { lock.withLock { time += step } }

    /// Returns once the time has been read `more` times after this call.
    func waitForReads(_ more: Int) async throws {
        let seen = reads
        while reads < seen + more { try await Task.sleep(for: .milliseconds(5)) }
    }
}

extension MarkPipeline.StallClock {
    /// A clock that never moves.
    static let stopped = MarkPipeline.StallClock { .zero }
}

extension MarkPipeline.Timing {
    /// The product's lengths on a clock that never moves: no writer is given up on for time, however busy the
    /// machine. For the tests that are not about timeouts.
    static let patient = MarkPipeline.Timing(clock: .stopped)
}

/// A writer whose pieces are all in the stream before anyone reads them. With `ends`, its reply then ends; without,
/// it goes quiet until it is let go of. `cancelled` counts the replies let go of before their end.
final class ScriptedTransport: ModelTransport, @unchecked Sendable {
    let modelName: String
    let pieces: [String]
    let ends: Bool
    private let lock = NSLock()
    private var stopped = 0

    init(modelName: String, pieces: [String], ends: Bool) {
        self.modelName = modelName
        self.pieces = pieces
        self.ends = ends
    }

    var cancelled: Int { lock.withLock { stopped } }

    func stream(_ request: WriterRequest) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            continuation.onTermination = { [self] termination in
                if case .cancelled = termination { lock.withLock { stopped += 1 } }
            }
            for piece in pieces { continuation.yield(piece) }
            if ends { continuation.finish() }
        }
    }
}
