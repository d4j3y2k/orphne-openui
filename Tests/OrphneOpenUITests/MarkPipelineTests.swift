import Foundation
import Testing
@testable import OrphneOpenUI

// The pipeline against the toy instrument and a recorded transport. No network and no model.

@MainActor
@Suite struct MarkPipelineTests {
    /// A refinement of the template's `r7`: the same name, marks, span and variable.
    static let upgrade = """
        r7 = Stutter(["m7"], "roll into the turnaround", hats, 7, 8, $roll)
        root = Patch([], [], [], [r7], [])
        """

    /// A pipeline with the patient timing, unless a test is about the timing: a busy machine never takes its writer
    /// for a slow one.
    func make(_ transport: (any ModelTransport)?, timing: MarkPipeline.Timing = .patient) throws -> (MarkPipeline, ProgramStore, ToyInstrument, EventLog) {
        let (store, toy) = try toyStore()
        let log = EventLog()
        let pipeline = MarkPipeline(store: store, api: toy, transport: transport, timing: timing, emit: log.record)
        return (pipeline, store, toy, log)
    }

    /// How many pieces of the writer's reply have been shown.
    func shown(_ log: EventLog) -> Int {
        log.events.count(where: { if case .chunk = $0 { true } else { false } })
    }

    /// With no writer set up, a mark still works: the template's reading plays from the next beat.
    @Test func withNoKeyEverythingWorksThroughW0() async throws {
        let (pipeline, store, toy, log) = try make(nil)
        let outcome = await pipeline.run(Requests.roll)
        #expect(outcome == .onDevice(reason: nil))
        #expect(log.tags == ["start on iPad", "done $roll", "done r7", "done root", "gate ✓", "applied nextBeat"])
        #expect(store.versions.count == 2 && store.current.author == .onDevice)
        #expect(toy.history.last?.moment == .nextBeat)
        #expect(toy.liveHits().contains { $0.sub == 2 })
    }

    /// Streamed chunks give statement events in order, and the template is live before the writer answers.
    @Test func aStreamedPatchArrivesInOrderAndUpgradesTheReadingByName() async throws {
        let transport = RecordedTransport(modelName: "fake-model", replies: [pieces(Self.upgrade)], delay: .milliseconds(30))
        let (pipeline, store, toy, log) = try make(transport)
        let outcome = await pipeline.run(Requests.roll)
        #expect(outcome == .written(by: "fake-model"))
        #expect(log.tags == [
            "start on iPad", "done $roll", "done r7", "done root", "gate ✓", "applied nextBeat",
            "start fake-model", "done r7", "done root", "gate ✓", "applied nextBar",
        ])
        // The chunks are reported as they came, and together they are the reply.
        let chunks = log.events.compactMap { if case .chunk(let text) = $0 { text } else { nil } }
        #expect(chunks == pieces(Self.upgrade))
        // r7 is complete before root starts to arrive in full: its event sits between chunks, not after them.
        let firstDone = try #require(log.events.firstIndex { if case .statementComplete("r7", _, _) = $0 { true } else { false } })
        let lastChunk = try #require(log.events.lastIndex { if case .chunk = $0 { true } else { false } })
        let w2Done = try #require(log.events[(firstDone + 1)...].firstIndex { if case .statementComplete("r7", _, _) = $0 { true } else { false } })
        #expect(w2Done < lastChunk)

        // Two versions, one gesture: the template at the next beat, the refinement at the next bar. (Required, so that a
        // writer that fell back ends the test here and does not index past the versions.)
        try #require(store.versions.map(\.author) == [.preset, .onDevice, .model("fake-model")])
        #expect(store.versions[1].group == store.versions[2].group)
        #expect(toy.history.suffix(2).map(\.moment) == [.nextBeat, .nextBar])
        #expect(store.program.contains("roll into the turnaround") && store.program.contains("$roll = 3"))
        #expect(store.undo() && store.program == ProgramText.join(ProgramText.statements(in: Programs.a)))

        // The writer was told what is already playing, and was sent the library's prompt.
        let request = try #require(transport.requests.first)
        #expect(request.system == OrphneLibrary.systemPrompt)
        #expect(request.turns.count == 1)
        #expect(request.turns[0].text.contains("Mark m7: roll on hat, beats 7–8."))
        #expect(request.turns[0].text.contains(#"r7 = Stutter(["m7"], "roll these hits", hats, 7, 8, $roll)"#))
        #expect(request.turns[0].text.contains("Write r7 again as a Stutter with the same marks, span and lane"))
        #expect(request.turns[0].text.contains("Keep $roll as its amount and do not re-declare it"))
        #expect(request.turns[0].text.contains("Hits under the mark, as lane beat (loudness): hat 6.98 (0.78), hat 7.54 (0.36), hat 7.76 (0.18)."), "\(request.turns[0].text)")
    }

    /// A writer that would take an hour to start falls back to the on-device reading after the stall time, and the
    /// writer is let go of. (Scaled: the stall time is 150 ms here, on the device's own clock.) The test measures no
    /// time, so a busy machine cannot fail it. Were the writer waited for, the time limit would end the test.
    @Test(.timeLimit(.minutes(10))) func aSlowWriterFallsBackToW0() async throws {
        let transport = RecordedTransport(modelName: "slow", replies: [pieces(Self.upgrade)], delay: .seconds(3600))
        let (pipeline, store, toy, log) = try make(transport, timing: .init(stall: .milliseconds(150)))
        let outcome = await pipeline.run(Requests.roll)
        #expect(outcome == .onDevice(reason: "the writer took too long"))
        #expect(transport.cancelled == 1, "the writer is let go of, not left to finish")
        #expect(log.tags == ["start on iPad", "done $roll", "done r7", "done root", "gate ✓", "applied nextBeat", "start slow", "fallback"])
        #expect(store.versions.count == 2 && store.current.author == .onDevice)
        #expect(store.program.contains(#""roll these hits""#))
        #expect(toy.liveHits().contains { $0.sub == 2 })
    }

    /// Keep W2 enabled on both marks and finish the newer stream first. Neither an
    /// old chunk nor the end of the old reply can take over its code card.
    @Test(.timeLimit(.minutes(10))) func independentUpgradesCannotInterleaveTheCardOrOverwriteANewerReading() async throws {
        struct Held: ModelTransport {
            typealias Reply = AsyncThrowingStream<String, Error>
            let modelName = "held"
            let calls: AsyncStream<Reply.Continuation>.Continuation
            func stream(_ request: WriterRequest) -> Reply {
                Reply { calls.yield($0) }
            }
        }
        let (calls, incoming) = AsyncStream<Held.Reply.Continuation>.makeStream()
        defer { incoming.finish() }
        var streams = calls.makeAsyncIterator()
        let (pipeline, store, _, log) = try make(nil)
        pipeline.transport = Held(calls: incoming)
        let first = pipeline.begin(Requests.roll)
        let old = Task { await first() }
        let early = try #require(await streams.next())
        defer { early.finish() }
        let second = pipeline.begin(Requests.writtenRoll("m6"))
        #expect(store.versions.compactMap(\.mark) == ["m7", "m6"])
        #expect(store.config.ops.first { $0.id == "r6" }?.action == .stutter(rate: 3))
        let new = Task { await second() }
        let late = try #require(await streams.next())
        late.yield(#"r6 = Stutter(["m6"], "fill the gap", kick, 2, 3, $roll2)"# + "\nroot = Patch([], [], [], [r6], [])")
        late.finish()
        #expect(await new.value == .written(by: "held"))
        let version = store.current
        let events = log.events
        early.yield(Self.upgrade)
        early.finish()
        #expect(await old.value == .onDevice(reason: "stale"))
        #expect(store.current == version && log.events == events)
        #expect(pipeline.undo())
        #expect(store.config.ops.map(\.id) == ["r7"])
        #expect(CodeViewState.replay(log.events).rows.contains { $0.name == "r7" })
    }

    /// A stream that starts and then goes quiet is a stall too: the watchdog gives up on the writer once it has sent
    /// nothing for the stall time, and not before, and lets it go. The watch's clock moves only when the test moves it.
    @Test(.timeLimit(.minutes(10))) func aWriterThatStopsMidReplyFallsBack() async throws {
        let clock = ManualClock()
        let transport = ScriptedTransport(modelName: "stalls", pieces: ["r7 = Stutter([\"m7\"], ", "\"roll\", hats"], ends: false)
        let (pipeline, store, _, log) = try make(transport, timing: .init(clock: clock.stallClock))
        let run = Task { await pipeline.run(Requests.roll) }
        while shown(log) < 2 { try await Task.sleep(for: .milliseconds(5)) }
        // Quiet for less than the stall time: two looks later, the writer is still waited for.
        clock.advance(by: .seconds(3))
        try await clock.waitForReads(2)
        #expect(log.tags.last == "start stalls" && transport.cancelled == 0)
        // Quiet for longer: the watchdog fires.
        clock.advance(by: .seconds(2))
        #expect(await run.value == .onDevice(reason: "the writer took too long"))
        #expect(transport.cancelled == 1, "the writer is let go of, not left to finish")
        #expect(log.tags.last == "fallback" && store.versions.count == 2)
    }

    /// A reply that ended whole is kept, however late the pipeline gets to its end. The whole reply is in the stream
    /// before it is read, and the reader is held as it shows the last piece: an hour passes on the watch's clock, and
    /// 100 ms on the device's, so the watchdog usually looks before the reader reaches the reply's end. That look finds
    /// the writer late, but the reader's turn is already queued: it reaches the end before the watchdog looks again,
    /// and once the reply has ended the watchdog cannot give up on it.
    @Test(.timeLimit(.minutes(10))) func aReplyThatEndedWholeIsKept_howeverLateItsEndIsRead() async throws {
        let clock = ManualClock()
        let reply = pieces(Self.upgrade)
        let transport = ScriptedTransport(modelName: "fake-model", pieces: reply, ends: true)
        let (store, toy) = try toyStore()
        let log = EventLog()
        let pipeline = MarkPipeline(store: store, api: toy, transport: transport, timing: .init(clock: clock.stallClock)) { event in
            log.record(event)
            guard case .chunk = event, self.shown(log) == reply.count else { return }
            clock.advance(by: .seconds(3600))
            Thread.sleep(forTimeInterval: 0.1)
        }
        #expect(await pipeline.run(Requests.roll) == .written(by: "fake-model"))
        #expect(clock.now >= .seconds(3600), "the hour passed before the reply's end was read")
        #expect(transport.cancelled == 0)
        #expect(Array(log.tags.dropFirst(6)) == ["start fake-model", "done r7", "done root", "gate ✓", "applied nextBar"])
        #expect(store.versions.map(\.author) == [.preset, .onDevice, .model("fake-model")])
        #expect(store.program.contains("roll into the turnaround"))
    }

    /// A rejected patch gets one repair turn with the gate's own messages, and the lines already written count.
    @Test func oneRepairTurnAccumulates() async throws {
        let wrong = """
            $build = 0
            r7 = Stutter(["m7"], "roll harder as it builds", hats, 7, 9, @Round($roll + 2 * $build))
            build = Fader("Build", "drive", $build, hats)
            root = Patch([], [], [], [r7], [build])
            """
        let fix = #"r7 = Stutter(["m7"], "roll harder as it builds", hats, 7, 8, @Round($roll + 2 * $build))"#
        let transport = RecordedTransport(modelName: "fake-model", replies: [pieces(wrong), pieces(fix)])
        let (pipeline, store, _, log) = try make(transport)
        let outcome = await pipeline.run(Requests.roll)
        #expect(outcome == .written(by: "fake-model"))
        #expect(Array(log.tags.dropFirst(6)) == [
            "start fake-model", "done $build", "done r7", "done build", "done root", "gate ✗",
            "repair 1", "done r7", "gate ✓", "applied nextBar",
        ])
        #expect(store.program.contains("build = Fader") && store.program.contains("hats, 7, 8, @Round"))
        // The repair turn carries the first answer and the gate's reason. (Required, so that a writer that fell back ends
        // the test here and does not index past the requests or turns.)
        try #require(transport.requests.count == 2)
        let turns = transport.requests[1].turns
        try #require(turns.map(\.role) == [.user, .assistant, .user])
        #expect(turns[1].text == wrong)
        #expect(turns[2].text.contains("past the loop end") || turns[2].text.contains("outside"), "\(turns[2].text)")
    }

    /// Two failures: the on-device reading stays, and the program holds nothing of the writer's.
    @Test func aSecondFailureKeepsTheOnDeviceReading() async throws {
        let wrong = #"r7 = Stutter(["m7"], "roll", hats, 7, 9, $roll)"#
        let transport = RecordedTransport(modelName: "fake-model", replies: [[wrong]])
        let (pipeline, store, _, log) = try make(transport)
        let outcome = await pipeline.run(Requests.roll)
        guard case .onDevice(let reason?) = outcome else { Issue.record("\(outcome)"); return }
        #expect(reason.contains("r7"))
        #expect(Array(log.tags.dropFirst(6)) == ["start fake-model", "done r7", "gate ✗", "repair 1", "done r7", "gate ✗", "fallback"])
        #expect(store.versions.count == 2 && store.program.contains(#""roll these hits", hats, 7, 8"#))
        #expect(transport.requests.count == 2)
    }

    /// A last statement that is cut off is left out, and what was whole still counts.
    @Test func aCutOffLastStatementIsSkipped() async throws {
        let cut = #"r7 = Stutter(["m7"], "roll into the turn", hats, 7, 8, $roll)"# + "\n" + #"extra = Fader("Cut o"#
        let transport = RecordedTransport(modelName: "fake-model", replies: [pieces(cut)])
        let (pipeline, store, _, log) = try make(transport)
        let outcome = await pipeline.run(Requests.roll)
        #expect(Array(log.tags.dropFirst(6)) == ["start fake-model", "done r7", "gate ✓", "applied nextBar"])
        #expect(outcome == .written(by: "fake-model"))
        #expect(store.program.contains("roll into the turn") && !store.program.contains("extra"))
        #expect(transport.requests.count == 1)
    }

    /// A statement that is wrong by itself is reported the moment it is whole, before the stream ends.
    @Test func aBadEnumIsReportedAsSoonAsItsStatementCompletes() async throws {
        let wrong = """
            indigo = Ink("indigo", "loudness", 0, 1)
            r7 = Stutter(["m7"], "roll into the turn", hats, 7, 8, $roll)
            """
        let transport = RecordedTransport(modelName: "fake-model", replies: [pieces(wrong), [#"indigo = Ink("indigo", "open", 0, 1)"#]])
        let (pipeline, _, _, log) = try make(transport)
        await pipeline.run(Requests.roll)
        let bad = try #require(log.events.firstIndex { if case .statementComplete("indigo", _, let issues) = $0 { !issues.isEmpty } else { false } })
        let lastChunk = try #require(log.events.firstIndex { if case .repairStarted = $0 { true } else { false } })
        #expect(bad < lastChunk - 2)
        guard case .statementComplete(_, _, let issues) = log.events[bad] else { return }
        #expect(issues.first?.path == "/target", "\(issues)")
        #expect(Array(log.tags.dropFirst(6)) == ["start fake-model", "bad indigo", "done r7", "gate ✗", "repair 1", "done indigo", "gate ✓", "applied nextBar"])
    }

    /// The performer's hands win: a moved fader keeps its value through the upgrade, and an undone reading
    /// drops it.
    @Test func thePerformersHandsWin() async throws {
        let transport = RecordedTransport(modelName: "fake-model", replies: [["$roll = 2\n"] + pieces(Self.upgrade)], delay: .milliseconds(120))
        let (pipeline, store, toy, _) = try make(transport)
        async let outcome = pipeline.run(Requests.roll)
        try await Task.sleep(for: .milliseconds(30))
        #expect(store.setValue(.number(6), for: "$roll"))   // dragged while the writer is still answering
        #expect(await outcome == .written(by: "fake-model"))
        #expect(store.value(of: "$roll") == .number(6))
        #expect(store.config.ops.first?.action == .stutter(rate: 6))
        #expect(toy.live == store.config)

        let late = RecordedTransport(modelName: "fake-model", replies: [pieces(Self.upgrade)], delay: .milliseconds(120))
        let (second, store2, _, log2) = try make(late)
        let before = store2.program
        async let dropped = second.run(Requests.roll)
        try await Task.sleep(for: .milliseconds(30))
        #expect(store2.undo())   // the reading is undone before the writer answers
        #expect(await dropped == .unchanged(reason: "undone"))
        #expect(log2.tags.last == "dropped" && store2.program == before && store2.versions.count == 1)
    }

    /// A reply that only repeats root changes nothing: the on-device reading stays, and the writer is not
    /// credited with a version.
    @Test func aPatchThatChangesNothingIsNotAnUpgrade() async throws {
        let (pipeline, store, toy, log) = try make(RecordedTransport(modelName: "fake-model", replies: [["root = Patch([hats, kick], [indigo], [], [r7], [])"]]))
        let applies = toy.history.count
        #expect(await pipeline.run(Requests.roll) == .onDevice(reason: "the writer changed nothing"))
        #expect(Array(log.tags.dropFirst(6)) == ["start fake-model", "done root", "gate ✓", "fallback"])
        #expect(store.versions.count == 2 && toy.history.count == applies + 1)
    }

    /// A refinement may refine, not replace: a different reading of the mark, or a deletion, waits.
    @Test func aBiggerChangeIsHeld() async throws {
        let replace = """
            r7 = Repeat(["m7"], "repeat the last beat", hats, 7, 8)
            root = Patch([], [], [], [r7], [])
            """
        let (pipeline, store, _, log) = try make(RecordedTransport(modelName: "fake-model", replies: [[replace]]))
        let outcome = await pipeline.run(Requests.roll)
        #expect(outcome == .onDevice(reason: "it reads the mark as something other than Stutter"))
        #expect(log.tags.last == "held" && store.program.contains("Stutter"))

        let (deleting, store2, _, log2) = try make(RecordedTransport(modelName: "fake-model", replies: [["indigo = null\n" + Self.upgrade]]))
        await deleting.run(Requests.roll)
        #expect(log2.tags.last == "held" && store2.program.contains("indigo = Ink"))
    }

    @Test func cancelledGhostDropsALateWriterReply() async throws {
        let box = Requests.writtenRoll("m1", confidence: 0.4)
        let patch = """
            r1 = Repeat(["m1"], "repeat bar 1", hats, 0, 4)
            root = Patch([], [], [], [r1], [])
            """
        let (pipeline, store, toy, log) = try make(RecordedTransport(modelName: "fake-model", replies: [pieces(patch)]))
        let original = toy.liveHits()
        #expect(await pipeline.run(box, isPending: { false }) == .unchanged(reason: "cancelled"))
        #expect(store.versions.count == 1 && log.tags.last == "dropped")
        #expect(toy.liveHits() == original)
    }

    /// A mark no template reads waits for the writer; with no writer, nothing changes.
    @Test func aMarkOnlyTheWriterCanRead() async throws {
        let box = Requests.writtenRoll("m1", confidence: 0.4)
        let (alone, store, _, log) = try make(nil)
        #expect(await alone.run(box) == .unchanged(reason: "no reading"))
        #expect(log.tags == ["start on iPad", "rejected"] && store.versions.count == 1)

        let patch = """
            r1 = Repeat(["m1"], "repeat bar 1", hats, 0, 4)
            root = Patch([], [], [], [r1], [])
            """
        let (pipeline, store2, _, log2) = try make(RecordedTransport(modelName: "fake-model", replies: [pieces(patch)]))
        #expect(await pipeline.run(box) == .written(by: "fake-model"))
        #expect(log2.tags == ["start fake-model", "done r1", "done root", "gate ✓", "applied nextBar"])
        #expect(store2.program.contains("r1 = Repeat"))
    }
}

@Suite struct MarkPromptTests {
    /// A mark that crosses lanes is described lane by lane, and a template reads it on its first lane.
}
