import Foundation

// From one drawn mark to a swapped program:
//
//   mark ─► W0 template ─► gate ─► live at the next beat            (always, no model)
//        └► W2 cloud writer, streamed ─► gate ─► live at the next bar, refining W0's statement by name
//                 └ fail: one repair turn ─► else W0's reading stays
//                 └ nothing arrives for 4 s: W0's reading stays
//
//   word ─► the table knows it ─► its panel ─► gate ─► live at the next beat      (no model)
//        └► it does not ─► W2 writes the panel, streamed ─► gate ─► live at the next beat
//                 └ each fader that passes the gate on its own is shown as its line arrives (`preview`):
//                   seen, not yet heard or playable. The whole reply is what is gated and applied.
//                 └ fail: one repair turn ─► else nothing changes, and the nearest known word is offered
//                 └ offline, or no writer: the same offer, at once
//
// Every step reports through one event stream, which is all the live code view needs.

/// A word's panel as far as its writer has got: the controls whose lines have arrived and pass the gate, in a
/// panel of the word's. It is for showing only. Nothing of it is in the program, heard or undoable until the
/// whole reply has passed and been applied.
public struct PanelPreview: Sendable, Equatable {
    /// The word's own mark.
    public var mark: String
    /// The panel as it would be with these controls: its name is the one the finished panel takes.
    public var panel: FreehandConfig.Panel
    /// The controls whose lines have arrived and pass the gate, in order.
    public var controls: [LiveControl]
}

/// Takes one drawn mark or written word to a live program, as the diagram above shows: a template first, the
/// cloud writer when there is one, every patch through the gate, and every step reported as a `PipelineEvent`.
/// One pipeline per `ProgramStore`.
@MainActor
public final class MarkPipeline {
    /// How long a writer may take.
    public struct Timing: Sendable, Equatable {
        /// How long the cloud writer may send nothing, before its first text or between pieces, before the
        /// on-device reading is kept instead.
        public var stall: Duration = .seconds(4)
        /// The longest a whole reply may take.
        public var total: Duration = .seconds(20)
        /// How long the writer of a word's panel may take to start. Longer than `stall`: there is no on-device
        /// reading to fall back on, and the word shows that it is being written.
        public var wordStart: Duration = .seconds(12)
        /// The clock a writer's stall watch measures these on: the device's own, or one a test moves by hand. (A
        /// word's router is timed by `stall` on the device's own clock.)
        public var clock: StallClock = .continuous

        /// The standard timing, or your own.
        public init(stall: Duration = .seconds(4), total: Duration = .seconds(20), wordStart: Duration = .seconds(12),
                    clock: StallClock = .continuous) {
            self.stall = stall
            self.total = total
            self.wordStart = wordStart
            self.clock = clock
        }
    }

    /// Where a writer's stall watch reads the time: how long it has been since a moment of the clock's own choosing.
    /// The device's monotonic clock, unless a test gives one that moves only when the test moves it, so that a busy
    /// machine is never taken for a slow writer.
    public struct StallClock: Sendable, Equatable {
        private final class Source: Sendable {
            let now: @Sendable () -> Duration
            init(_ now: @escaping @Sendable () -> Duration) { self.now = now }
        }
        private let source: Source

        /// A clock that reads `now`: the time since a moment of its own choosing, never going back.
        public init(_ now: @escaping @Sendable () -> Duration) { source = Source(now) }

        /// The time on this clock.
        public var now: Duration { source.now() }

        /// The device's monotonic clock.
        public static let continuous: StallClock = {
            let origin = ContinuousClock.now
            return StallClock { origin.duration(to: .now) }
        }()

        /// Two clocks are the same clock when they read the same source.
        public static func == (lhs: StallClock, rhs: StallClock) -> Bool { lhs.source === rhs.source }
    }

    /// How a mark ended.
    public enum Outcome: Sendable, Equatable {
        /// A cloud writer's patch is live (over the template's, if there was one).
        case written(by: String)
        /// The template's reading is live and no cloud patch was used. `reason` is nil when no writer was asked.
        case onDevice(reason: String?)
        /// Nothing changed.
        case unchanged(reason: String)
    }

    /// The most statements a refinement may change before it waits for the performer.
    public static let upgradeLimit = 4

    /// The program this pipeline patches.
    public let store: ProgramStore
    /// The cloud writer, or nil: everything then works through the templates alone.
    public var transport: (any ModelTransport)?
    /// True while the device has no network: the cloud writer is not tried, however it is set up.
    public var isOffline = false
    /// Picks targets for a written word the table does not know, or nil: such a word then summons nothing.
    public var router: (any SummonRouter)?
    /// Whether the instrument plays a fader on this target yet, for this lane or (nil) with no lane. Nil: every
    /// target it accepts. A writer is only offered what would be heard, so a word never summons a silent fader.
    public var plays: (@MainActor (ControlTarget, String?) -> Bool)?
    /// Whether a text is a word in its own right (see `SummonLexicon.match`). The app passes its spelling checker.
    public var isRealWord: (@Sendable (String) -> Bool)?
    /// How long a writer may take.
    public var timing: Timing
    /// The system prompt the cloud writer gets for a drawn mark.
    public var system: String
    /// The system prompt for a written word's panel: the small one, the same for every word.
    public var panelSystem: String = OrphneLibrary.panelPrompt
    /// How hard a writer is asked to think about a word's panel, in its provider's word, or nil for the
    /// transport's own setting. `WriterConfiguration.wordEffort` is the least its provider takes.
    public var wordEffort: String?
    /// The most a word's reply may hold, or nil for the transport's own limit. A panel is some 200 tokens.
    public var wordMaxOutputTokens: Int?
    /// The panels writers are writing now, as far as each has got, by the mark of its word. See `PanelPreview`.
    /// Two words can be written at once (a word's writer is not waited for before the next mark is read): each
    /// has its own, and one word finishing leaves the other's alone.
    public private(set) var previews: [String: PanelPreview] = [:]
    /// The preview that changed last, if it is still there: for a caller that follows one word.
    public var preview: PanelPreview? { previewed.flatMap { previews[$0] } }
    private var previewed: String?
    /// Told each time a word's preview changes: its mark, and the preview as it is now, or nil once it is gone.
    public var onPreview: (@MainActor (String, PanelPreview?) -> Void)?

    private func setPreview(_ next: PanelPreview?, for mark: String) {
        guard previews[mark] != next else { return }
        previews[mark] = next
        previewed = mark
        onPreview?(mark, next)
    }

    /// What one word's journey left to say, kept by its mark (`notes`): two words written at once do not say
    /// each other's.
    public struct SummonNotes: Sendable, Equatable {
        /// The patch that went live, for a word from the table: what it summoned and, with a number, what it set.
        public var summon: SummonPatch?
        /// The faders that went against the word and were turned round (`SummonDirection`).
        public var turned: [SummonDirection.Turned] = []
        /// The faders that named a lane on something that is the whole canvas's (`SummonLanes`).
        public var widened: [SummonLanes.Widened] = []
        /// What a word that could not be written is told, with the nearest known word.
        public var offer: SummonOffer?
    }

    /// Each word's notes since its last `beginSummon`, by mark. `lastSummon`, `lastTurned`, `lastWidened` and
    /// `lastOffer` are the same things for whichever word wrote them last.
    public private(set) var notes: [String: SummonNotes] = [:]

    /// A word's notes, taken: they are forgotten here.
    public func takeNotes(for mark: String) -> SummonNotes { notes.removeValue(forKey: mark) ?? SummonNotes() }
    private let api: any FreehandInstrumentAPI
    private let gate: Gate
    private let send: (PipelineEvent) -> Void
    // Only the latest patch may stream into the single code card. In particular,
    // a late chunk, failure or timeout must not paint over another mark or undo.
    private var generation = 0

    private func emit(_ event: PipelineEvent) {
        switch event {
        case .patchStarted, .undone: generation += 1
        default: break
        }
        send(event)
    }

    /// A pipeline that patches `store`'s program for the instrument `api`. With no `transport`, only templates
    /// write. `emit` gets every event.
    public init(store: ProgramStore, api: any FreehandInstrumentAPI, transport: (any ModelTransport)? = nil, timing: Timing = Timing(),
                system: String = OrphneLibrary.systemPrompt, gate: Gate = Gate(), emit: @escaping (PipelineEvent) -> Void) {
        self.store = store
        self.api = api
        self.transport = transport
        self.timing = timing
        self.system = system
        self.gate = gate
        self.send = emit
    }

    /// Reads one mark, waiting for the optional writer. A pending ghost may be dismissed while it answers.
    @discardableResult
    public func run(_ request: MarkRequest, isPending: @escaping @MainActor () -> Bool = { true }) async -> Outcome {
        await begin(request, isPending: isPending)()
    }

    /// Apply the template synchronously, then finish the reading independently of the local mark queue.
    /// Capture the writer and the exact program it saw before another mark can change either one.
    public func begin(_ request: MarkRequest, isPending: @escaping @MainActor () -> Bool = { true }) -> @MainActor () async -> Outcome {
        // No fallback writer for unrequested geometry, even when online.
        guard request.isWrittenRoll else { return { .unchanged(reason: "no written instruction") } }
        let section = store.section
        let canvas = api.describe(section: section)
        let mark = request.mark.id
        let group = store.newGroup()

        // W0: the template, applied at once.
        var applied: TemplatePatch?
        if let template = W0Templates.patch(for: request, program: store.program, canvas: canvas, limits: gate.limits) {
            emit(.patchStarted(mark: mark, title: request.title, author: .onDevice, base: store.program))
            for statement in ProgramText.statements(in: template.text) {
                emit(.statementComplete(name: statement.name, text: statement.text, issues: []))
            }
            let result = store.submit(template.text, author: .onDevice, mark: mark, group: group, at: template.moment)
            emit(.gateResult(passed: result.passed, issues: result.issues, kept: result.keptInRoot))
            if result.passed {
                emit(.applied(version: store.current.id, moment: template.moment))
                applied = template
            } else {
                emit(.rejected(reason: result.messages.first ?? "the on-iPad reading did not pass"))
            }
        }

        // W2: the cloud writer, when there is one and it can be reached. Offline there is nothing to wait for:
        // the card says at once that the on-iPad reading is the one in use.
        if transport != nil, isOffline, applied != nil {
            emit(.fallback(reason: "offline"))
            return { .onDevice(reason: "offline") }
        }
        guard let transport, !isOffline else {
            if applied != nil { return { .onDevice(reason: nil) } }
            emit(.patchStarted(mark: mark, title: request.title, author: .onDevice, base: store.program))
            emit(.rejected(reason: transport == nil ? "no on-iPad reading for this mark, and no writer is set up"
                                                   : "no on-iPad reading for this mark, and the iPad is offline"))
            return { .unchanged(reason: "no reading") }
        }
        let base = store.program
        emit(.patchStarted(mark: mark, title: request.title, author: .model(transport.modelName), base: base))
        let first = MarkPrompt.request(request, program: base, state: store.state, canvas: canvas,
                                       hits: api.preview(store.config, section: section), applied: applied, limits: gate.limits)
        return { [self, generation, applied] in
            await upgrade(transport, first: first, generation: generation, mark: mark, group: group,
                          applied: applied, base: base, isPending: isPending)
        }
    }

    private func upgrade(_ transport: any ModelTransport, first: String, generation: Int, mark: String, group: Int,
                         applied: TemplatePatch?, base: String, isPending: () -> Bool) async -> Outcome {
        func superseded() -> Outcome? {
            // A newer patch owns the code view. Do not send even a dropped event to it.
            if self.generation != generation {
                return applied == nil ? .unchanged(reason: "stale") : .onDevice(reason: "stale")
            }
            guard applied != nil || isPending() else {
                emit(.dropped(reason: "the ghost was cancelled"))
                return .unchanged(reason: "cancelled")
            }
            if applied != nil, !store.holds(group: group) {
                emit(.dropped(reason: "the reading was undone"))
                return .unchanged(reason: "undone")
            }
            guard store.program == base else {
                emit(.dropped(reason: "the program changed while the writer was answering"))
                return applied == nil ? .unchanged(reason: "stale") : .onDevice(reason: "stale")
            }
            return nil
        }
        if let stale = superseded() { return stale }
        var turns = [WriterTurn(.user, first)]
        var replies: [String] = []
        var reason = ""
        for attempt in 0...1 {
            let reply: String
            do {
                reply = try await streamReply(transport, WriterRequest(system: system, turns: turns),
                                              generation: generation, base: base, earlier: replies)
            } catch {
                if let stale = superseded() { return stale }
                reason = (error as? WriterError)?.description ?? "the writer stopped"
                break
            }
            if let stale = superseded() { return stale }
            replies.append(reply)
            // A statement the reply was cut off in is left out; the whole ones still count.
            let patch = ProgramText.accumulate(replies).filter(\.isComplete)
            if let applied, let held = Self.heldReason(patch, refining: applied) {
                emit(.held(reason: held))
                return .onDevice(reason: held)
            }
            let before = store.current.id
            let result = store.submit(ProgramText.join(patch), author: .model(transport.modelName), mark: mark, group: group, at: .nextBar)
            emit(.gateResult(passed: result.passed, issues: result.issues, kept: result.keptInRoot))
            if result.passed {
                guard store.current.id != before else {
                    // A patch that leaves the program as it is: say so, and claim nothing for the writer.
                    let same = "the writer changed nothing"
                    emit(applied == nil ? .rejected(reason: same) : .fallback(reason: same))
                    return applied == nil ? .unchanged(reason: same) : .onDevice(reason: same)
                }
                emit(.applied(version: store.current.id, moment: .nextBar))
                return .written(by: transport.modelName)
            }
            reason = result.messages.first ?? "the patch did not pass"
            guard attempt == 0 else { break }
            emit(.repairStarted(1))
            turns += [WriterTurn(.assistant, reply), WriterTurn(.user, MarkPrompt.repair(result.messages))]
        }
        if applied != nil {
            emit(.fallback(reason: reason))
            return .onDevice(reason: reason)
        }
        emit(.rejected(reason: reason))
        return .unchanged(reason: reason)
    }

    // MARK: Summon

    /// The patch of the last summon that went live: what it summoned and, with a written number, what it set.
    /// Nil after one that changed nothing, and after a panel a writer wrote.
    public private(set) var lastSummon: SummonPatch?
    /// The faders of the last written word's panel that went against the word and were turned round
    /// (`SummonDirection`). Empty when the writer had them right, which is the usual case.
    public private(set) var lastTurned: [SummonDirection.Turned] = []
    /// The faders of the last written word's panel that named a lane on something that is the whole canvas's,
    /// and had it taken off (`SummonLanes`).
    public private(set) var lastWidened: [SummonLanes.Widened] = []
    /// What the last word that could not be written is told, with the nearest known word. Nil otherwise.
    public private(set) var lastOffer: SummonOffer?

    /// A written word with no mark beside it: its panel of controls, live from the next beat.
    ///
    /// A word the table knows never calls a model. Another word goes to the cloud writer, which writes the
    /// panel (`SummonPrompt`); with no writer, to the router if there is one, which only picks targets. With
    /// neither, or offline, nothing changes and `lastOffer` holds what to say.
    @discardableResult
    public func summon(_ request: SummonRequest) async -> Outcome {
        await beginSummon(request)()
    }

    /// Evaluate the new panel and the removal together, including for a
    /// writer's probes. Re-reading a live word already has its own slot.
    private func panelPatch(_ text: String, mark: String) -> (text: String, message: String, keeping: (() -> Bool) -> Bool)? {
        guard store.config.panels.count >= gate.limits.maxPanels,
              !store.config.panels.contains(where: { $0.marks.contains(mark) }),
              let plan = store.panelOverflow?() else { return nil }
        guard let removal = W0Templates.remove([plan.panel], program: store.program) else {
            return (text, plan.message, { _ in false })
        }
        let deletions = ProgramText.statements(in: removal).filter(\.isDeletion)
        return (ProgramText.join(deletions) + "\n" + text, plan.message, plan.keeping)
    }

    private func submitPanel(_ text: String, author: PatchAuthor, mark: String) -> GateResult {
        func commit(_ patch: String) -> GateResult {
            store.submit(patch, author: author, mark: mark, group: store.newGroup(), at: .nextBeat)
        }
        guard let plan = panelPatch(text, mark: mark) else { return commit(text) }
        // No writes to the host until the entire swap passes. One version
        // lets undo restore the previous panel along with its old controls.
        var result = gate.check(plan.text, base: store.program, state: store.state, api: api, section: store.section)
        if result.passed {
            if plan.keeping({
                result = commit(plan.text)
                return result.passed
            }) { return result }
        } else if !result.issues.allSatisfy({ $0.code == "cap" }) {
            return result
        }
        result.config = nil
        result.issues = [GateIssue(step: .values, code: "cap", message: plan.message)]
        return result
    }

    /// The first half of `summon`, done at once: a known word's panel is live when this returns, and an unknown
    /// word's writer has been started. The second half waits for the writer and need not hold up the next mark.
    ///
    /// - Parameter isPending: false once the performer has taken the word away; its panel is then not applied.
    public func beginSummon(_ request: SummonRequest, isPending: @escaping @MainActor () -> Bool = { true }) -> @MainActor () async -> Outcome {
        lastSummon = nil
        lastOffer = nil
        lastTurned = []
        lastWidened = []
        notes[request.mark.id] = SummonNotes()
        let word = SummonLexicon.normalized(request.word)
        let known = request.setting != nil || SummonLexicon.match(request.word, isRealWord: isRealWord) != nil
        guard !known, word.count >= 3, router == nil || transport != nil else {
            return { [self] in await self.summonFromTable(request) }
        }
        guard let transport else {
            lastOffer = SummonOffer(mark: request.mark.id, word: word, why: .noWriter, closest: SummonLexicon.closest(to: word))
            notes[request.mark.id]?.offer = lastOffer
            return { .unchanged(reason: "no controls for \"\(word)\"") }
        }
        let author = PatchAuthor.model(transport.modelName)
        emit(.patchStarted(mark: request.mark.id, title: request.title, author: author, base: store.program))
        func refuse(_ why: SummonOffer.Why, _ reason: String) -> @MainActor () async -> Outcome {
            lastOffer = SummonOffer(mark: request.mark.id, word: word, why: why, closest: SummonLexicon.closest(to: word))
            notes[request.mark.id]?.offer = lastOffer
            emit(.rejected(reason: reason))
            return { .unchanged(reason: reason) }
        }
        if isOffline && !transport.writesWordsOffline { return refuse(.offline, "the iPad is offline, and \"\(word)\" needs the cloud writer") }

        let section = store.section
        let canvas = Gate.Canvas(api: api, section: section)
        let statements = ProgramText.statements(in: store.program)
        let laneStatement = request.lane.flatMap { W0Templates.laneStatement(for: $0, in: statements) }
        // Names: p9 for mark m9, and every new name ends in 9. A panel this word already has is replaced by name.
        let digits = String(request.mark.id.filter(\.isNumber))
        let earlier = statements.first { ProgramText.arguments(of: $0.expression, callee: "Panel")?.first == "[\"\(request.mark.id)\"]" }
        let panel = earlier?.name ?? W0Templates.fresh("p\(digits)", taken: Set(statements.map(\.name)))
        var suffix = digits
        for letter in ["", "b", "c", "d", "e", "f"] {
            suffix = digits + letter
            if !statements.contains(where: { $0.name.hasSuffix(suffix) && $0.name != panel }) { break }
        }
        // Only what the instrument would take on a fader here is offered: each choice is tried alone first.
        var refusal: String?
        let choices = SummonPrompt.choices(for: request, program: store.program, canvas: canvas, config: store.config,
                                           hits: api.preview(store.config, section: section), canvasControls: api.canvasControls(section: section, under: request.mark))
            .filter { choice in
                guard plays?(choice.target, choice.wide ? nil : request.lane) ?? true else { return false }
                guard earlier == nil else { return true }
                let on = choice.wide ? "" : (laneStatement.map { ", \($0)" } ?? "")
                let probe = "$probe\(suffix) = \(format(choice.value))\nprobe\(suffix) = Panel([\"\(request.mark.id)\"], \"\(word)\", "
                    + "[Fader(\"Probe\", \"\(choice.target.rawValue)\", $probe\(suffix)\(on))])\nroot = \(OrphneLibrary.rootName)([], [], [], [], [probe\(suffix)])"
                let text = panelPatch(probe, mark: request.mark.id)?.text ?? probe
                let result = gate.check(text, base: store.program, state: store.state, api: api, section: section)
                if !result.passed, refusal == nil { refusal = result.messages.first }
                return result.passed
            }
        guard !choices.isEmpty else {
            let reason = refusal ?? "there is nothing here for a fader to drive"
            return refuse(.failed(reason), reason)
        }
        let first = SummonPrompt.request(request, panel: panel, suffix: suffix, choices: choices, laneStatement: laneStatement)
        let writer = transport.forPanel(.init(request: request, panel: panel, suffix: suffix, choices: choices, laneStatement: laneStatement))
        return { [self, generation] in
            await write(writer, first: first, request: request, panel: panel, suffix: suffix, earlier: earlier?.name, choices: choices,
                        generation: generation, isPending: isPending)
        }
    }

    /// The second half of a word's journey to a writer: the reply streams into the code view, is held to
    /// `SummonRules` and the gate, and gets one repair turn. The patch only adds, so it does not matter that
    /// the program moved on while it was being written: it is applied to the program as it is then.
    private func write(_ transport: any ModelTransport, first: String, request: SummonRequest, panel: String, suffix: String, earlier: String?,
                       choices: [SummonPrompt.Choice], generation started: Int, isPending: @escaping @MainActor () -> Bool) async -> Outcome {
        let word = SummonLexicon.normalized(request.word)
        let author = PatchAuthor.model(transport.modelName)
        var generation = started
        var turns = [WriterTurn(.user, first)]
        var replies: [String] = []
        var reason = ""
        let mark = request.mark.id
        defer { setPreview(nil, for: mark) }
        for attempt in 0...1 {
            // What is shown while the reply arrives: each control that passes the gate in a panel of those so far.
            // A word written again over its own panel shows nothing early: its panel is on screen already.
            let existing = Set(ProgramText.statements(in: store.program).map(\.name))
            var states: [ProgramStatement] = [], shown: [ProgramStatement] = []
            setPreview(nil, for: mark)
            func show(_ statement: ProgramStatement) {
                guard earlier == nil, isPending(), statement.name != "root", !statement.isDeletion, !existing.contains(statement.name) else { return }
                if statement.isState {
                    states.append(statement)
                    return
                }
                let isPanel = statement.name == panel && ProgramText.arguments(of: statement.expression, callee: "Panel") != nil
                // Only what the panel may hold is shown: a Fader on a target that was offered (`SummonRules`).
                guard isPanel || ProgramText.arguments(of: statement.expression, callee: "Fader") != nil,
                      SummonRules.offered(statement.expression, choices: choices).isEmpty else { return }
                var controls = shown.map(\.text)
                if isPanel {
                    controls.append(statement.text)
                } else {
                    controls.append(statement.text)
                    controls.append("\(panel) = Panel([\"\(request.mark.id)\"], \"\(word)\", [\((shown + [statement]).map(\.name).joined(separator: ", "))])")
                }
                let used = states.filter { state in controls.contains { $0.contains(state.name) } }.map(\.text)
                let text = (used + controls + ["root = \(OrphneLibrary.rootName)([], [], [], [], [\(panel)])"]).joined(separator: "\n")
                let probe = panelPatch(text, mark: mark)?.text ?? text
                let result = gate.check(probe, base: store.program, state: store.state, api: api, section: store.section)
                guard result.passed, let config = result.config, let found = config.panels.first(where: { $0.id == panel }) else { return }
                if !isPanel { shown.append(statement) }
                // A fader that holds its variable through an expression stands where the variable does.
                let holds = result.program.map { gate.live($0, canvas: Gate.Canvas(api: api, section: store.section)).holds } ?? [:]
                var values: [String: Double] = [:]
                for state in states { values[state.name] = Double(state.expression) }
                setPreview(PanelPreview(mark: mark, panel: found,
                                       controls: ProgramStore.controls(of: config, holds: holds, values: values).filter { $0.panel == panel }), for: mark)
            }
            let reply: String
            do {
                reply = try await streamReply(transport, WriterRequest(system: panelSystem, turns: turns, effort: wordEffort, maxOutputTokens: wordMaxOutputTokens),
                                              generation: generation, base: store.program, earlier: replies, word: true, isPending: isPending,
                                              onStatement: show)
            } catch {
                // Taken away while it was being written: the reply was stopped there, and nothing more is said.
                guard isPending() else {
                    if self.generation == generation { emit(.dropped(reason: "the word was taken away")) }
                    return .unchanged(reason: "cancelled")
                }
                reason = (error as? WriterError)?.description ?? "the writer stopped"
                break
            }
            replies.append(reply)
            guard isPending() else {
                if self.generation == generation { emit(.dropped(reason: "the word was taken away")) }
                return .unchanged(reason: "cancelled")
            }
            var patch = ProgramText.accumulate(replies).filter(\.isComplete)
            if self.generation != generation {
                // Another patch has had the code card since: this one is shown whole, now that it is ready.
                emit(.patchStarted(mark: request.mark.id, title: request.title, author: author, base: store.program))
                generation = self.generation
                for statement in patch { emit(.statementComplete(name: statement.name, text: statement.text, issues: [])) }
            }
            let program = ProgramText.statements(in: store.program)
            var messages = SummonRules.issues(in: patch, request: request, panel: panel, suffix: suffix, program: program, choices: choices)
            if messages.isEmpty {
                // A fader on something that is the whole canvas's names no lane: the room is every instrument's.
                var (unlaned, widened) = SummonLanes.widened(patch, request: request, choices: choices)
                // SCOPE: a word for several instruments has each of its own faders once for each of them.
                let spread = self.spread(unlaned, request: request, panel: panel)
                if !widened.isEmpty || spread != unlaned {
                    unlaned = spread
                    if self.generation == generation {
                        for statement in unlaned where patch.first(where: { $0.name == statement.name }) != statement {
                            emit(.statementComplete(name: statement.name, text: statement.text, issues: []))
                        }
                    }
                    patch = unlaned
                }
                lastWidened = widened
                notes[mark, default: SummonNotes()].widened = widened
                // The panel this word had goes with the variables only it used, unless the new one takes a name back.
                var lines: [String] = []
                if let earlier, let old = program.first(where: { $0.name == earlier }) {
                    lines = W0Templates.variables(usedOnlyBy: old, in: program).filter { name in !patch.contains { $0.name == name } }.map { "\($0) = null" }
                }
                // A fader that goes against its word is turned round before anything is applied: "Underwater" up
                // closes the filter. The gate then holds the panel as it will be played.
                let written = patch
                let (righted, turned) = SummonDirection.corrected(patch, word: word, choices: choices) { values in
                    var state = store.state
                    for (name, value) in values { state[name] = .number(value) }
                    let text = (lines + [ProgramText.join(written)]).joined(separator: "\n")
                    let probe = panelPatch(text, mark: mark)?.text ?? text
                    let tried = gate.check(probe, base: store.program, state: state, api: api, section: store.section)
                    guard tried.passed, let config = tried.config else { return nil }
                    return Dictionary(config.controls.map { ($0.id, $0.value) }, uniquingKeysWith: { first, _ in first })
                }
                if !turned.isEmpty {
                    patch = righted
                    if self.generation == generation {
                        for statement in righted where written.first(where: { $0.name == statement.name }) != statement {
                            emit(.statementComplete(name: statement.name, text: statement.text, issues: []))
                        }
                    }
                }
                lastTurned = turned
                notes[mark, default: SummonNotes()].turned = turned
                let result = submitPanel((lines + [ProgramText.join(patch)]).joined(separator: "\n"), author: author, mark: mark)
                emit(.gateResult(passed: result.passed, issues: result.issues, kept: result.keptInRoot))
                if result.passed {
                    emit(.applied(version: store.current.id, moment: .nextBeat))
                    return .written(by: transport.modelName)
                }
                messages = result.issues
            } else {
                emit(.gateResult(passed: false, issues: messages, kept: []))
            }
            reason = messages.first?.description ?? "the panel did not pass"
            guard attempt == 0 else { break }
            emit(.repairStarted(1))
            turns += [WriterTurn(.assistant, reply), WriterTurn(.user, MarkPrompt.repair(messages.map(\.description)))]
        }
        if self.generation == generation { emit(.rejected(reason: reason)) }
        lastOffer = SummonOffer(mark: request.mark.id, word: word, why: .failed(reason), closest: SummonLexicon.closest(to: word))
        notes[mark, default: SummonNotes()].offer = lastOffer
        return .unchanged(reason: reason)
    }

    /// A word the table knows, or one for the router.
    private func summonFromTable(_ request: SummonRequest) async -> Outcome {
        let section = store.section
        let canvas = Gate.Canvas(api: api, section: section)
        let word = SummonLexicon.normalized(request.word)
        // Where the word is: a word over one part of a lane (a track's block) starts its faders where that part's stand.
        let own = api.canvasControls(section: section, under: request.mark)
        func patch(_ targets: [ControlTarget]?) -> SummonPatch? {
            W0Templates.summon(for: request, targets: targets, program: store.program, canvas: canvas, config: store.config,
                               hits: api.preview(store.config, section: section), canvasControls: own, isRealWord: isRealWord)
        }
        var author = PatchAuthor.onDevice
        var summoned = patch(nil)
        if summoned == nil, request.setting == nil, SummonLexicon.match(request.word, isRealWord: isRealWord) == nil, let router, word.count >= 3 {
            // An unknown word: ask the router to choose among what this lane (or any lane) can do.
            author = .model(router.name)
            emit(.patchStarted(mark: request.mark.id, title: request.title, author: author, base: store.program))
            let lanes = request.lane.map { [$0] } ?? canvas.description.lanes.map(\.name)
            let choices = ControlTarget.allCases.filter { target in
                guard target != .velocity else { return false }
                if own.contains(where: { $0.target == target && ($0.lane == nil || $0.lane == request.lane) }) { return true }
                guard !ControlTarget.canvasOnly.contains(target), !ControlTarget.tonalOnly.contains(target) else { return false }
                guard let ink = target.inkTarget else { return true }
                return lanes.contains { (canvas.targets[$0] ?? []).contains(ink) }
            }
            let family = request.lane.flatMap { canvas.description.lane(named: $0)?.family }
            let picked: [ControlTarget]
            do {
                picked = try await Self.withTimeout(timing.stall) { try await router.targets(for: word, lane: request.lane, family: family, choices: choices) }
            } catch {
                let reason = error is CancellationError || (error as? WriterError) == .timedOut ? "no answer for \"\(word)\"" : "could not read \"\(word)\""
                emit(.rejected(reason: reason))
                return .unchanged(reason: reason)
            }
            summoned = patch(picked.filter(choices.contains))
            guard summoned != nil else {
                let reason = "no controls for \"\(word)\""
                emit(.rejected(reason: reason))
                return .unchanged(reason: reason)
            }
        } else {
            guard summoned != nil else { return .unchanged(reason: "no controls for \"\(word)\"") }
            emit(.patchStarted(mark: request.mark.id, title: request.title, author: author, base: store.program))
        }
        guard var summoned else { return .unchanged(reason: "no controls for \"\(word)\"") }
        // SCOPE: a word for several instruments has each of its own faders once for each of them.
        summoned.text = ProgramText.join(spread(ProgramText.statements(in: summoned.text), request: request, panel: summoned.panel))
        for statement in ProgramText.statements(in: summoned.text) {
            emit(.statementComplete(name: statement.name, text: statement.text, issues: []))
        }
        // New controls start where the sound is, so there is nothing to hear and no reason to wait for a bar. A
        // written number is heard from the next beat: that is what "at once" means for something the hand asked for.
        let result = submitPanel(summoned.text, author: author, mark: request.mark.id)
        emit(.gateResult(passed: result.passed, issues: result.issues, kept: result.keptInRoot))
        guard result.passed else {
            let reason = result.messages.first ?? "the panel did not pass"
            emit(.rejected(reason: reason))
            return .unchanged(reason: reason)
        }
        emit(.applied(version: store.current.id, moment: .nextBeat))
        lastSummon = summoned
        notes[request.mark.id, default: SummonNotes()].summon = summoned
        if case .model(let name) = author { return .written(by: name) }
        return .onDevice(reason: nil)
    }

    /// Scribbling a panel out: the panel and its `$variables` go, as one undoable patch. False if `panel` is not
    /// a panel of the live program, or the patch did not pass.
    @discardableResult
    public func dismiss(panel: String) -> Bool {
        guard let found = store.config.panels.first(where: { $0.id == panel }) else { return false }
        return remove([panel], mark: found.marks.first)
    }

    // MARK: Scope

    /// Whether `lane` has `target` of its own: the instrument says so (`canvasControls`), or it is something only
    /// a lane's hits have and the lane takes it. Something the whole canvas has, and the lane does not, is not.
    private func has(_ lane: String, _ target: ControlTarget, controls: [CanvasControl], canvas: Gate.Canvas) -> Bool {
        if controls.contains(where: { $0.target == target && $0.lane == lane }) { return true }
        if controls.contains(where: { $0.target == target && $0.lane == nil }) { return false }
        if ControlTarget.canvasOnly.contains(target) || ControlTarget.tonalOnly.contains(target) { return false }
        guard let ink = target.inkTarget else { return true }
        return (canvas.targets[lane] ?? []).contains(ink)
    }

    /// `patch` with the panel's faders on `lanes` (by name; none is everyone): `SummonLanes.rescoped`, with what
    /// this instrument's lanes have. Nil when a lane is not in the program.
    private func rescoped(_ statements: [ProgramStatement], panel: String, to lanes: [String]) -> [ProgramStatement]? {
        let program = ProgramText.statements(in: store.program)
        let named = lanes.compactMap { lane in W0Templates.laneStatement(for: lane, in: program).map { (lane: lane, statement: $0) } }
        guard named.count == lanes.count else { return nil }
        let controls = api.canvasControls(section: store.section)
        let canvas = Gate.Canvas(api: api, section: store.section)
        return SummonLanes.rescoped(panel: panel, in: statements, to: named.map(\.statement), own: { target, statement in
            named.first { $0.statement == statement }.map { self.has($0.lane, target, controls: controls, canvas: canvas) } ?? false
        }, wide: { target in controls.contains { $0.target == target && $0.lane == nil } })
    }

    /// A word written for several instruments (circled chips): each fader the first of them has of its own is
    /// written for the others too, on the same variable.
    private func spread(_ patch: [ProgramStatement], request: SummonRequest, panel: String) -> [ProgramStatement] {
        // BLOCKS (settings by writing): a written setting names its own lanes, one fader each.
        guard request.setting == nil, request.mark.lanes.count > 1,
              let changes = rescoped(patch, panel: panel, to: request.mark.lanes), !changes.isEmpty else { return patch }
        var out = patch
        for change in changes {
            if let index = out.firstIndex(where: { $0.name == change.name }) {
                if change.expression == "null" { out.remove(at: index) } else { out[index] = change }
            } else if change.expression != "null" {
                out.append(change)
            }
        }
        return out
    }

    /// The tag's tap: a live panel's faders are put on `lanes` (none: everyone), as one undoable step with no
    /// model. Each fader keeps its variable and so its value. False, and nothing changes, when `panel` is not a
    /// live panel, a lane is not in the program, nothing would change, or the patch does not pass.
    @discardableResult
    public func rescope(panel: String, to lanes: [String]) -> Bool {
        guard let found = store.config.panels.first(where: { $0.id == panel }),
              let changes = rescoped(ProgramText.statements(in: store.program), panel: panel, to: lanes), !changes.isEmpty else { return false }
        let mark = found.marks.first
        let whose = lanes.isEmpty ? "everyone" : lanes.joined(separator: " + ")
        emit(.patchStarted(mark: mark ?? panel, title: "\"\(found.title)\" · \(whose)", author: .hand, base: store.program))
        for statement in changes { emit(.statementComplete(name: statement.name, text: statement.text, issues: [])) }
        let result = store.submit(ProgramText.join(changes), author: .hand, mark: mark, group: store.newGroup(), at: .nextBeat)
        emit(.gateResult(passed: result.passed, issues: result.issues, kept: result.keptInRoot))
        if result.passed {
            emit(.applied(version: store.current.id, moment: .nextBeat))
        } else {
            emit(.rejected(reason: result.messages.first ?? "it could not be moved"))
        }
        return result.passed
    }

    // MARK: Cheap mistakes

    /// Restore the code card from the same version the instrument just resumed. Include only
    /// the surviving gesture's statements, with its own live fader positions, for replay.
    @discardableResult
    public func undo(at moment: ApplyMoment = .nextBar) -> Bool {
        guard store.undo(at: moment) else { return false }
        let version = store.current
        let prior = store.versions.last { $0.group != version.group }?.program ?? version.program
        let before = ProgramText.statements(in: prior)
        let lines = ProgramText.statements(in: version.program).filter { !before.contains($0) }
        emit(.undone(version: version.id, statements: lines.map(\.text), state: version.state))
        return true
    }

    /// REDO (Dec 16, one history): the versions an undo removed are live again (`ProgramStore.restore`). The code
    /// view is shown the gesture that is live again, as after an undo that landed on it (`.undone` names the
    /// version that is live now).
    @discardableResult
    public func redo(_ undone: [ProgramStore.Version], at moment: ApplyMoment = .nextBeat) -> Bool {
        guard store.restore(undone, at: moment) else { return false }
        let version = store.current
        let prior = store.versions.last { $0.group != version.group }?.program ?? version.program
        let before = ProgramText.statements(in: prior)
        let lines = ProgramText.statements(in: version.program).filter { !before.contains($0) }
        emit(.undone(version: version.id, statements: lines.map(\.text), state: version.state))
        return true
    }

    /// Scribbling out readings, controls or panels: they go, with what only they used, as one undoable patch.
    /// False if a name is not something the pen made, or the patch did not pass.
    @discardableResult
    public func remove(_ names: [String], mark: String? = nil) -> Bool {
        guard let text = W0Templates.remove(names, program: store.program) else { return false }
        emit(.patchStarted(mark: mark ?? names[0], title: "scribbled out · \(names.joined(separator: ", "))", author: .hand, base: store.program))
        for statement in ProgramText.statements(in: text) {
            emit(.statementComplete(name: statement.name, text: statement.text, issues: []))
        }
        let result = store.submit(text, author: .hand, mark: mark, group: store.newGroup(), at: .nextBeat)
        emit(.gateResult(passed: result.passed, issues: result.issues, kept: result.keptInRoot))
        if result.passed {
            emit(.applied(version: store.current.id, moment: .nextBeat))
        } else {
            emit(.rejected(reason: result.messages.first ?? "it could not be removed"))
        }
        return result.passed
    }

    /// "Read as…": the mark is read again as the shape the performer chose, at once and with no model. The new
    /// reading replaces the old one by name, as one undo step. Nil, and nothing changes, when no template reads
    /// the mark that way or the patch does not pass.
    @discardableResult
    public func reread(_ request: MarkRequest) -> TemplatePatch? {
        let canvas = api.describe(section: store.section)
        let current = store.config.ops.first { $0.marks.contains(request.mark.id) }?.action
        guard let patch = W0Templates.reread(request, program: store.program, canvas: canvas, limits: gate.limits,
                                            current: current) else { return nil }
        emit(.patchStarted(mark: request.mark.id, title: "read as \(request.mark.kind.rawValue) · " + request.title, author: .hand, base: store.program))
        for statement in ProgramText.statements(in: patch.text) {
            emit(.statementComplete(name: statement.name, text: statement.text, issues: []))
        }
        let result = store.submit(patch.text, author: .hand, mark: request.mark.id, group: store.newGroup(), at: patch.moment)
        emit(.gateResult(passed: result.passed, issues: result.issues, kept: result.keptInRoot))
        guard result.passed else {
            emit(.rejected(reason: result.messages.first ?? "it could not be read that way"))
            return nil
        }
        emit(.applied(version: store.current.id, moment: patch.moment))
        return patch
    }

    // MARK: Lanes by name

    /// A written instrument name: the instrument adds the lane, and the program gets its `Lane` line, as one
    /// undoable patch. If the patch does not pass, the lane is taken back. Returns the lane's statement name.
    @discardableResult
    public func addLane(named lane: String, mark: String? = nil) -> String? {
        let section = store.section
        guard api.addableLanes(section: section).contains(lane) else { return nil }
        do {
            try api.addLane(named: lane, section: section)
        } catch {
            return nil
        }
        let instrument = api.describe(section: section).lane(named: lane)
        guard let patch = W0Templates.addLane(named: lane, program: store.program, instrument: instrument) else {
            api.removeLane(named: lane, section: section)
            return nil
        }
        emit(.patchStarted(mark: mark ?? lane, title: "\"\(lane)\" · new lane", author: .onDevice, base: store.program))
        for statement in ProgramText.statements(in: patch.text) {
            emit(.statementComplete(name: statement.name, text: statement.text, issues: []))
        }
        let result = store.submit(patch.text, author: .onDevice, mark: mark, group: store.newGroup(), at: .nextBeat)
        emit(.gateResult(passed: result.passed, issues: result.issues, kept: result.keptInRoot))
        guard result.passed else {
            api.removeLane(named: lane, section: section)
            emit(.rejected(reason: result.messages.first ?? "the lane could not be added"))
            return nil
        }
        emit(.applied(version: store.current.id, moment: .nextBeat))
        return patch.statement
    }

    /// Lanes the canvas has and the program does not know: each gets its `Lane` line, so marks can be read on it.
    /// For a lane the performer added through the instrument's own controls, and for a written lane that stayed
    /// after its line was undone because music had been drawn in it. It is not a step of the performer's, so it
    /// is no undo entry. Returns the lanes adopted.
    @discardableResult
    public func adoptLanes() -> [String] {
        let canvas = api.describe(section: store.section)
        // Pen-up usually finds all instruments already in the program. Index
        // the literal names once, using the same test as laneStatement. Keep
        // addLane's full check against the evolving program for missing names.
        let existing = Set(ProgramText.statements(in: store.program).compactMap {
            ProgramText.arguments(of: $0.expression, callee: "Lane")?.first
        })
        var adopted: [String] = []
        for lane in canvas.lanes where !existing.contains("\"\(lane.name)\"") {
            guard let patch = W0Templates.addLane(named: lane.name, program: store.program, instrument: lane) else { continue }
            if store.amend(patch.text).passed { adopted.append(lane.name) }
        }
        return adopted
    }

    /// Lanes the program knows and the canvas no longer has: their lines go, with everything written on them.
    /// Like `adoptLanes` it is no undo entry, and since the versions before it name a lane the instrument would
    /// now refuse, the undo history ends here. Returns the lanes dropped.
    @discardableResult
    public func dropLanes() -> [String] {
        let onCanvas = Set(api.describe(section: store.section).lanes.map(\.name))
        let gone = store.config.lanes.map(\.name).filter { !onCanvas.contains($0) }
        guard !gone.isEmpty, let patch = W0Templates.dropLanes(gone, program: store.program), store.amend(patch).passed else { return [] }
        store.forgetHistory()
        return gone
    }

    /// Runs `work`, or throws `WriterError.timedOut` when it takes longer than `limit`.
    static func withTimeout<T: Sendable>(_ limit: Duration, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(for: limit)
                throw WriterError.timedOut
            }
            defer { group.cancelAll() }
            return try await group.next()!
        }
    }

    /// Why a refinement of the template's reading must wait for the performer, or nil if it may apply by itself:
    /// it may refine, not replace.
    static func heldReason(_ patch: [ProgramStatement], refining applied: TemplatePatch) -> String? {
        if let deletion = patch.first(where: \.isDeletion) { return "it deletes \(deletion.name)" }
        let changed = patch.filter { $0.name != "root" }
        if changed.count > upgradeLimit { return "it changes \(changed.count) statements" }
        for reading in patch where applied.readings.contains(reading.name) {
            if ProgramText.arguments(of: reading.expression, callee: applied.component) == nil {
                return "it reads the mark as something other than \(applied.component)"
            }
        }
        return nil
    }

    /// Streams one reply, reporting each piece and each statement as it becomes whole. A statement is whole
    /// when the next one starts, or when the reply ends; a last statement that is cut off is left out.
    ///
    /// - Parameter word: the reply is a word's panel, which only adds. It is then read to its end whatever
    ///   happens to the program meanwhile, and stops reporting, not reading, when another patch takes the code
    ///   view; and it may take `timing.wordStart` to begin.
    /// - Parameter isPending: false once the performer has taken the word away. The reply is then stopped where it
    ///   is: no more of it is read, shown in the code view, or paid for.
    /// - Parameter onStatement: told each statement as it becomes whole, whoever has the code view.
    ///
    /// The writer is given up on when it has sent nothing for `timing.stall` (before its first piece, a word's
    /// writer has `wordStart`), or has run for `timing.total`, on `timing.clock`. The watchdog decides that once,
    /// on the second look in a row that finds the writer late, and never after the reply has ended: a reply that
    /// ended whole is kept, however late the pipeline gets to its end.
    private func streamReply(_ transport: any ModelTransport, _ request: WriterRequest, generation: Int, base: String, earlier: [String],
                             word: Bool = false, isPending: (@MainActor () -> Bool)? = nil,
                             onStatement: ((ProgramStatement) -> Void)? = nil) async throws -> String {
        let known = ProgramText.statements(in: base) + earlier.flatMap { ProgramText.statements(in: $0) }
        var text = ""
        var reported = 0
        func report(upTo count: Int, in statements: [ProgramStatement]) {
            while reported < count {
                let statement = statements[reported]
                let issues = gate.issues(in: statement, among: known + statements[..<reported])
                if self.generation == generation { emit(.statementComplete(name: statement.name, text: statement.text, issues: issues)) }
                onStatement?(statement)
                reported += 1
            }
        }
        let watch = StallWatch(stall: timing.stall, total: timing.total, start: word ? transport.wordStart(timing) : timing.stall,
                               clock: timing.clock)
        let stream = transport.stream(request)
        let reader = Task { @MainActor in
            for try await piece in stream {
                if !word { guard self.generation == generation, store.program == base else { throw CancellationError() } }
                if isPending?() == false { throw CancellationError() }
                watch.touch()
                text += piece
                if self.generation == generation { emit(.chunk(piece)) }
                let statements = ProgramText.statements(in: text)
                report(upTo: max(0, statements.count - 1), in: statements)
            }
            // The stream has ended: the reply is whole, unless the watch gave up first and stopped this reader.
            watch.finish()
        }
        let watchdog = Task {
            while !Task.isCancelled {
                try await Task.sleep(for: .milliseconds(20))
                // A word taken away is not waited for, even before its first piece.
                if isPending?() == false || watch.giveUpIfLate() {
                    reader.cancel()
                    return
                }
            }
        }
        defer { watchdog.cancel() }
        let result = await withTaskCancellationHandler {
            await reader.result
        } onCancel: {
            reader.cancel()
        }
        if isPending?() == false { throw CancellationError() }
        // What the watchdog decided, not a second look at the clock: a busy device reads it late, after a reply
        // that ended whole.
        if watch.gaveUp { throw WriterError.timedOut }
        try result.get()
        if !word { guard self.generation == generation, store.program == base else { throw CancellationError() } }
        let statements = ProgramText.statements(in: text)
        report(upTo: statements.last?.isComplete == false ? statements.count - 1 : statements.count, in: statements)
        guard !statements.isEmpty else { throw WriterError.empty }
        return text
    }
}

/// When a stream last sent something, and whether it has been quiet, or running, for too long, on the timing's
/// clock. The watch gives up on a writer at most once, and never after its reply has ended by itself: whichever
/// comes first stands. It takes two late looks in a row: the reader gives up the main actor at every piece, even
/// one that has already arrived, so a look can come between two such pieces after a pause of the device's own. The
/// reader's turn is then already queued, before the next look: it reads on, or reaches the reply's end, first.
private final class StallWatch: @unchecked Sendable {
    private let lock = NSLock()
    private let clock: MarkPipeline.StallClock
    private let start: Duration
    private var last: Duration
    private let stall: Duration
    private let total: Duration
    /// How long the first piece may take.
    private let first: Duration
    private var touched = false
    /// The reply ended by itself.
    private var ended = false
    /// The last look found the writer late.
    private var warned = false
    /// The watch gave up on the writer.
    private var late = false

    init(stall: Duration, total: Duration, start first: Duration, clock: MarkPipeline.StallClock) {
        self.stall = stall
        self.total = total
        self.first = first
        self.clock = clock
        start = clock.now
        last = start
    }

    func touch() {
        lock.withLock {
            last = clock.now
            touched = true
        }
    }

    /// The reply has ended by itself: from now on the watch cannot give up on it.
    func finish() {
        lock.withLock { if !late { ended = true } }
    }

    /// Gives up on the writer when this look and the last both find it quiet, or running, for too long, and its
    /// reply has not ended. True the one time it does.
    func giveUpIfLate() -> Bool {
        lock.withLock {
            guard !ended, !late else { return false }
            let now = clock.now
            let overdue = now - last >= (touched ? stall : first) || now - start >= total
            if overdue, warned { late = true }
            warned = overdue
            return late
        }
    }

    /// Whether the watch gave up on the writer.
    var gaveUp: Bool { lock.withLock { late } }
}
