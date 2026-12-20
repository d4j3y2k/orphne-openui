import Foundation
import Testing
@testable import OrphneOpenUI

// Gate step 5: the rules the OpenUI parser cannot check. Each case is a patch against the roll program.

@Suite struct GateValueTests {
    let gate = Gate()

    /// A patch that adds one reading (and lists it in root) to the roll program.
    func reading(_ statement: String, extra: String = "") -> GateResult {
        gate.check("""
            root = Patch([hats, kick], [indigo], [], [r7, new], [])
            new = \(statement)
            \(extra)
            """, base: Programs.roll, canvas: demoCanvas)
    }

    func patch(_ text: String, base: String = Programs.roll) -> GateResult {
        gate.check(text, base: base, canvas: demoCanvas)
    }

    // MARK: Scope: a reading reaches no further than its mark

    /// Mark m1 is a box over beats 0-4 of the hat lane.
    @Test func aReadingCannotReachPastItsMarkInBeats() {
        let wide = reading(#"Repeat(["m1"], "loop it all", hats, 0, 8)"#)
        #expect(wide.failedStep == .values)
        #expect(wide.messages == ["new: beats 0-8 reach past its mark m1 (0-4); a reading covers only what its mark covers [scope]"])
        // Within the mark, and up to a 16th outside it, is fine.
        #expect(reading(#"Repeat(["m1"], "loop bar 1", hats, 0, 4)"#).passed)
        #expect(reading(#"Repeat(["m1"], "loop beat 2", hats, 1, 2)"#).passed)
        #expect(reading(#"Mute(["m3"], "drop bar 2", hats, 3.75, 8)"#).passed)
        #expect(!reading(#"Mute(["m3"], "drop more", hats, 3.5, 8)"#).passed)
    }

    @Test func aReadingCannotReachOntoALaneItsMarkDoesNotLieOver() {
        // m3 is a wavy line over the hat lane only.
        let result = reading(#"Feel(["m3"], "loosen the kick", kick, 4, 8, "drunk", 0.5)"#)
        #expect(result.codes == ["scope"])
        #expect(result.issues.first?.path == "/lane")
        // m2 lies over both lanes.
        #expect(reading(#"Copy(["m2"], "copy to the kick", hats, 2, 4, 4, "copy", kick)"#).passed)
        // m1 lies over the hats: its copy cannot land on the kick, or outside the box.
        #expect(reading(#"Copy(["m1"], "copy to the kick", hats, 0, 2, 2, "copy", kick)"#).codes == ["scope"])
        #expect(reading(#"Copy(["m1"], "copy to bar 2", hats, 0, 2, 6)"#).codes == ["scope"])
    }

    @Test func twoMarksReadTogetherCoverTheirUnion() {
        // The box m1 (0-4) and the arrow m2 (2-6): the copy may land anywhere in 0-6.
        #expect(reading(#"Copy(["m1", "m2"], "copy to beat 5", hats, 0, 2, 4)"#).passed)
        #expect(reading(#"Copy(["m1", "m2"], "copy to beat 7", hats, 0, 2, 7)"#).codes == ["scope"])
    }

    // MARK: Marks

    @Test func eachMarkIsReadOnce() {
        let result = reading(#"Mute(["m7"], "and drop it", hats, 7, 8)"#)
        #expect(result.messages == ["new: mark m7 already belongs to r7; one reading per mark [mark-reused]"])
        #expect(reading(#"Mute([], "drop it", hats, 7, 8)"#).codes == ["unknown-mark"])
    }

    @Test func saysIsShort() {
        let result = reading(#"Mute(["m6"], "silence the second and third kick hits", kick, 2, 3)"#)
        #expect(result.codes == ["says"])
    }

    // MARK: Spans and ranges

    @Test func spansSitWithinTheLoop() {
        #expect(reading(#"Mute(["m4"], "drop the end", hats, 6, 9)"#).messages == ["new: to: 9 is past the loop end (8) [span]"])
        #expect(reading(#"Mute(["m4"], "drop the end", hats, 8, 6)"#).codes == ["span"])
        #expect(reading(#"Mute(["m4"], "drop the end", hats, -1, 6)"#).codes == ["span"])
        let pin = patch("""
            root = Patch([hats, kick], [indigo], [], [r7], [p])
            $g = 1
            p = Pin(6, 12, Fader("Gain", "gain", $g))
            """)
        #expect(pin.messages == ["p: to: 12 is past the loop end (8) [span]"])
    }

    @Test func amountsAndRatesSitWithinTheirRanges() {
        #expect(reading(#"Stutter(["m4"], "roll", hats, 6, 8, 9)"#).codes == ["range"])
        #expect(reading(#"Stutter(["m4"], "roll", hats, 6, 8, 0)"#).codes == ["range"])
        #expect(reading(#"Accent(["m5"], "hit harder", kick, 0, 0.5, 1.5)"#).codes == ["range"])
        #expect(reading(#"Ramp(["m4"], "build", hats, 6, 8, "lpf", 0.2, 1.4)"#).codes == ["range"])
        #expect(reading(#"Repeat(["m1"], "four on the floor", hats, 0, 1, [0, 0.5, 1])"#).codes == ["span"])
        #expect(reading(#"Repeat(["m1"], "loop it", hats, 0, 1, [0, 0.5], 0.9)"#).codes == ["span"])
        #expect(reading(#"Repeat(["m1"], "this part only", hats, 0, 1, [0, 0.5], 1)"#).passed)
        #expect(reading(#"Repeat(["m1"], "loop it", hats, 0, 1, [0, 0.5], 4)"#).passed)
        #expect(patch(#"hats = Lane("hat", "eighth", 1.5)"#).codes == ["range"])
        #expect(patch(#"hats = Lane("hat", "eighth", 1, 250)"#).codes == ["range"])
    }

    @Test func anInkRangeRunsUpward() {
        #expect(patch(#"indigo = Ink("indigo", "open", 0.8, 0.2)"#).codes == ["ink-range"])
        #expect(patch(#"indigo = Ink("indigo", "open", 0.5, 0.5)"#).codes == ["ink-range"])
        #expect(patch(#"indigo = Ink("indigo", "open", 0, 1.2)"#).codes == ["ink-range"])
    }

    // MARK: Targets

    /// Only a hat opens. The parser accepts "open" anywhere an Ink target goes. An effect ink is shared by every
    /// lane, so it only has to suit one of them; a fader on one lane has to suit that lane.
    @Test func aTargetMustSuitALaneItReaches() {
        #expect(patch(#"blue = Ink("blue", "open", 0, 1)"# + "\nroot = Patch([hats, kick], [indigo, blue], [], [r7], [])").passed)
        let kickOnly = gate.check("""
            root = Patch([kick], [indigo], [], [], [])
            kick = Lane("kick", "free", 0)
            indigo = Ink("indigo", "open", 0, 1)
            """, base: nil, canvas: demoCanvas)
        #expect(kickOnly.messages == [#"indigo: "open" does not apply to any lane of this patch [target]"#])
        // How hard a hit plays is its own height in its lane: no ink sets it, though a fader may.
        let loud = patch(#"indigo = Ink("indigo", "velocity", 0, 1)"#)
        #expect(!loud.passed && loud.issues.contains { $0.statement == "indigo" && $0.path == "/target" }, "\(loud.messages)")
        let fader = patch("""
            root = Patch([hats, kick], [indigo], [], [r7], [f])
            $open = 0.5
            f = Fader("Open", "open", $open, kick)
            """)
        #expect(fader.codes == ["target"])
        // The same fader on the hats, or on every lane, is fine: one lane accepts it.
        #expect(patch("""
            root = Patch([hats, kick], [indigo], [], [r7], [f])
            $open = 0.5
            f = Fader("Open", "open", $open)
            """).passed)
    }

    @Test func oneLaneStatementPerLaneAndOneInkPerColour() {
        let lanes = patch("""
            root = Patch([hats, kick, hats2], [indigo], [], [r7], [])
            hats2 = Lane("hat", "free", 0)
            """)
        #expect(lanes.codes.contains("duplicate-lane"))
        let inks = patch("""
            root = Patch([hats, kick], [indigo, amber2], [], [r7], [])
            amber2 = Ink("indigo", "lpf", 0, 1)
            """)
        #expect(inks.codes == ["duplicate-ink"])
    }

    // MARK: Controls and variables

    @Test func aControlIsBoundToAVariable() {
        let result = patch("""
            root = Patch([hats, kick], [indigo], [], [r7], [f])
            f = Fader("Gain", "gain", 1)
            """)
        #expect(result.codes == ["unbound"])
    }

    @Test func aVariableStartsWithinTheRangeOfWhatItIsBoundTo() {
        func fader(_ target: String, start: String) -> GateResult {
            patch("""
                root = Patch([hats, kick], [indigo], [], [r7], [f])
                $v = \(start)
                f = Fader("F", "\(target)", $v)
                """)
        }
        #expect(fader("gain", start: "1.5").passed)
        #expect(fader("gain", start: "3").codes == ["state"])
        #expect(fader("swing", start: "60").passed)
        #expect(fader("lpf", start: "60").codes == ["state"])
        #expect(fader("lpf", start: "true").codes == ["state"])
        #expect(fader("lpf", start: #""half""#).codes == ["state"])
        #expect(fader("lpf", start: "0.25 + 0.25").codes == ["state"])
        #expect(patch("$roll = 12").codes == ["state"])
    }

    @Test func aVariableThatIsReadMustBeDeclared() {
        let result = patch("""
            root = Patch([hats, kick], [indigo], [], [r7], [f])
            f = Fader("Gain", "gain", $gain)
            """)
        #expect(result.messages == ["$gain: it is used but never declared; add `$gain = <its starting value>` [state]"])
    }

    @Test func capsOnControlsPinsAndStatements() {
        func controls(_ count: Int, pinned: Bool) -> String {
            let names = (1...count).map { "c\($0)" }
            return (["root = Patch([hats, kick], [indigo], [], [r7], [\(names.joined(separator: ", "))])"]
                + names.map { "$\($0) = 1" }
                + names.map { pinned ? "\($0) = Pin(0, 4, Fader(\"\($0)\", \"gain\", $\($0)))" : "\($0) = Fader(\"\($0)\", \"gain\", $\($0))" })
                .joined(separator: "\n")
        }
        #expect(patch(controls(12, pinned: false)).passed)
        #expect(patch(controls(13, pinned: false)).codes == ["cap"])
        #expect(patch(controls(8, pinned: true)).passed)
        #expect(patch(controls(9, pinned: true)).codes == ["cap"])
        // 6 statements in the roll program, plus 28 pairs: 62.
        let many = patch((1...28).map { "$x\($0) = 0\n$y\($0) = 0" }.joined(separator: "\n"))
        #expect(many.codes == ["cap"])
    }

    /// Every issue of the failing step is reported together, so one repair turn can fix them all.
    @Test func allIssuesOfAStepAreReported() {
        let result = patch("""
            root = Patch([hats, kick], [indigo], [], [r7, a, b], [])
            a = Mute(["m99"], "drop it", hats, 7, 9)
            b = Accent(["m5"], "hit harder", hats, 0, 0.5, 2)
            """)
        #expect(result.failedStep == .values)
        #expect(Set(result.codes) == ["span", "unknown-mark", "range", "scope"])
    }

    // MARK: Step 6

    @MainActor @Test func theInstrumentHasTheLastWord() {
        let toy = ToyInstrument.demo()
        let section = UUID()
        let fine = gate.check(Programs.roll, base: nil, api: toy, section: section)
        #expect(fine.passed, "\(fine.messages)")
        // Something only the instrument knows: the kick is frozen.
        toy.frozenLanes = ["kick"]
        let frozen = gate.check(Programs.roll, base: nil, api: toy, section: section)
        #expect(frozen.failedStep == .native)
        #expect(frozen.messages == [#"kick: "kick" is frozen and cannot be changed [native]"#])
        #expect(frozen.config == nil)
    }
}
