import CoreGraphics
import Testing
@testable import OrphneOpenUI

struct PointCloudTests {
    @Test func multiStrokeOrderScaleAndPosition() throws {
        let a = [CGPoint(x: 220, y: 80), CGPoint(x: 160, y: 20)]
        let b = [CGPoint(x: 160, y: 80), CGPoint(x: 220, y: 20)]
        let scores = PointCloud.scores([b, a], for: [.x, .box, .arrow])
        let x = try #require(scores[.x])
        #expect(x > 0.8)
        #expect(scores.max(by: { $0.value < $1.value })?.key == .x)
    }

    @Test func distinguishesClosedOutlines() throws {
        let loop = (0...80).map { i in
            let t = Double(i) * .pi / 40
            return CGPoint(x: sin(t) * 72, y: cos(t) * 72)
        }
        let scores = PointCloud.scores([loop], for: [.circle, .box])
        #expect(try #require(scores[.circle]) > #require(scores[.box]))
        #expect(PointCloud.scores([[.zero, .zero]], for: [.line]).isEmpty)
    }
}
