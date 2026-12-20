import Foundation
import Testing
@testable import OrphneOpenUI

// Offline, the cloud writer is not tried: nothing is sent, nothing is waited for, and the card says at once that
// the on-iPad reading is the one in use.

@Suite struct OfflineTests {
    @MainActor @Test func offline_theOnIPadReadingIsUsedAtOnce_andNothingIsSent() async throws {
        let (store, toy) = try toyStore()
        let writer = RecordedTransport(replies: [])
        let log = EventLog()
        let pipeline = MarkPipeline(store: store, api: toy, transport: writer, timing: .patient, emit: log.record)
        pipeline.isOffline = true

        // `begin` is the synchronous half: by the time it returns the roll is live and the card has its last word.
        let finish = pipeline.begin(Requests.roll)
        #expect(log.tags.suffix(3) == ["gate ✓", "applied nextBeat", "fallback"], "\(log.tags)")
        #expect(log.tags.filter { $0.hasPrefix("start") } == ["start on iPad"], "no writing turn was started")
        #expect(store.config.ops.count == 1)
        let code = CodeViewState.replay(log.events)
        #expect(code.phase.label == "offline · on-iPad reading")
        #expect(code.rows.allSatisfy { $0.status == .passed })
        #expect(await finish() == .onDevice(reason: "offline"))
        #expect(writer.requests.isEmpty)

        // Back online, the next mark is sent as before.
        pipeline.isOffline = false
        _ = pipeline.begin(Requests.writtenRoll("m6"))
        #expect(log.tags.filter { $0.hasPrefix("start") }.count == 3, "\(log.tags)")
    }

    @MainActor @Test func offline_aMarkWithNoOnIPadReadingSaysWhy() async throws {
        let (store, toy) = try toyStore()
        let writer = RecordedTransport(replies: [])
        let log = EventLog()
        let pipeline = MarkPipeline(store: store, api: toy, transport: writer, timing: .patient, emit: log.record)
        pipeline.isOffline = true
        let unknown = MarkRequest(mark: ToyInstrument.demoCanvas.mark(id: "m7")!, geometry: .unknown, confidence: 0.2, word: "roll")
        #expect(await pipeline.run(unknown) == .unchanged(reason: "no reading"))
        #expect(log.events.last == .rejected(reason: "no on-iPad reading for this mark, and the iPad is offline"))
        #expect(writer.requests.isEmpty)
        #expect(store.versions.count == 1)
    }
}
