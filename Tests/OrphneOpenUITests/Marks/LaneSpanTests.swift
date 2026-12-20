import CoreGraphics
import Foundation
import OrphneOpenUI
import Testing

struct LaneSpanTests {
    private func read(_ points: [CGPoint], in canvas: MarkCanvas = SyntheticMarks.canvas) throws -> MarkReading {
        try #require(MarkRecognizer.recognize(SyntheticMarks.strokes([points]), in: canvas).first)
    }

    @Test func sparseLineInterpolatesEveryBandInBeatOrder() throws {
        // Beats 1 to 7, crossing the two boundaries at 3 and 5. No Pencil sample lands in kick.
        let line = [CGPoint(x: 140, y: 0), CGPoint(x: 860, y: 480)]
        let expected = [
            MarkLaneSpan(lane: "hats", from: 1, to: 3),
            MarkLaneSpan(lane: "kick", from: 3, to: 5),
            MarkLaneSpan(lane: "bass", from: 5, to: 7)
        ]
        for points in [line, Array(line.reversed())] {
            let reading = try read(points)
            #expect(reading.kind == .line)
            #expect(reading.primaryLane == "kick")
            #expect(reading.region.lanes == ["kick", "hats", "bass"])
            #expect(reading.laneSpans == expected)
            #expect(reading.region.blockIDs == ["a", "c"]) // Hats block b starts at 4, after the line leaves.
            #expect(reading.description.contains("hats beats 1–3, kick beats 3–5, bass beats 5–7"))
            #expect(try JSONDecoder().decode(MarkReading.self, from: JSONEncoder().encode(reading)) == reading)
        }
    }

    @Test func zigzagAndWaveRevisitBothLanes() throws {
        // Both shapes start and end in hats. Each first enters kick at 1.5 and leaves it at 4.5.
        let zigzag = (0...4).map { i in CGPoint(x: 140 + i * 120, y: i.isMultiple(of: 2) ? 120 : 200) }
        let wave = (0...160).map { i in
            CGPoint(x: 140 + Double(i) * 3, y: 160 - 40 * cos(Double(i) * .pi / 40))
        }
        for (kind, points) in [(MarkKind.zigzag, zigzag), (.wave, wave)] {
            for path in [points, Array(points.reversed())] {
                let reading = try read(path)
                #expect(reading.kind == kind)
                #expect(reading.primaryLane == "kick")
                #expect(reading.laneSpans == [.init(lane: "hats", from: 1, to: 5),
                                              .init(lane: "kick", from: 1.5, to: 4.5)])
            }
        }
    }

    @Test func gutterDoesNotBecomePartOfEitherSpan() throws {
        let canvas = MarkCanvas(lanes: [.init(name: "top", y: 0..<100), .init(name: "bottom", y: 140..<220)],
                                beatsPerBar: 4, pointsPerBeat: 100)
        let reading = try read([CGPoint(x: 0, y: 210), CGPoint(x: 400, y: 10)], in: canvas)
        #expect(reading.primaryLane == "top")
        #expect(reading.laneSpans == [.init(lane: "bottom", from: 0, to: 1.4),
                                      .init(lane: "top", from: 2.2, to: 4)])
    }

    @Test func touchingBoundaryDoesNotCross() throws {
        let zigzag = (0...4).map { i in CGPoint(x: 140 + i * 120, y: i.isMultiple(of: 2) ? 90 : 160) }
        let reading = try read(zigzag)
        #expect(reading.kind == .zigzag)
        #expect(reading.region.lanes == ["hats"])
        #expect(reading.laneSpans == [.init(lane: "hats", from: 1, to: 5)])
    }

    @Test func olderReadingsAndDrawnMarksDecode() throws {
        let legacy = """
            {"strokeIndices":[1],"confidence":0.9,"kind":"zigzag","alternatives":[],
             "region":{"from":1,"to":2,"lanes":["hats"],"blockIDs":[]},
             "geometry":{"zigzag":{"turns":4,"height":0.5}}}
            """
        let reading = try JSONDecoder().decode(MarkReading.self, from: Data(legacy.utf8))
        #expect(reading.primaryLane == "hats")
        #expect(reading.laneSpans.isEmpty)
        #expect(reading.description == "zigzag on hats, beats 1–2, 4 turns, small")
        let drawn = #"{"id":"m1","kind":"zigzag","span":{"from":1,"to":2},"lanes":["hats"]}"#
        let mark = try JSONDecoder().decode(CanvasDescription.DrawnMark.self, from: Data(drawn.utf8))
        #expect(mark == CanvasDescription.DrawnMark(id: "m1", reading: reading))
    }
}
