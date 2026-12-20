import Testing
@testable import OrphneOpenUI

@MainActor @Suite struct VerbChoiceTests {
    func choose(_ label: String, for request: MarkRequest, pipeline: MarkPipeline, store: ProgramStore, says: String? = nil) throws -> MarkRequest {
        let op = try #require(store.config.ops.first { $0.marks.contains(request.mark.id) })
        let choice = try #require(W0Templates.verbChoices(of: request, current: op.action).first { $0.label == label })
        let before = store.versions.count
        let patch = try #require(pipeline.reread(choice.request))
        #expect(store.versions.count == before + 1)
        #expect(patch.reading == op.id)
        if let says { #expect(patch.summary.contains(says)) }
        #expect(store.current.mark == request.mark.id)
        return choice.request
    }

    @Test func rollOverridesAMovedSliderAndRestoresItOnUndo() async throws {
        let (pipeline, store, _, _) = try CorrectionTests().make()
        var request = Requests.roll
        await pipeline.run(request)
        #expect(store.setValue(.number(7), for: "$roll"))
        let prior = store.current
        for rate in 2...4 {
            request = try choose("roll ×\(rate)", for: request, pipeline: pipeline, store: store)
            #expect(store.config.ops.first?.action == .stutter(rate: rate))
            #expect(store.controls.first { $0.id == "r7" }?.value == Double(rate))
        }
        for _ in 0..<3 { #expect(store.undo()) }
        #expect(store.current == prior)
    }

}
