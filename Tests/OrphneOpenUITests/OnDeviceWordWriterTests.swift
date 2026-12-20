import Foundation
import Testing
@testable import OrphneOpenUI

@MainActor @Suite struct OnDeviceWordWriterTests {
    private func make(_ writer: OnDeviceWordWriter) throws -> MarkPipeline {
        let own = SummonValueTests.own + [CanvasControl(.lpf, value: 1), CanvasControl(.hpf, value: 0),
                                          CanvasControl(.drive, value: 0), CanvasControl(.level, value: 1)]
        let (pipeline, _, _, _) = try SummonValueTests().make(lane: "hat", own: own)
        pipeline.plays = { target, lane in target == .gain || lane == nil }
        pipeline.transport = writer
        // A busy machine never takes the writer for a slow one.
        pipeline.timing = .patient
        pipeline.isOffline = true
        return pipeline
    }

    private func request(_ word: String) -> SummonRequest {
        SummonRequest(id: "m9", word: word, span: BeatSpan(from: 5, to: 6), lane: "hat")
    }

    @Test func aLinkedPanelUsesOnlyPlayableTargetsAndIsOneUndo() async throws {
        let pipeline = try make(OnDeviceWordWriter { input in
            #expect(input.word == "dreamy")
            #expect(!input.choices.contains { $0.target == .decay })
            return [
                .init(label: "Unsupported", target: "decay", rises: true, start: 0.5),
                .init(label: "Already full", target: "level", rises: true, start: 0.6),
                .init(label: "Wash", target: "room", rises: true, start: 0.6),
                .init(label: "Repeated", target: "room", rises: false, start: 0.2),
                .init(label: "Echo", target: "delay", rises: true, start: 0.3),
                .init(label: "Soft", target: "gain", rises: false, start: 0.2),
                .init(label: "Tone\")\nroot = null", target: "lpf", rises: false, start: 0.4),
                .init(label: "Fifth", target: "drive", rises: true, start: 0.6),
            ]
        })
        let store = pipeline.store
        let before = store.program
        #expect(await pipeline.summon(request("dreamy")) == .written(by: "on-iPad model"))
        #expect(store.config.panels.first?.marks == ["m9"])
        #expect(store.current.moment == .nextBeat)
        #expect(store.current.author == .model("on-iPad model"))
        let controls = store.controls.filter { $0.panel != nil }
        #expect(controls.map(\.follows) == [false, true, true, true])
        #expect(controls.compactMap(\.lane) == ["hat"])
        #expect(!store.program.contains("root = null"))
        let leader = try #require(controls.first)
        #expect(leader.label == "Dreamy" && leader.value == 0.6)
        #expect(abs((leader.drives ?? 0) - 0.68) < 1e-6)
        #expect(store.setValue(.number(1), for: leader.variable))
        #expect(store.controls.first { $0.label == "Echo" }?.value == 0.5)
        #expect(pipeline.undo() && store.program == before)
    }

    @Test func theSharedDirectionCheckTurnsBothBackwardsFaders() async throws {
        let pipeline = try make(OnDeviceWordWriter { _ in
            [.init(label: "Cutoff", target: "lpf", rises: true, start: 0.6),
             .init(label: "Room", target: "room", rises: false, start: 0.4)]
        })
        #expect(await pipeline.summon(request("underwater")) == .written(by: "on-iPad model"))
        #expect(pipeline.lastTurned.map(\.target) == [.lpf, .room])
        let store = pipeline.store
        let leader = try #require(store.controls.first { $0.panel != nil })
        #expect(store.setValue(.number(1), for: leader.variable))
        let high = store.config.controls.filter { $0.panel != nil }.map(\.value)
        #expect(store.setValue(.number(0), for: leader.variable))
        let low = store.config.controls.filter { $0.panel != nil }.map(\.value)
        try #require(low.count == 2 && high.count == 2)
        #expect(high[0] < low[0] && high[1] > low[1])
    }

    /// The on-device writer sends its reply whole, so it has the whole allowance to start, not a word's start time:
    /// here it answers after the watchdog has looked twice, a second past a 10 ms start time. The watch's clock
    /// moves only when the test moves it.
    @Test(.timeLimit(.minutes(10))) func aCompleteLocalReplyMayTakeLongerThanTheCloudsFirstChunk() async throws {
        let clock = ManualClock()
        let pipeline = try make(OnDeviceWordWriter { _ in
            clock.advance(by: .seconds(1))
            try await clock.waitForReads(2)
            return [.init(label: "Room", target: "room", rises: true, start: 0.6)]
        })
        pipeline.timing = .init(wordStart: .milliseconds(10), clock: clock.stallClock)
        #expect(await pipeline.summon(request("dreamy")) == .written(by: "on-iPad model"))
    }

    @Test func invalidGenerationLeavesTheProgramAloneAndOffersTheNearestWord() async throws {
        let pipeline = try make(OnDeviceWordWriter { _ in
            [.init(label: "Bad", target: "invented", rises: true, start: 0.2),
             .init(label: "Broken", target: "room", rises: true, start: .nan)]
        })
        let before = pipeline.store.program
        _ = await pipeline.summon(request("dreamy"))
        #expect(pipeline.store.program == before)
        #expect(pipeline.lastOffer?.closest == SummonLexicon.closest(to: "dreamy"))
    }

    // Opt in on an Apple Intelligence Mac. Time from the word request to a gated, committed panel.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["ORPHNE_MEASURE_LOCAL"] == "1"))
    func measureAppleModel() async throws {
        guard let writer = OnDeviceWordWriter.available() else {
            print("[local panel] Apple Intelligence unavailable")
            return
        }
        for word in ["dreamy", "underwater"] {
            let pipeline = try make(writer)
            let start = ContinuousClock.now
            let outcome = await pipeline.summon(request(word))
            print("[local panel] \(word) \(start.duration(to: .now)) \(outcome)\n\(pipeline.store.program)")
            #expect(outcome == .written(by: "on-iPad model"))
            #expect(pipeline.store.config.panels.first?.title == word)
        }
    }
}
