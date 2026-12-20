import SwiftUI
import Testing
@testable import OrphneOpenUI

@MainActor @Suite struct MiniFaderTests {
    @Test func onlyDragsSnapAndOnlyInTheLastFivePercent() {
        var held = 0.98
        let thumb = MiniFader(Binding(get: { held }, set: { held = $0 }), in: 0...1).drag
        #expect(thumb.wrappedValue == 0.98)
        for (input, expected) in [(0.95, 1.0), (0.949, 0.949), (0.5, 0.5), (0.051, 0.051), (0.05, 0.0)] {
            thumb.wrappedValue = input
            #expect(held == expected)
        }
    }

    @Test func snapScalesToTheRollAndKeepsAdjacentWholeStepsAvailable() {
        var held = 4.0
        let binding = Binding(get: { held }, set: { held = $0 })
        let roll = MiniFader(binding, in: 1...8, step: 1).drag
        roll.wrappedValue = 7.7
        #expect(held == 8)
        roll.wrappedValue = 7.1
        #expect(held == 7)
        roll.wrappedValue = 4.6
        #expect(held == 5)
        roll.wrappedValue = 1.3
        #expect(held == 1)
        let pitch = MiniFader(binding, in: -12...12, step: 1).drag
        for step in [-11.0, 11.0] {
            pitch.wrappedValue = step
            #expect(held == step)
        }
    }
}
