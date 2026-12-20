import Testing
@testable import OrphneOpenUI

/// Words that were read wrongly: a tempo written with its unit after it, the bit crusher's name, and an envelope's
/// attack, which is never Drive.
@Suite struct WrittenWordFixesTests {
    @Test func aTempoWithItsUnitAfterIt() {
        #expect(WrittenSettings.read("100 bpm") == .init(.tempo, .number(100)))
        #expect(WrittenSettings.read("12O BPM")?.value == .number(120))
        #expect(WrittenSettings.read("BPM\n100") == .init(.tempo, .number(100)), "two lines, as the reader returns them")
        #expect(WrittenSettings.read("bpm") == .init(.tempo))
        for text in ["abc bpm", "loop 100 bpm", "100 % bpm"] {
            #expect(WrittenSettings.read(text) == nil, "\(text)")
        }
    }

    @Test func crushOpensTheCrushControlInEffects() {
        #expect(WrittenSettings.read("crush") == .init(.fx, .field(.crush)))
        #expect(WrittenSettings.read("Crush")?.control == .effects)
        #expect(WrittenSettings.read("crushed") == nil)
    }

    @Test func attackIsNeverDrive() throws {
        let match = try #require(SummonLexicon.match("attack"))
        #expect(match.idea.name == "attack")
        #expect(SummonLexicon.targets(for: match) == [.punch])
        #expect(SummonLexicon.main(for: match) == .punch)
        #expect(SummonLexicon.match("punchy")?.idea.name == "punch", "a sound word keeps its idea")
    }
}
