import Foundation
import Testing
@testable import OrphneOpenUI

// Gate steps 1 and 2 on their own: reading statements out of a reply, and merging root.

@Suite struct ProgramTextTests {
    func names(_ text: String) -> [String] { ProgramText.statements(in: text).map(\.name) }

    @Test func proseFencesAndCommentsAreDropped() {
        let reply = """
            Sure! Here is the patch:

            ```openui
            // roll the end of the bar
            $roll = 3   # starts at three
            r7 = Stutter(["m7"], "roll the last beat", hats, 7, 8, $roll) // the zigzag
            ```

            Let me know if x = 5 works for you.
            """
        let statements = ProgramText.statements(in: reply)
        #expect(statements == [
            ProgramStatement(name: "$roll", expression: "3"),
            ProgramStatement(name: "r7", expression: #"Stutter(["m7"], "roll the last beat", hats, 7, 8, $roll)"#),
        ])
        #expect(statements[1].text == #"r7 = Stutter(["m7"], "roll the last beat", hats, 7, 8, $roll)"#)
    }

    @Test func aCommentMarkerInsideAStringIsText() {
        let statements = ProgramText.statements(in: ##"f = Fader("Hat #1 // loud", "gain", $g)"##)
        #expect(statements.first?.expression == ##"Fader("Hat #1 // loud", "gain", $g)"##)
    }

    @Test func withoutFencesEveryStatementLineIsRead() {
        #expect(names("Here you go.\n$a = 1\nb = Mute([\"m1\"], \"x\", hats, 0, 1)\nDone.") == ["$a", "b"])
        // A fence with no statements in it (a shell snippet, say) does not hide the statements outside.
        #expect(names("```\nnpm run generate\n```\nb = null") == ["b"])
    }

    /// Reading one statement per line would lose the rest of any statement a model wrapped.
    @Test func aStatementMaySpanLines() {
        let text = """
            root = Patch(
              [hats, kick],
              [violet, indigo, blue],
              [], [r7], []
            )
            cyan = Ink("cyan", $dub
              ? "delay"
              : "lpf", 0, 1)
            mode = $dub
              ? "delay"
              : "lpf"
            last = 1
            """
        let statements = ProgramText.statements(in: text)
        #expect(statements.map(\.name) == ["root", "cyan", "mode", "last"])
        #expect(statements.map(\.isComplete) == [true, true, true, true])
        #expect(ProgramText.arguments(of: statements[0].expression, callee: "Patch")?.count == 5)
        #expect(statements[2].expression.contains(#": "lpf""#))
    }

    @Test func aComparisonIsNotAStatement() {
        #expect(names("x == 3\ny = x == 3 ? 1 : 2") == ["y"])
        #expect(names("3 = x\n= 4\n$ = 1") == [])
    }

    @Test func aCutOffStatementIsMarkedIncomplete() {
        #expect(ProgramText.statements(in: #"r7 = Stutter(["m7"], "roll the la"#).map(\.isComplete) == [false])
        #expect(ProgramText.statements(in: #"r7 = Stutter(["m7"], "roll", hats"#).map(\.isComplete) == [false])
        #expect(ProgramText.statements(in: "a = 1\nr7 = Mute([").map(\.isComplete) == [true, false])
    }

    @Test func stateAndDeletionAreRecognised() {
        let statements = ProgramText.statements(in: "$roll = 3\nr7 = null\nkick = Lane(\"kick\", \"blue\", \"free\", 0)")
        #expect(statements.map(\.isState) == [true, false, false])
        #expect(statements.map(\.isDeletion) == [false, true, false])
    }

    /// A repair turn's lines are added to the first answer's.
    @Test func accumulateKeepsFirstOrderAndLastText() {
        let merged = ProgramText.accumulate(["a = 1\nb = 2", "b = 3\nc = 4"])
        #expect(merged.map(\.text) == ["a = 1", "b = 3", "c = 4"])
    }

    @Test func splitTopLevelIgnoresNestedCommas() {
        #expect(ProgramText.splitTopLevel(#"hats, Lane("a, b", "violet"), [1, 2], {k: (1, 2)}"#)
            == ["hats", #"Lane("a, b", "violet")"#, "[1, 2]", "{k: (1, 2)}"])
        #expect(ProgramText.splitTopLevel("") == [])
        #expect(ProgramText.splitTopLevel(" a , ") == ["a"])
    }

    @Test func argumentsOfACall() {
        #expect(ProgramText.arguments(of: "Patch([a, b], [], [c])", callee: "Patch") == ["[a, b]", "[]", "[c]"])
        #expect(ProgramText.arguments(of: "Patch ()", callee: "Patch") == [])
        #expect(ProgramText.arguments(of: "Stack([a])", callee: "Patch") == nil)
        #expect(ProgramText.arguments(of: "Patch([a]) + Patch([b])", callee: "Patch") == nil)
        #expect(ProgramText.arguments(of: "$x ? Patch([a]) : Patch([b])", callee: "Patch") == nil)
    }

    @Test func namedArgumentsAreFoundOnlyDirectlyInsideACall() {
        #expect(ProgramText.namedArguments(in: #"Lane(name: "hat", ink: "violet")"#) == ["name", "ink"])
        #expect(ProgramText.namedArguments(in: #"Pin(0, 4, Fader(label: "Gain", "gain", $g))"#) == ["label"])
        #expect(ProgramText.namedArguments(in: #"Ink("cyan", $dub ? "delay" : "lpf", 0, 1)"#) == [])
        #expect(ProgramText.namedArguments(in: #"Toggle("Dub: on", $dub)"#) == [])
        #expect(ProgramText.namedArguments(in: #"Thing({a: 1, b: 2}, [x, y])"#) == [])
        #expect(ProgramText.namedArguments(in: #"Lane(kick ? "a" : "b")"#) == [])
    }

    @Test func referencesAreStatementsAndVariablesOnly() {
        let refs = ProgramText.references(in: #"Stutter(["m7"], "roll hats", hats, 7, 8, $roll)"#)
        #expect(refs.statements == ["hats"])
        #expect(refs.variables == ["$roll"])
        let mixed = ProgramText.references(in: #"Ink("cyan", $dub ? "delay" : mode, 1e3, true ? null : other.field, {key: thing})"#)
        #expect(mixed.statements == ["mode", "other", "thing"])
        #expect(mixed.variables == ["$dub"])
        #expect(ProgramText.references(in: "Patch([hats, kick, hats], [], [], [], [])").statements == ["hats", "kick"])
    }

    @Test func computedVariablesAreTheOnesInsideAnExpression() {
        #expect(ProgramText.computedVariables(in: #"Fader("Gain", "gain", $g, hats)"#) == [])
        #expect(ProgramText.computedVariables(in: #"Ramp(["m4"], "duck", kick, 6, 8, "level", 1, 1 - 0.8 * $build)"#) == ["$build"])
        #expect(ProgramText.computedVariables(in: #"Stutter(["m7"], "roll", hats, 7, 8, @Round(1 + 3 * $build))"#) == ["$build"])
        #expect(ProgramText.computedVariables(in: #"Ink("cyan", $dub ? "delay" : "lpf", $lo, $hi * 2)"#) == ["$dub", "$hi"])
        #expect(ProgramText.computedVariables(in: #"Toggle("costs $5 - cheap", $on)"#) == [])
        #expect(ProgramText.computedVariables(in: "$a") == [])
        #expect(ProgramText.computedVariables(in: "-$a") == ["$a"])
        #expect(ProgramText.computedVariables(in: "[$a, $b + 1]") == ["$b"])
    }
}

@Suite struct RootReconcileTests {
    func root(base: String, patch: String) -> RootReconcile.Outcome {
        RootReconcile.reconcile(base: ProgramText.statements(in: base), patch: ProgramText.statements(in: patch), rootComponent: "Patch")
    }

    let base = "root = Patch([hats, kick], [violet, indigo], [], [r7, r3], [vol])"

    @Test func listsAreUnionedPatchItemsFirst() {
        let outcome = root(base: base, patch: "root = Patch([kick, snare], [violet], [], [r9], [])\nr9 = null")
        #expect(outcome.patch.first?.text == "root = Patch([kick, snare, hats], [violet, indigo], [], [r7, r3], [vol])")
        #expect(outcome.kept == ["hats", "indigo", "r7", "r3", "vol"])
        #expect(outcome.notes.count == 1)
    }

    @Test func aPatchWithoutRootOrDeletionsIsLeftAlone() {
        let outcome = root(base: base, patch: #"kick = Lane("kick", "eighth", 1)"#)
        #expect(outcome.patch.map(\.name) == ["kick"])
        #expect(outcome.kept.isEmpty && outcome.notes.isEmpty)
    }

    @Test func aDeletionWithoutRootRewritesRoot() {
        let outcome = root(base: base, patch: "r3 = null")
        #expect(outcome.patch.map(\.text) == ["r3 = null", "root = Patch([hats, kick], [violet, indigo], [], [r7], [vol])"])
        // Nothing was "kept": the patch wrote no root to leave anything out of.
        #expect(outcome.kept.isEmpty)
    }

    @Test func deletingAVariableDoesNotTouchRoot() {
        #expect(root(base: base, patch: "$roll = null").patch.map(\.name) == ["$roll"])
    }

    @Test func aShorterRootKeepsTheListsItLeftOff() {
        let outcome = root(base: base, patch: "root = Patch([hats, kick], [violet, indigo])")
        #expect(outcome.patch.first?.text == "root = Patch([hats, kick], [violet, indigo], [], [r7, r3], [vol])")
    }

    @Test func inlineItemsAreComparedAsWritten() {
        let outcome = root(base: #"root = Patch([Lane("hat", "free", 0)], [], [], [], [])"#,
                           patch: #"root = Patch([Lane("hat", "free", 0), kick], [], [], [], [])"#)
        #expect(outcome.patch.first?.text == #"root = Patch([Lane("hat", "free", 0), kick], [], [], [], [])"#)
        #expect(outcome.kept.isEmpty)
    }

    /// The gate refuses a root it cannot merge, so nothing can be dropped by one.
    @Test func theGateRejectsARootThatIsNotWrittenAsLists() {
        let gate = Gate()
        let indirect = gate.check("lanes = [hats, kick]\nroot = Patch(lanes, [violet, indigo, blue], [], [], [])", base: Programs.roll, canvas: demoCanvas)
        #expect(indirect.failedStep == .reconcileRoot)
        #expect(indirect.codes == ["root"])
        #expect(gate.check("root = null", base: Programs.roll, canvas: demoCanvas).failedStep == .reconcileRoot)
        #expect(gate.check(#"root = Lane("hat", "free", 0)"#, base: nil, canvas: demoCanvas).failedStep == .reconcileRoot)
        // No root at all in a whole program.
        let none = gate.check(#"hats = Lane("hat", "free", 0)"#, base: nil, canvas: demoCanvas)
        #expect(!none.passed)
        #expect(none.config == nil)
    }
}
