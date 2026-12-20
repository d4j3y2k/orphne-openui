import Foundation
import Testing
@testable import OrphneOpenUI

// W0: each template's patch passes the gate and changes the hits its mark asks for, and nothing else.

@MainActor
@Suite struct W0TemplateTests {
    /// Applies the template for a request to program A on the toy; returns the hits before and after.
    func apply(_ request: MarkRequest) throws -> (patch: TemplatePatch, before: [HitSummary], after: [HitSummary], store: ProgramStore) {
        let (store, toy) = try toyStore()
        let before = toy.liveHits()
        let patch = try #require(W0Templates.patch(for: request, program: store.program, canvas: toy.canvas))
        let result = store.submit(patch.text, author: .onDevice, mark: request.mark.id, at: patch.moment)
        #expect(result.passed, "\(result.messages)")
        return (patch, before, toy.liveHits(), store)
    }

    func outside(_ hits: [HitSummary], lane: String, _ span: BeatSpan) -> [HitSummary] {
        hits.filter { !($0.lane == lane && $0.drawnBeat >= span.from && $0.drawnBeat < span.to) }
    }

    @Test func writingRollRepeatsTheTargetHits() throws {
        let (patch, before, after, store) = try apply(Requests.roll)
        #expect(patch.text == """
            $roll = 3
            r7 = Stutter(["m7"], "roll these hits", hats, 7, 8, $roll)
            root = Patch([], [], [], [r7], [])
            """)
        #expect(patch.moment == .nextBeat)
        #expect(patch.summary == "roll ×3 · hat")
        let span = BeatSpan(from: 7, to: 8)
        #expect(outside(after, lane: "hat", span) == outside(before, lane: "hat", span))
        let inside = after.filter { $0.lane == "hat" && $0.drawnBeat >= 7 }
        #expect(inside.count == 3 * before.filter { $0.lane == "hat" && $0.drawnBeat >= 7 }.count)
        #expect(inside.contains { $0.sub == 2 })
        // Root kept everything it had, and the reading has its own fader.
        #expect(store.program.contains("root = Patch([hats, kick], [indigo], [], [r7], [])"))
        #expect(store.controls.map(\.id) == ["r7"])
        #expect(store.controls.first?.value == 3)
    }

    @Test func noGeometryMakesAnActionOrOffersAReplacement() async throws {
        let (store, toy) = try toyStore()
        let writer = RecordedTransport(replies: [])
        let pipeline = MarkPipeline(store: store, api: toy, transport: writer, emit: { _ in })
        let before = store.current
        for request in [Requests.zigzag, Requests.wave, Requests.fade, Requests.x, Requests.circle,
                        Requests.request("m1", .box(dashes: [])), Requests.request("m2", .arrow(
                            tail: MarkTarget(x: 0, y: 0, beat: 1, lane: "hat"),
                            tip: MarkTarget(x: 120, y: 0, beat: 3, lane: "hat")))] {
            #expect(W0Templates.ghost(for: request) == nil)
            #expect(W0Templates.patch(for: request, program: store.program, canvas: toy.canvas) == nil)
            #expect(W0Templates.rereadings(of: request).isEmpty)
            #expect(W0Templates.verbChoices(of: request).isEmpty)
            #expect(await pipeline.run(request) == .unchanged(reason: "no written instruction"))
        }
        #expect(writer.requests.isEmpty)
        #expect(store.current == before)
    }

    @Test func whatNoTemplateReads() throws {
        let program = Programs.a
        let canvas = ToyInstrument.demoCanvas
        // A shape the recognizer is not sure of, a lane the program lacks, a flat line.
        #expect(W0Templates.patch(for: Requests.request("m7", .zigzag(turns: 5, height: 0.6), confidence: 0.4), program: program, canvas: canvas) == nil)
        #expect(W0Templates.patch(for: Requests.request("m1", .box(dashes: []), confidence: 0.4), program: program, canvas: canvas) == nil)
        #expect(W0Templates.patch(for: Requests.request("m7", .unknown), program: program, canvas: canvas) == nil)
        #expect(W0Templates.patch(for: Requests.roll, program: "root = Patch([], [], [], [], [])", canvas: canvas) == nil)
        #expect(W0Templates.patch(for: Requests.request("m4", .line(slopePerBeat: 0, startValue: 0.5, endValue: 0.52)), program: program, canvas: canvas) == nil)
        #expect(W0Templates.ghost(for: Requests.roll) == "roll?")
        #expect(W0Templates.ghost(for: Requests.fade) == nil)
    }

    @Test func namesNeverCollide() throws {
        let (store, toy) = try toyStore(Programs.roll)   // already has $roll and r7
        // The same mark read again as the same thing keeps its statement name and its fader, and declares nothing.
        let again = try #require(W0Templates.patch(for: Requests.roll, program: store.program, canvas: toy.canvas))
        #expect(again.reading == "r7" && again.variable == "$roll")
        #expect(!again.text.contains("$roll = "))
        // Another mark's roll gets a variable of its own.
        let other = try #require(W0Templates.patch(for: Requests.writtenRoll("m3"), program: store.program, canvas: toy.canvas))
        #expect(other.reading == "r3" && other.variable == "$roll2" && other.text.contains("$roll2 = 3"))
        // A span narrower than a 16th still gets one.
        #expect(W0Templates.snapped(BeatSpan(from: 3.01, to: 3.04), loop: 8) == BeatSpan(from: 3, to: 3.25))
        #expect(W0Templates.snapped(BeatSpan(from: 7.95, to: 8.3), loop: 8) == BeatSpan(from: 7.75, to: 8))
    }
}
