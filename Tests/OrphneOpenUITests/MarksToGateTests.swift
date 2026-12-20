import CoreGraphics
import Foundation
import Testing
@testable import OrphneOpenUI

// From drawn strokes to the gate: the recognizer's `MarkReading` becomes the canvas's `DrawnMark`, and the gate
// holds a reading statement to what that mark measured.

@Suite struct MarksToGateTests {
    /// The recognizer tests' canvas: hats, kick and bass lanes, 120 points to the beat.
    static let markCanvas = SyntheticMarks.canvas

    /// The same lanes as the instrument sees them. A `MarkCanvas` uses the same lane names.
    static func canvas(marks: [CanvasDescription.DrawnMark]) -> Gate.Canvas {
        let lanes = [("hats", "hat"), ("kick", "kick"), ("bass", "bass")]
        return Gate.Canvas(
            description: CanvasDescription(loopBeats: 8, tempo: 90, lanes: lanes.map { .init(name: $0.0, family: $0.1) }, marks: marks),
            targets: Dictionary(uniqueKeysWithValues: lanes.map { ($0.0, ToyEngine.targets(family: $0.1)) }))
    }

    static let program = """
        root = Patch([hats, kick], [], [], [], [])
        hats = Lane("hats", "free", 0)
        kick = Lane("kick", "eighth", 1)
        """

    /// A path with a point every few canvas points, as a pen gives.
    static func path(_ vertices: [CGPoint]) -> [CGPoint] {
        var out = [vertices[0]]
        for (a, b) in zip(vertices, vertices.dropFirst()) {
            let steps = max(1, Int(hypot(b.x - a.x, b.y - a.y) / 3))
            for i in 1...steps {
                let t = Double(i) / Double(steps)
                out.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            }
        }
        return out
    }

    /// Snapped to the 16th, as the prompt asks a writer to.
    static func snap(_ beat: Double) -> Double { (beat * 4).rounded() / 4 }

    @Test func aRecognizedZigzagBoundsItsStutter() throws {
        // A zigzag over beats 7-8 of the hats lane (y 0..<160).
        let x = { (beat: Double) in Self.markCanvas.x(atBeat: beat) }
        let zigzag = Self.path((0...8).map { CGPoint(x: x(7 + Double($0) / 8), y: $0 % 2 == 0 ? 110 : 50) })
        let readings = MarkRecognizer.recognize(SyntheticMarks.strokes([zigzag]), in: Self.markCanvas)
        let reading = try #require(readings.first)
        #expect(readings.count == 1)
        #expect(reading.kind == .zigzag)
        #expect(reading.region.lanes == ["hats"])

        let mark = CanvasDescription.DrawnMark(id: "m7", reading: reading)
        #expect(mark.kind == .zigzag && mark.lanes == ["hats"])
        #expect(abs(mark.span.from - 7) < 0.05 && abs(mark.span.to - 8) < 0.05)

        let canvas = Self.canvas(marks: [mark])
        let gate = Gate()
        func stutter(_ lane: String, _ from: Double, _ to: Double) -> GateResult {
            gate.check("""
                root = Patch([hats, kick], [], [], [r7], [])
                $roll = 3
                r7 = Stutter(["m7"], "roll the last beat", \(lane), \(format(from)), \(format(to)), $roll)
                """, base: Self.program, canvas: canvas)
        }
        let asDrawn = stutter("hats", Self.snap(mark.span.from), Self.snap(mark.span.to))
        #expect(asDrawn.passed, "\(asDrawn.messages)")
        #expect(asDrawn.config?.ops.first?.span == BeatSpan(from: 7, to: 8))
        // Wider than the zigzag, or on the lane under it: the mark did not ask for that.
        #expect(stutter("hats", 4, 8).codes == ["scope"])
        #expect(stutter("kick", 7, 8).codes == ["scope"])
    }

    /// Build draws one rising line across kick and hats. Either lane can own the reading.
    @Test func aBuildLineReachesBothCrossedLanes() throws {
        let from = CGPoint(x: Self.markCanvas.x(atBeat: 6), y: 300)  // low in the kick lane (160..<320)
        let to = CGPoint(x: Self.markCanvas.x(atBeat: 8), y: 40)     // high in the hats lane (0..<160)
        let readings = MarkRecognizer.recognize(SyntheticMarks.strokes([Self.path([from, to])]), in: Self.markCanvas)
        let reading = try #require(readings.first)
        #expect(reading.kind == .line, "\(reading)")
        if case .line(let slope, _, _) = reading.geometry { #expect(slope > 0) } else { Issue.record("not a line: \(reading)") }
        #expect(reading.region.lanes == ["kick", "hats"], "\(reading)")
        #expect(reading.primaryLane == "kick")

        let mark = CanvasDescription.DrawnMark(id: "m4", reading: reading)
        #expect(mark.primaryLane == "kick")
        #expect(mark.laneSpans == reading.laneSpans)
        #expect(mark.laneSpans.map(\.lane) == ["kick", "hats"])
        let crossing = 6.0 + 2.0 * 140 / 260
        #expect(abs(try #require(mark.laneSpans.first).to - crossing) < 1e-9)
        #expect(abs(try #require(mark.laneSpans.last).from - crossing) < 1e-9)
        #expect(try JSONDecoder().decode(CanvasDescription.DrawnMark.self, from: JSONEncoder().encode(mark)) == mark)
        let canvas = Self.canvas(marks: [mark])
        let span = "\(format(Self.snap(mark.span.from))), \(format(Self.snap(mark.span.to)))"
        let build = Gate().check("""
            root = Patch([hats, kick], [], [], [r4], [build])
            $build = 0
            build = Pin(\(span), Fader("Build", "hpf", $build, hats))
            r4 = Ramp(["m4"], "duck the kick as it builds", kick, \(span), "level", 1, 1 - 0.8 * $build)
            """, base: Self.program, canvas: canvas)
        #expect(build.passed, "\(build.messages)")
        #expect(build.config?.ops.first?.span == BeatSpan(from: 6, to: 8))
        #expect(build.config?.controls.first?.kind == .fader(target: .hpf, lane: "hats"))

        let onTheHats = Gate().check("""
            root = Patch([hats, kick], [], [], [r4], [])
            r4 = Ramp(["m4"], "open the hats", hats, \(span), "lpf", 0.2, 1)
            """, base: Self.program, canvas: canvas)
        #expect(onTheHats.passed, "\(onTheHats.messages)")
    }

    /// A drawn mark round-trips with the canvas description, with its kind by name.
    @Test func aDrawnMarkIsCodable() throws {
        let mark = CanvasDescription.DrawnMark(id: "m3", kind: .wave, span: BeatSpan(from: 4, to: 8), lanes: ["hat"])
        let data = try JSONEncoder().encode(mark)
        #expect(String(decoding: data, as: UTF8.self).contains(#""kind":"wave""#))
        #expect(try JSONDecoder().decode(CanvasDescription.DrawnMark.self, from: data) == mark)
        #expect(ToyInstrument.demoCanvas.marks.map(\.kind) == [.box, .arrow, .wave, .line, .circle, .x, .zigzag])
    }
}

/// From strokes to a playing program, with nothing but the package: recognize, name the mark, run the pipeline.
@MainActor
@Suite struct StrokesToProgramTests {
    @Test func onlyTheWrittenRollPlaysOnTheToy() async throws {
        // The toy's canvas, laid out as a host would: hat above kick, 100 points to the beat.
        let toy = ToyInstrument(canvas: CanvasDescription(loopBeats: 8, tempo: 90, lanes: ToyInstrument.demoCanvas.lanes), strokes: ToyInstrument.demoStrokes)
        let markCanvas = MarkCanvas(lanes: [.init(name: "hat", y: 0..<160), .init(name: "kick", y: 160..<320)], beatsPerBar: 4, pointsPerBeat: 100)
        let zigzag = MarksToGateTests.path((0...8).map { CGPoint(x: markCanvas.x(atBeat: 7 + Double($0) / 8), y: $0 % 2 == 0 ? 110 : 50) })
        let reading = try #require(MarkRecognizer.recognize(SyntheticMarks.strokes([zigzag]), in: markCanvas).first)

        let instrument = MarkedInstrument(toy)
        var request = MarkRequest(id: "m1", reading: reading)
        instrument.add(request.mark)
        #expect(instrument.describe(section: UUID()).marks == [request.mark])
        #expect(W0Templates.ghost(for: request) == nil)
        request.word = "roll"
        #expect(W0Templates.ghost(for: request) == "roll?")

        let store = try ProgramStore(program: Programs.a, api: instrument, section: UUID())
        let log = EventLog()
        let outcome = await MarkPipeline(store: store, api: instrument, emit: log.record).run(request)
        #expect(outcome == .onDevice(reason: nil), "\(log.events)")
        #expect(store.program.contains(#"r1 = Stutter(["m1"], "roll these hits", hats, 7, 8, $roll)"#))
        #expect(toy.liveHits().contains { $0.lane == "hat" && $0.sub > 0 && $0.drawnBeat >= 7 })
        #expect(!toy.liveHits().contains { $0.sub > 0 && $0.drawnBeat < 7 })

        // A mark the layer forgot (erased) can no longer be read from.
        instrument.remove(id: "m1")
        #expect(!store.submit(#"r1 = Stutter(["m1"], "roll harder", hats, 7, 8, $roll)"#, author: .hand).passed)
    }
}
