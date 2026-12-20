import CoreGraphics
import Foundation
import OrphneOpenUI
import Testing

struct RecognitionTests {
    @Test func accuracyAndLatency() {
        for kind in MarkKind.allCases where kind != .unknown {
            let samples = SyntheticMarks.matrix(for: kind)
            var correct = 0
            var elapsed = [Duration]()
            var worstCPU = Duration.zero
            for sample in samples {
                // Recognition and description run synchronously on this thread. Keep wall time
                // visible, but exclude time spent waiting for other builds from the budget.
                let cpuStart = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                let start = ContinuousClock.now
                let readings = MarkRecognizer.recognize(sample.strokes, in: SyntheticMarks.canvas)
                let descriptions = readings.map(\.description)
                let wall = start.duration(to: .now)
                let cpu = Duration.nanoseconds(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - cpuStart)
                elapsed.append(wall)
                worstCPU = max(worstCPU, cpu)
                #expect(cpu <= .milliseconds(15), "\(sample.label) CPU time")
                if readings.count == 1, let result = readings.first, result.kind == sample.kind {
                    correct += 1
                    #expect((MarkRecognizer.confidenceFloor...1).contains(result.confidence))
                } else {
                    print("Miss \(sample.label) → \(descriptions)")
                }
            }
            elapsed.sort()
            let mean = elapsed.reduce(.zero, +) / elapsed.count
            let p95 = elapsed[elapsed.count * 95 / 100]
            print("\(kind) \(correct)/\(samples.count), wall mean \(mean), p95 \(p95), max \(elapsed.last!), max CPU \(worstCPU)")
            #expect(correct == samples.count, "\(kind)")
            #expect(worstCPU > .zero, "Thread CPU clock did not advance")
        }
    }
}
