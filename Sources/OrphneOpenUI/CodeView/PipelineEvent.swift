import Foundation

// The one stream of events a mark's journey produces, whether or not anything is watching. The live code view
// is a pure function of these events, so a recorded stream replays exactly what was seen.

/// Who wrote a patch.
public enum PatchAuthor: Sendable, Equatable, Codable {
    /// A template, on the device (W0).
    case onDevice
    /// A model, by name (W2).
    case model(String)
    /// The performer, through a control or a closed menu.
    case hand
    /// A program that was loaded, not written here.
    case preset

    /// How the card names the author: `on iPad`, the model's name, `hand` or `preset`.
    public var label: String {
        switch self {
        case .onDevice: "on iPad"
        case .model(let name): name
        case .hand: "hand"
        case .preset: "preset"
        }
    }
}

/// One step of a mark's way from a writer to the program, as `MarkPipeline` reports it. Codable, so a session
/// can be recorded and replayed into a `CodeViewState`.
public enum PipelineEvent: Sendable, Equatable, Codable {
    /// A writer starts on a mark. `base` is the program its patch will be merged into.
    case patchStarted(mark: String?, title: String, author: PatchAuthor, base: String)
    /// Text arrived from a streaming writer.
    case chunk(String)
    /// A statement is whole. `issues` are what is wrong with it by itself (shown at once as ✗).
    case statementComplete(name: String, text: String, issues: [GateIssue])
    /// The gate's verdict on the whole patch. `kept` are root items the gate kept that the patch's root left out.
    case gateResult(passed: Bool, issues: [GateIssue], kept: [String])
    /// The writer is asked once more, with the gate's messages.
    case repairStarted(Int)
    /// The cloud writer's patch is not used; the on-device reading stays.
    case fallback(reason: String)
    /// A patch that passed but changes more than an upgrade may: it waits for the performer.
    case held(reason: String)
    /// The patch is the program now, and starts to sound at `moment`.
    case applied(version: Int, moment: ApplyMoment)
    /// Nothing was applied for this mark, and nothing changed.
    case rejected(reason: String)
    /// A reply that arrived after the performer undid or erased the reading. Not used.
    case dropped(reason: String)
    /// The performer went back a gesture. Only restored, still-live statements are shown.
    case undone(version: Int, statements: [String], state: ProgramState)
    /// A song was opened: the program it saved is the program again, with the performer's values. No writer ran.
    case restored(statements: [String], state: ProgramState)
    /// Current computed results by statement name. The source text stays the same.
    case evaluated([String: String])
    /// The performer moved a control. The program text does not change.
    case controlMoved(variable: String, value: ProgramState.Value)
    /// The performer took hold of a control: the card follows its variable. `statements` are the variable's
    /// declaration and every statement that reads it, as they stand in the program.
    case following(variable: String, statements: [String])
}

/// An event with the time it happened, in seconds from the start of the recording.
public struct RecordedEvent: Sendable, Equatable, Codable {
    /// Seconds from the start of the recording.
    public var at: TimeInterval
    /// What happened.
    public var event: PipelineEvent

    /// An event recorded `at` seconds from the start.
    public init(at: TimeInterval, _ event: PipelineEvent) {
        self.at = at
        self.event = event
    }
}
