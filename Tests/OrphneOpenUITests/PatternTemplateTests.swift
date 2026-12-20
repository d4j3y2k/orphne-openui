import Testing
@testable import OrphneOpenUI

@Suite struct PatternTemplateTests {
    @Test func neitherABoxOfDashesNorAnArrowFromItEditsThePattern() {
        let box = Requests.request("m1", .box(dashes: []))
        let source = MarkTarget(x: 0, y: 0, beat: 0, lane: "hat")
        let tip = MarkTarget(x: 10, y: 0, beat: 4, lane: "kick")
        var arrow = Requests.request("m2", .arrow(tail: source, tip: tip))
        arrow.source = box.mark.span
        for request in [box, arrow] {
            #expect(W0Templates.patch(for: request, program: Programs.a, canvas: ToyInstrument.demoCanvas) == nil)
            #expect(W0Templates.rereadings(of: request).isEmpty)
            #expect(W0Templates.reaimings(of: request).isEmpty)
        }
    }
}
