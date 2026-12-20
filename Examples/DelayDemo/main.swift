import Foundation
import OrphneOpenUI

let kicks = (0..<4).map { ToyStroke(id: "k\($0)", lane: "kick", beat: Double($0), height: 0.8) }
let circled = Set(["k1", "k2"])
let kit = KickSelection(kicks: kicks, selected: circled)
let instrument = MarkedInstrument(kit)
let base = "root = Patch([kick], [], [], [], [])\nkick = Lane(\"kick\", \"free\", 0)"
let store = try ProgramStore(program: base, api: instrument, section: UUID())

var request = SummonRequest(id: "m1", word: "delay", span: BeatSpan(from: 1, to: 3), lane: "kick")
request.selectedHits = true
instrument.add(request.mark)
let pipeline = MarkPipeline(store: store, api: instrument, emit: { _ in })
await pipeline.summon(request)
print(store.program)

guard let delay = store.controls.first(where: { $0.label == "Delay" }) else { fatalError("No delay fader") }
store.setValue(.number(0.6), for: delay.variable)
print("Faders:", store.controls.map(\.label))
print("Delay by beat:", kit.hits().map { $0.values["delay"] ?? 0 })
