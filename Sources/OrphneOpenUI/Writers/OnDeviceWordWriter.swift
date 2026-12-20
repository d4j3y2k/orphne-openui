import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// The same names and preflighted targets used for the cloud prompt. No prompt parsing and no
/// generated identifiers, lane names or expressions.
struct WordPanelInput: Sendable {
    let request: SummonRequest
    let panel: String
    let suffix: String
    let choices: [SummonPrompt.Choice]
    let laneStatement: String?

    var word: String { SummonLexicon.normalized(request.word) }
}

extension ModelTransport {
    var writesWordsOffline: Bool { self is OnDeviceWordWriter }

    // Guided generation delivers one whole value. Allow a cold model the full reply budget.
    func wordStart(_ timing: MarkPipeline.Timing) -> Duration {
        writesWordsOffline ? timing.total : timing.wordStart
    }

    /// Bind a fresh value per word. A second word can start before the first finishes.
    func forPanel(_ input: WordPanelInput) -> any ModelTransport {
        guard var local = self as? OnDeviceWordWriter else { return self }
        local.panel = input
        return local
    }
}

/// A word-only transport. The model chooses controls, Swift writes their OpenUI Lang, then
/// MarkPipeline handles direction, preview, the gate, placement and undo as for any other writer.
public struct OnDeviceWordWriter: ModelTransport {
    /// The name the code view shows as the patch's author.
    public let modelName = "on-iPad model"

    #if DEBUG && targetEnvironment(simulator)
    /// The rehearsal supplies only the model's choices. Run the actual offline
    /// translation, direction check and gate without requiring Apple Intelligence.
    public static func rehearsalUnderwater() -> Self {
        Self { input in
            guard input.word == "underwater" else { throw WriterError.empty }
            return [.init(label: "Darker", target: "lpf", rises: false, start: 0.4),
                    .init(label: "Room", target: "room", rises: true, start: 0.2)]
        }
    }
    #endif

    /// The on-device writer, or nil where Apple's on-device model cannot be used: no FoundationModels, an OS
    /// before 26, or Apple Intelligence off or not ready.
    public static func available() -> Self? {
        #if canImport(FoundationModels)
        if #available(iOS 26, macOS 26, *), SystemLanguageModel.default.isAvailable {
            return Self(generate: LocalPanel.generate)
        }
        #endif
        return nil
    }

    struct Fader: Sendable {
        let label: String
        let target: String
        let rises: Bool
        /// Initial fraction of the available travel from the current setting toward the chosen end.
        let start: Double
    }

    fileprivate var panel: WordPanelInput? = nil
    let generate: @Sendable (WordPanelInput) async throws -> [Fader]

    init(generate: @escaping @Sendable (WordPanelInput) async throws -> [Fader]) {
        self.generate = generate
    }

    public func stream(_ request: WriterRequest) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            guard let input = panel else {
                continuation.finish(throwing: WriterError.empty)
                return
            }
            let task = Task {
                do {
                    let faders = try await generate(input)
                    try Task.checkCancellation()
                    continuation.yield(try Self.program(input, faders: faders))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static func program(_ input: WordPanelInput, faders: [Fader]) throws -> String {
        let wanted = SummonDirection.wanted(for: input.word)
        var seen = Set<ControlTarget>()
        var selected: [(Fader, SummonPrompt.Choice)] = []
        for fader in faders {
            guard (0.1...0.9).contains(fader.start),
                  let choice = input.choices.first(where: { $0.target.rawValue == fader.target }) else { continue }
            let range = ControlRange.of(choice.target)
            let up = wanted[choice.target].map { $0 > 0 } ?? fader.rises
            // Raising an already full volume control must never restart it at silence.
            guard choice.value != (up ? range.upperBound : range.lowerBound),
                  seen.insert(choice.target).inserted else { continue }
            selected.append((fader, choice))
            if selected.count == 4 { break }
        }
        guard let amount = selected.map({ $0.0.start }).max() else { throw WriterError.empty }

        // One hand controls the whole sound. At the largest requested start, every target has
        // travelled its own fraction. At full travel each stays inside its real range.
        let variable = "$amount\(input.suffix)"
        var lines = ["\(variable) = \(format(amount))"]
        var names: [String] = []
        for (index, pair) in selected.enumerated() {
            let (fader, choice) = pair
            let target = choice.target
            let range = ControlRange.of(target)
            let end = fader.rises ? range.upperBound : range.lowerBound
            var from = choice.value
            // Only a backwards choice can be at this end. Leave it measurable so the pipeline
            // turns it around and records that correction in the code view.
            if end == from { from = fader.rises ? range.lowerBound : range.upperBound }
            let slope = (abs(end - from) * (fader.start / amount)).rounded(toPlaces: 4)
            let line = "\(format(from)) \(fader.rises ? "+" : "-") \(format(slope)) * \(variable)"
            let value = ControlTarget.counted.contains(target) ? "@Round(\(line))" : line
            let lane = choice.wide ? "" : input.laneStatement.map { ", \($0)" } ?? ""
            let name = "sound\(index + 1)x\(input.suffix)"
            let safe = fader.label.filter { $0.isLetter || $0.isNumber || $0 == " " || $0 == "-" }
                .trimmingCharacters(in: .whitespaces)
            let label = index == 0 ? input.word.capitalized : safe.isEmpty ? SummonLexicon.label(for: target) : String(safe.prefix(22))
            names.append(name)
            lines.append("\(name) = Fader(\"\(label)\", \"\(target.rawValue)\", \(value)\(lane))")
        }
        lines.append("\(input.panel) = Panel([\"\(input.request.mark.id)\"], \"\(input.word)\", [\(names.joined(separator: ", "))])")
        lines.append("root = \(OrphneLibrary.rootName)([], [], [], [], [\(input.panel)])")
        return lines.joined(separator: "\n")
    }
}

#if canImport(FoundationModels)
@available(iOS 26, macOS 26, *)
@Generable
private struct LocalFader {
    @Guide(description: "One of the offered target names", .anyOf(ControlTarget.allCases.map(\.rawValue)))
    var target: String
    @Guide(description: "True if more of the requested sound raises this target, false if it lowers it")
    var rises: Bool
    @Guide(description: "Initial fraction of travel toward this end, typically 0.5", .range(0.25...0.8))
    var start: Double
    @Guide(description: "One or two words naming the effect")
    var label: String
}

@available(iOS 26, macOS 26, *)
@Generable
private struct LocalPanel {
    @Guide(description: "Different targets, strongest match first", .count(1...4))
    var faders: [LocalFader]

    static func generate(_ input: WordPanelInput) async throws -> [OnDeviceWordWriter.Fader] {
        let wanted = SummonDirection.wanted(for: input.word)
        let targets = input.choices.map { "\($0.target.rawValue): \(SummonPrompt.note(for: $0.target))" }
        let hints = input.choices.compactMap { choice in
            wanted[choice.target].map { "\($0 > 0 ? "raise" : "lower") \(choice.target.rawValue)" }
        }.prefix(2)
        let suggest = hints.isEmpty ? "" : "Strong matches for this sound: \(hints.joined(separator: ", "))."
        let prompt = """
            Design a music effect for the sound "\(input.word)".
            Pick two or three distinct targets only from the list below, most useful first.
            \(suggest)
            Use moderate changes. Leave volume alone unless requested.
            \(targets.joined(separator: "\n"))
            """
        let session = LanguageModelSession(model: SystemLanguageModel.default)
        let options = GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 240)
        let panel = try await session.respond(to: prompt, generating: Self.self, options: options).content
        return panel.faders.map { .init(label: $0.label, target: $0.target, rises: $0.rises, start: $0.start) }
    }
}
#endif
