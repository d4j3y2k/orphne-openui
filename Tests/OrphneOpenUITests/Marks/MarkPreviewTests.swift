import Foundation
import OrphneOpenUI
import Testing

struct MarkPreviewTests {
    private let canvas = SyntheticMarks.canvas

    @Test func throttleKeepsSamplesAndPenUpBypassesIt() throws {
        var preview = MarkRecognizer.Preview()
        let points = [MarkPoint(x: 50, y: 40, time: 1), MarkPoint(x: 110, y: 40, time: 1.02),
                      MarkPoint(x: 82, y: 56, time: 1.05), MarkPoint(x: 110, y: 40, time: 1.10),
                      MarkPoint(x: 82, y: 24, time: 1.11)]
        let downFrame = preview.append(points.prefix(1), at: 1)
        let down = try #require(downFrame)
        #expect(down.reading(in: canvas)?.kind == .unknown)
        #expect(preview.append(points[1...2], at: 1.099) == nil)
        let nextFrame = preview.append(points[3...3], at: 1.1)
        let next = try #require(nextFrame)
        #expect(!next.strokeEnded)
        #expect(next.lastPoint == points[3])
        #expect(preview.append(points.suffix(1), at: 1.11) == nil)
        let liftedFrame = preview.append([], strokeEnded: true, at: 1.12)
        let lifted = try #require(liftedFrame)
        #expect(lifted.strokeEnded)
        #expect(lifted.lastPoint == points.last)
        #expect(lifted.reading(in: canvas)?.kind == .arrow)
        #expect(preview.append([], strokeEnded: true, at: 1.13) == nil)
        preview.reset()
        #expect(preview.append(points.prefix(1), at: 1.14) != nil)
        #expect(lifted.reading(in: canvas) == MarkRecognizer.recognize([MarkStroke(points: points)], in: canvas).last)
    }

    @Test func aSecondStrokeChangesTheReadingAndResetForgetsTheFirst() throws {
        let a = [CGPoint(x: 42, y: 50), CGPoint(x: 105, y: 122)]
        let b = [CGPoint(x: 105, y: 50), CGPoint(x: 42, y: 122)]
        let strokes = SyntheticMarks.strokes([a, b])
        var preview = MarkRecognizer.Preview()
        let firstFrame = preview.append(strokes[0].points, strokeEnded: true, at: 0)
        let first = try #require(firstFrame)
        #expect(first.reading(in: canvas)?.kind == .line)
        let secondFrame = preview.append(strokes[1].points, strokeEnded: true, at: 0.06)
        let second = try #require(secondFrame)
        #expect(second.reading(in: canvas)?.kind == .x)
        #expect(first.reading(in: canvas)?.kind == .line)
        preview.reset()
        let newFrame = preview.append(strokes[1].points, strokeEnded: true, at: 0.08)
        let new = try #require(newFrame)
        #expect(new.reading(in: canvas)?.kind == .line)
    }

    @Test func everyKindMatchesFinalRecognition() {
        for kind in MarkKind.allCases where kind != .unknown {
            for sample in SyntheticMarks.matrix(for: kind).prefix(12) {
                var preview = MarkRecognizer.Preview()
                var frame: MarkRecognizer.Preview.Frame?
                for stroke in sample.strokes {
                    for p in stroke.points {
                        _ = preview.append([p], at: p.time)
                    }
                    frame = preview.append([], strokeEnded: true, at: stroke.points.last!.time)
                }
                #expect(frame?.reading(in: canvas) == MarkRecognizer.recognize(sample.strokes, in: canvas).last)
            }
        }
    }

    @Test func pencilAt240HzOnlySchedulesTenReadsPerSecond() {
        var preview = MarkRecognizer.Preview()
        var frames = [MarkRecognizer.Preview.Frame]()
        let points = (0..<480).map { i in
            MarkPoint(x: 40 + Double(i), y: 80 + 45 * sin(Double(i) / 14), time: Double(i) / 240)
        }
        let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        for i in points.indices {
            if let frame = preview.append(points[i...i], at: points[i].time) { frames.append(frame) }
        }
        let cpu = Duration.nanoseconds(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start)
        #expect(frames.count == 20)
        // The drawing thread only appends and takes snapshots, even if a worker retains every frame.
        #expect(cpu < .milliseconds(8), "240 display frames of samples in one frame's CPU budget")
        print("Preview: 480 samples, \(frames.count) reads scheduled, \(cpu) total append CPU")
    }
}
