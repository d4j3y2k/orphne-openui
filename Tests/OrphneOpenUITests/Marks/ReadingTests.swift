import CoreGraphics
import Foundation
import OrphneOpenUI
import Testing

struct ReadingTests {
    private let canvas = SyntheticMarks.canvas
    private typealias P = CGPoint

    private func read(_ paths: [[P]], gap: Double = 0.1) -> [MarkReading] {
        MarkRecognizer.recognize(SyntheticMarks.strokes(paths, gap: gap), in: canvas)
    }

    private var box: [P] {
        [P(x: 260, y: 40), P(x: 500, y: 40), P(x: 500, y: 240), P(x: 260, y: 240), P(x: 260, y: 40)]
    }

    // Use the public import in this file so every part of the reading must be constructible by the app.
    @Test func handBuiltReading() throws {
        let tail = MarkTarget(x: 140, y: 80, beat: 1, lane: "hats", blockIDs: ["a"])
        let tip = MarkTarget(x: 380, y: 230, beat: 3, lane: "kick")
        let reading = MarkReading(strokeIndices: [3, 4], selection: [1],
                                  region: .init(from: 1, to: 3, lanes: ["hats", "kick"]),
                                  geometry: .arrow(tail: tail, tip: tip), confidence: 0.9,
                                  alternatives: [.init(kind: .line, confidence: 0.4)])
        #expect(reading.kind == .arrow)
        #expect(reading.description == "arrow from hats beat 1 to kick beat 3")
        #expect(reading.selectionStrokeIndices == [1])
        #expect(reading.alternatives.first?.kind == .line)
        #expect(try JSONDecoder().decode(MarkReading.self, from: JSONEncoder().encode(reading)) == reading)
    }

    @Test func nestedDashesInBeatOrder() throws {
        let dashes = [[P(x: 451, y: 180), P(x: 429, y: 180)], [P(x: 308, y: 75), P(x: 332, y: 75)]]
        for paths in [[box] + dashes, dashes + [box]] {
            let readings = read(paths)
            #expect(readings.count == 1)
            let reading = try #require(readings.first)
            #expect(reading.region.from == 2)
            #expect(reading.region.to == 4)
            #expect(reading.region.lanes == ["hats", "kick"])
            #expect(reading.region.blockIDs == ["a"])
            guard case let .box(dashes) = reading.geometry else {
                Issue.record("Expected a box, got \(reading)")
                continue
            }
            #expect(dashes.map(\.beat) == [2.5, 3.5])
            #expect(dashes.map(\.lane) == ["hats", "kick"])
            #expect(dashes.map(\.blockIDs) == [["a"], []])
        }
    }

    @Test func separateSidesAndEmptySelection() throws {
        let sides = zip(box, box.dropFirst()).map { [$0, $1] }
        let reading = try #require(read([sides[0], sides[1].reversed(), sides[2], sides[3]]).first)
        #expect(reading.geometry == .box(dashes: []))
    }

    @Test func circleAndDash() throws {
        let circle = (0...80).map { i in
            let t = Double(i) * .pi / 40
            return P(x: 500 + 60 * cos(t), y: 80 + 50 * sin(t))
        }
        let reading = try #require(read([circle, [P(x: 490, y: 80), P(x: 510, y: 80)]]).first)
        #expect(reading.region.from == 3.5)
        #expect(reading.region.to == 4.5)
        #expect(reading.region.blockIDs == ["a", "b"])
        guard case let .circle(dashes) = reading.geometry else { Issue.record("Missing circle"); return }
        #expect(dashes.map(\.beat) == [4])
        #expect(dashes.map(\.blockIDs) == [["b"]])
    }

    @Test func shortArrowsWithFullSizeHeads() {
        // The study prompted no horizontal arrows. Check both directions along a
        // lane as well as vertical and diagonal, including a closed triangle head.
        for step in 0..<8 {
            let angle = Double(step) * .pi / 4
            func point(_ x: Double, _ y: Double) -> P {
                P(x: 300 + x * cos(angle) - y * sin(angle), y: 240 + x * sin(angle) + y * cos(angle))
            }
            let tip = point(0, 0), left = point(-27, 14), right = point(-29, -16)
            for length in [50.0, 60, 72] {
                let tail = point(-length, 0)
                for head in [[left, tip, right], [right, left, tip]] {
                    for paths in [[[tail, tip] + head], [[tail, tip], [tip] + head]] {
                        let result = read(paths)
                        guard result.count == 1, case let .arrow(a, b) = result.first?.geometry else {
                            Issue.record("Short arrow \(step) \(length) → \(result)")
                            continue
                        }
                        #expect(a.x == tail.x && a.y == tail.y)
                        #expect(b.x == tip.x && b.y == tip.y)
                    }
                }
            }
        }
    }

    @Test func arrowEndpointsInEveryLane() throws {
        for (i, lane) in canvas.lanes.enumerated() {
            let tail = P(x: 320, y: 400)
            let tip = P(x: 620, y: i * 160 + 80)
            for form in 0...3 {
                let paths = SyntheticMarks.arrow(from: tail, to: tip, form: form)
                for variant in [paths, paths.reversed().map({ Array($0.reversed()) })] {
                    let readings = read(variant)
                    #expect(readings.count == 1)
                    let result = try #require(readings.first)
                    guard case let .arrow(a, b) = result.geometry else {
                        Issue.record("Missing arrow \(form) into \(lane.name)")
                        continue
                    }
                    #expect(a.x == tail.x && a.y == tail.y && a.beat == 2.5)
                    #expect(b.x == tip.x && b.y == tip.y && b.beat == 5)
                    #expect(a.lane == "bass" && a.blockIDs == ["c"])
                    #expect(b.lane == lane.name)
                    #expect(b.blockIDs == [["b"], [], ["c"]][i])
                }
            }
        }
    }

    @Test func selectionWindowAndDetachedNote() throws {
        let arrow = SyntheticMarks.arrow(from: P(x: 460, y: 180), to: P(x: 680, y: 390), form: 0)
        for gap in [0.15, 2.0, 2.01] {
            let readings = read([box] + arrow, gap: gap)
            #expect(readings.map(\.kind) == [.box, .arrow])
            #expect(readings.last?.selectionStrokeIndices == (gap <= 2 ? [0] : nil))
        }
        let note = [P(x: 420, y: 180), P(x: 430, y: 150), P(x: 412, y: 154), P(x: 450, y: 170)]
        #expect(read([note] + arrow).map(\.kind) == [.unknown, .arrow])
    }

    @Test func groupingAndCrossing() throws {
        let diagonals = [[P(x: 200, y: 120), P(x: 320, y: 40)], [P(x: 320, y: 120), P(x: 200, y: 40)]]
        let strokes = SyntheticMarks.strokes(diagonals, gap: 0.4)
        #expect(MarkRecognizer.group(strokes) == [[0, 1]])
        let result = try #require(MarkRecognizer.recognize(strokes, in: canvas).first)
        guard case let .x(crossing) = result.geometry else { Issue.record("Missing X"); return }
        #expect(crossing.beat == 2 && crossing.x == 260 && crossing.y == 80)
        #expect(crossing.lane == "hats")
        #expect(MarkRecognizer.group(SyntheticMarks.strokes(diagonals, gap: 0.401)) == [[0], [1]])
        let far = [diagonals[0], [P(x: 200, y: 350), P(x: 320, y: 430)]]
        #expect(MarkRecognizer.group(SyntheticMarks.strokes(far)) == [[0], [1]])
    }

    @Test func sharpAndSmoothMeasurements() throws {
        let zigzag = (0...7).map { P(x: 260 + 120 * Double($0) / 7, y: $0.isMultiple(of: 2) ? 40 : 120) }
        let roll = try #require(read([zigzag]).first)
        #expect(roll.geometry == .zigzag(turns: 6, height: 0.5))
        #expect(roll.description == "zigzag on hats, beats 2–3, 6 turns, small")
        let tall = zigzag.map { P(x: $0.x, y: 80 + ($0.y - 80) * 1.5) }
        #expect(read([tall]).first?.description == "zigzag on hats, beats 2–3, 6 turns, tall")
        let wave = (0...120).map { i in
            P(x: 260 + Double(i) * 2, y: 80 - 40 * sin(Double(i) * .pi / 30))
        }
        let feel = try #require(read([wave]).first)
        #expect(feel.geometry == .wave(amplitude: 0.25, wavelengthBeats: 1))
    }

    @Test func leftToRightValuesAndSlope() throws {
        #expect(canvas.beat(atX: canvas.x(atBeat: 3.125)) == 3.125)
        for reverse in [true, false] {
            let path = [P(x: 260, y: 40), P(x: 500, y: 120)]
            let reading = try #require(read([reverse ? path.reversed() : path]).first)
            #expect(reading.geometry == .line(slopePerBeat: -0.25, startValue: 0.75, endValue: 0.25))
        }
    }

    @Test func unknownAndInvalidInput() throws {
        let invalid = MarkStroke(points: [.init(x: .nan, y: 80, time: 0)])
        #expect(MarkRecognizer.recognize([.init(points: []), invalid], in: canvas).isEmpty)
        let scribbles = [
            [P.zero], [P.zero, P.zero], [P.zero, P(x: 220, y: 0)],
            [P(x: 200, y: 20), P(x: 200, y: 95)],
            [P(x: 100, y: -70), P(x: 240, y: -10)],
            [P(x: 30, y: 80), P(x: 90, y: 50), P(x: 150, y: 40)]
        ]
        for scribble in scribbles {
            let reading = try #require(read([scribble]).first)
            #expect(reading.kind == .unknown)
            #expect(reading.confidence < MarkRecognizer.confidenceFloor)
        }
        // A bowed ramp is plausible enough to offer as a correction, below the action threshold.
        let ambiguous = try #require(read([scribbles[5]]).first)
        #expect(ambiguous.alternatives.first?.kind == .line)
        let plus = [[P(x: 100, y: 60), P(x: 180, y: 60)], [P(x: 140, y: 20), P(x: 140, y: 100)]]
        #expect(read(plus).map(\.kind) == [.unknown])
        let outside = SyntheticMarks.arrow(from: P(x: 180, y: 300), to: P(x: 350, y: -60), form: 2)
        #expect(read(outside).map(\.kind) == [.unknown])
    }

    @Test func readingRoundTrip() throws {
        for kind in MarkKind.allCases where kind != .unknown {
            let sample = try #require(SyntheticMarks.matrix(for: kind).last)
            let result = try #require(MarkRecognizer.recognize(sample.strokes, in: canvas).first)
            let data = try JSONEncoder().encode(result)
            #expect(try JSONDecoder().decode(MarkReading.self, from: data) == result)
            #expect(!result.description.contains("\n"))
        }
    }
}
