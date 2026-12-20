import Foundation
import Testing
@testable import OrphneOpenUI

// The negative fixtures from on-device runs are rejected. Each is something an on-device model actually wrote
// on an iPad, moved onto this library.

@Suite struct GateNegativeTests {
    let gate = Gate()

    /// A patch against program A.
    func patch(_ text: String, base: String = Programs.a, canvas: Gate.Canvas = demoCanvas) -> GateResult {
        gate.check(text, base: base, canvas: canvas)
    }

    /// The parser never looks inside a statement root does not reach, so this one's bad values would pass
    /// unseen and the merge would then drop the statement. The gate reports both.
    @Test func anOrphanWithABadEnumIsRejected() {
        let result = patch(#"x = Ink("cyan", "magenta", 0, 1)"#)
        #expect(result.failedStep == .orphans)
        #expect(result.issues.contains { $0.code == "unreachable" && $0.statement == "x" })
        #expect(result.issues.contains { $0.statement == "x" && $0.path == "/target" && $0.message.contains("magenta") })
        #expect(result.config == nil)
    }

    /// The bad enum is still caught when root does list the statement.
    @Test func aBadEnumInAListedStatementIsRejected() {
        let result = patch("""
            root = Patch([hats, kick], [indigo, x], [], [], [])
            x = Ink("cyan", "magenta", 0, 1)
            """)
        #expect(!result.passed)
        #expect(result.issues.contains { $0.statement == "x" && $0.path == "/target" })
        #expect(!result.codes.contains("unreachable"))
    }

    /// On the iPad a model wrote `Button("Go", "@Set(...)")`: an action as a string. This library has no
    /// actions; its two-way arguments are where the same mistake lands.
    @Test func anActionOrBindingWrittenAsAStringIsRejected() {
        let action = patch("""
            root = Patch([hats, kick], [indigo], [], [], [dub])
            dub = Toggle("Dub", "@Set($dub, true)")
            """)
        #expect(!action.passed)
        #expect(action.issues.contains { $0.statement == "dub" && $0.path == "/on" })

        let binding = patch("""
            root = Patch([hats, kick], [indigo], [], [], [vol])
            $gain = 1
            vol = Fader("Gain", "gain", "$gain")
            """)
        #expect(!binding.passed)
        #expect(binding.issues.contains { $0.statement == "vol" && $0.path == "/value" })
    }

    /// The parser prints `Int` as `number`, so `0.1` passes it. Ours does not.
    @Test func aFractionInAnIntegerFieldIsRejected() {
        let slice = gate.check("cuts = Slices(brk, [SliceGroup([0.1, 2])])", base: breakProgram, canvas: breakCanvas)
        #expect(slice.failedStep == .values)
        #expect(slice.issues.contains { $0.statement == "cuts" && $0.message.contains("0.1 is not a whole number") })

        let rate = patch("""
            root = Patch([hats, kick], [indigo], [], [r7], [])
            r7 = Stutter(["m7"], "roll", hats, 7, 8, 0.1)
            """)
        #expect(rate.failedStep == .values)
        #expect(rate.issues.contains { $0.statement == "r7" && $0.path == "/rate" })

        // A bound rate: the variable's starting value has to be whole too.
        let bound = patch("""
            root = Patch([hats, kick], [indigo], [], [r7], [])
            $roll = 2.5
            r7 = Stutter(["m7"], "roll", hats, 7, 8, $roll)
            """)
        #expect(bound.failedStep == .values)
        #expect(bound.issues.contains { $0.code == "state" && $0.statement == "$roll" })
    }

    @Test func aReferenceToAMissingMarkIsRejected() {
        let result = patch("""
            root = Patch([hats, kick], [indigo], [], [r9], [])
            r9 = Mute(["m99"], "drop it", hats, 7, 8)
            """)
        #expect(result.failedStep == .values)
        #expect(result.codes == ["unknown-mark"])
        #expect(result.messages == [#"r9: there is no drawn mark "m99" on this canvas [unknown-mark]"#])
    }

    @Test func aReferenceToAMissingSliceIsRejected() {
        let result = gate.check(#"cuts = Slices(brk, [SliceGroup([0, 8], "tight")])"#, base: breakProgram, canvas: breakCanvas)
        #expect(result.failedStep == .values)
        #expect(result.messages == ["cuts: there is no slice 8 on break: it has 8, numbered from 0 [unknown-slice]"])

        // And slices on a lane with no cuts at all.
        let none = patch("""
            root = Patch([hats, kick], [indigo], [cuts], [], [])
            cuts = Slices(hats, [SliceGroup([0])])
            """)
        #expect(none.codes == ["unknown-slice"])
    }

    @Test func aReferenceToAMissingStatementOrLaneIsRejected() {
        let statement = patch("""
            root = Patch([hats, kick], [indigo], [], [r7], [])
            r7 = Mute(["m7"], "drop it", snare, 7, 8)
            """)
        #expect(statement.messages == ["r7: `snare` is not defined: no statement has that name [unresolved]"])

        // Deleting a lane a reading still plays leaves the same hole, in a statement the patch never wrote.
        let deleted = gate.check("hats = null", base: Programs.roll, canvas: demoCanvas)
        #expect(deleted.failedStep == .parse)
        #expect(deleted.messages == ["r7: `hats` is not defined: no statement has that name [unresolved]"])

        let lane = patch(#"kick = Lane("cowbell", "free", 0)"#)
        #expect(lane.failedStep == .values)
        #expect(lane.codes == ["unknown-lane"])
    }

    /// The parser silently takes the last of two statements with one name.
    @Test func aDuplicateIdIsRejected() {
        let result = patch("""
            hats = Lane("hat", "eighth", 1)
            hats = Lane("hat", "sixteenth", 1)
            """)
        #expect(result.failedStep == .extract)
        #expect(result.messages == ["hats: defined 2 times; define each name once [duplicate]"])
    }

    /// `Lane(name: "hat", ...)` parses into a storm of unrelated errors. The gate names the real mistake.
    @Test func namedArgumentsAreRejected() {
        let result = patch(#"hats = Lane(name: "hat", ink: "violet", grid: "eighth", snap: 1)"#)
        #expect(result.failedStep == .extract)
        #expect(result.codes == ["named-argument"])
        #expect(result.issues.first?.message.contains("`name:`") == true)
        // A colon inside a string or a ternary is not a named argument.
        let fine = patch("""
            root = Patch([hats, kick], [indigo, cyan], [], [], [dub])
            $dub = false
            dub = Toggle("Dub: on", $dub)
            cyan = Ink("cyan", $dub ? "delay" : "lpf", 0, 1)
            """)
        #expect(fine.passed, "\(fine.messages)")
    }

    @Test func aReplyWithNoStatementsIsRejected() {
        let result = patch("Sure! I made the hats roll at the end of the bar.")
        #expect(result.failedStep == .extract)
        #expect(result.codes == ["empty"])
    }

    @Test func aReplyCutOffMidStatementIsRejected() {
        let result = patch(#"r7 = Stutter(["m7"], "roll the la"#)
        #expect(result.failedStep == .extract)
        #expect(result.codes == ["incomplete"])
    }

    /// A failed patch changes nothing: no config comes back, whatever step stopped it.
    @Test func aFailedPatchCarriesNoConfig() {
        for text in ["nothing here", #"x = Ink("cyan", "magenta", 0, 1)"#, #"kick = Lane("cowbell", "free", 0)"#] {
            let result = patch(text)
            #expect(!result.passed)
            #expect(result.config == nil)
        }
    }
}
