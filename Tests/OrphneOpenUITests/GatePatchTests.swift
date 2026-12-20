import Foundation
import Testing
@testable import OrphneOpenUI

// Unreachable patch statements, deletion and partial roots, and ternaries.

@Suite struct GatePatchTests {
    let gate = Gate()

    // MARK: Test 5

    /// `mergeStatements` would drop the control and keep its variable, and the patch would "succeed" doing
    /// nothing. This was the most common failure of the cloud runs.
    @Test func aPatchThatAddsAControlWithoutRootIsRejectedUnreachable() {
        let result = gate.check("""
            $gain = 1
            vol = Fader("Gain", "gain", $gain)
            """, base: Programs.a, canvas: demoCanvas)
        #expect(result.failedStep == .orphans)
        #expect(result.codes == ["unreachable"])
        #expect(result.issues.first?.statement == "vol")
        #expect(result.issues.first?.description.hasSuffix("[unreachable]") == true)
        #expect(result.config == nil)

        // The same patch with root is accepted.
        let fixed = gate.check("""
            $gain = 1
            vol = Fader("Gain", "gain", $gain)
            root = Patch([hats, kick], [indigo], [], [], [vol])
            """, base: Programs.a, canvas: demoCanvas)
        #expect(fixed.passed, "\(fixed.messages)")
        #expect(fixed.config?.controls.map(\.id) == ["vol"])
    }

    /// A statement is reachable through another new statement, not only through root.
    @Test func aStatementReachedThroughAnotherPatchStatementIsNotAnOrphan() {
        let result = gate.check("""
            $gain = 1
            vol = Fader("Gain", "gain", $gain)
            pinned = Pin(0, 4, vol)
            root = Patch([hats, kick], [indigo], [], [], [pinned])
            """, base: Programs.a, canvas: demoCanvas)
        #expect(result.passed, "\(result.messages)")
        #expect(result.config?.controls.first?.span == BeatSpan(from: 0, to: 4))
        // The control is named by the statement root lists.
        #expect(result.config?.controls.first?.id == "pinned")
    }

    /// A whole program has no merge to drop anything, but a statement root does not reach is still dead text,
    /// and the parser would not have looked inside it.
    @Test func anOrphanInAWholeProgramIsRejectedToo() {
        let stray = gate.check(Programs.a + "\n" + #"spare = Ink("cyan", "delay", 0, 1)"#, base: nil, canvas: demoCanvas)
        #expect(stray.failedStep == .parse)
        #expect(stray.messages == ["spare: nothing reachable from root uses it [unreachable]"])
        let bad = gate.check(Programs.a + "\n" + #"spare = Ink("cyan", "magenta", 0, 1)"#, base: nil, canvas: demoCanvas)
        #expect(bad.failedStep == .orphans)
        #expect(bad.issues.contains { $0.statement == "spare" && $0.path == "/target" })
    }

    /// Deleting a variable something still reads is caught, and so is deleting one nothing reads (allowed).
    @Test func deletingAVariable() {
        #expect(gate.check("$roll = null", base: Programs.roll, canvas: demoCanvas).codes == ["state"])
        let both = gate.check("$roll = null\nr7 = null", base: Programs.roll, canvas: demoCanvas)
        #expect(both.passed, "\(both.messages)")
        #expect(both.program?.contains("$roll") == false)
    }

    // MARK: Test 6

    @Test func nullDeletesAStatementAndTakesItOutOfRoot() throws {
        let result = gate.check("r7 = null", base: Programs.roll, canvas: demoCanvas)
        #expect(result.passed, "\(result.messages)")
        let program = try #require(result.program)
        let names = ProgramText.statements(in: program).map(\.name)
        #expect(!names.contains("r7"))
        #expect(names.contains("hats"))
        #expect(program.contains("root = Patch([hats, kick], [indigo], [], [], [])"))
        #expect(result.config?.ops.isEmpty == true)
        // The variable only r7 used is still declared: state is the performer's. The gate says so.
        #expect(names.contains("$roll"))
        #expect(result.notes.contains { $0.contains("$roll") })
    }

    @Test func aPartialRootKeepsTheOldItems() throws {
        // The patch's root lists only the new reading and leaves out r7 and the indigo ink.
        let result = gate.check("""
            root = Patch([hats, kick], [], [], [r3], [])
            $feel3 = 0.6
            r3 = Feel(["m3"], "drunk bar 2", hats, 4, 8, "drunk", $feel3)
            """, base: Programs.roll, canvas: demoCanvas)
        #expect(result.passed, "\(result.messages)")
        #expect(result.keptInRoot == ["indigo", "r7"])
        let program = try #require(result.program)
        #expect(program.contains("root = Patch([hats, kick], [indigo], [], [r3, r7], [])"))
        #expect(result.config?.ops.map(\.id) == ["r3", "r7"])
        #expect(result.config?.inks.map(\.colour) == [.indigo])
    }

    @Test func aRootThatListsSomethingAndDeletesItInTheSamePatchDeletes() throws {
        let result = gate.check("""
            root = Patch([hats, kick], [indigo], [], [r7], [])
            r7 = null
            """, base: Programs.roll, canvas: demoCanvas)
        #expect(result.passed, "\(result.messages)")
        #expect(result.config?.ops.isEmpty == true)
    }

    @Test func replacingAStatementKeepsItsPlaceAndEverythingElse() throws {
        let result = gate.check(#"kick = Lane("kick", "sixteenth", 0.5)"#, base: Programs.c, canvas: demoCanvas)
        #expect(result.passed, "\(result.messages)")
        let before = try #require(gate.check(Programs.c, base: nil, canvas: demoCanvas).config)
        var expected = before
        expected.lanes[1].grid = .sixteenth
        expected.lanes[1].snap = 0.5
        #expect(result.config == expected)
    }

    // MARK: Test 7

    /// Nothing in the parser or the runtime notices this: the tree simply holds "bogus" once the switch is
    /// flipped. The gate evaluates every switch both ways.
    @Test func aTernaryWithABadEnumOnOneBranchIsRejected() {
        let result = gate.check("""
            root = Patch([hats, kick], [indigo, cyan], [], [], [dub])
            $dub = false
            dub = Toggle("Dub", $dub)
            cyan = Ink("cyan", $dub ? "bogus" : "delay", 0, 0.7)
            """, base: Programs.a, canvas: demoCanvas)
        #expect(result.failedStep == .values)
        #expect(result.issues.count == 1)
        let issue = result.issues.first
        #expect(issue?.statement == "cyan")
        #expect(issue?.path == "/target")
        #expect(issue?.message.contains(#"got "bogus""#) == true)
        #expect(issue?.message.hasSuffix("(with $dub = true)") == true)
    }

    @Test func theBadBranchIsFoundWhicheverWayTheSwitchIs() {
        let program = """
            root = Patch([hats, kick], [indigo, cyan], [], [], [dub])
            hats = Lane("hat", "free", 0)
            kick = Lane("kick", "free", 0)
            indigo = Ink("indigo", "open", 0, 1)
            $dub = false
            dub = Toggle("Dub", $dub)
            cyan = Ink("cyan", $dub ? "delay" : "bogus", 0, 0.7)
            """
        // Live branch bad.
        #expect(gate.check(program, base: nil, canvas: demoCanvas).failedStep == .values)
        // The performer has it switched on, so the bad branch is the hidden one.
        let hidden = gate.check(program, base: nil, state: ["$dub": .bool(true)], canvas: demoCanvas)
        #expect(hidden.failedStep == .values)
        #expect(hidden.issues.first?.message.hasSuffix("(with $dub = false)") == true)
    }

    /// The rule is about values, not only enums: a ternary can hide a span or a target too.
    @Test func aTernaryThatHidesAValueOutOfRangeIsRejected() {
        let result = gate.check("""
            root = Patch([hats, kick], [indigo], [], [r7], [wide])
            $wide = false
            wide = Toggle("Wide", $wide)
            r7 = Mute(["m7"], "drop the end", hats, $wide ? 0 : 7, 8)
            """, base: Programs.a, canvas: demoCanvas)
        #expect(result.failedStep == .values)
        #expect(result.codes == ["scope"])
        #expect(result.issues.first?.message.contains("(with $wide = true)") == true)
    }

    @Test func aGoodTernaryPassesAndCompilesTheLiveBranch() {
        let program = """
            root = Patch([hats, kick], [indigo, cyan], [], [], [dub])
            $dub = false
            dub = Toggle("Dub", $dub)
            cyan = Ink("cyan", $dub ? "delay" : "lpf", 0, 0.7)
            """
        let off = gate.check(program, base: Programs.a, canvas: demoCanvas)
        #expect(off.passed, "\(off.messages)")
        #expect(off.config?.inks.last?.target == .lpf)
        #expect(off.config?.controls == [.init(id: "dub", label: "Dub", kind: .toggle, value: 0, span: nil, variable: "$dub")])
        let on = gate.check(program, base: Programs.a, state: ["$dub": .bool(true)], canvas: demoCanvas)
        #expect(on.config?.inks.last?.target == .delay)
        #expect(on.config?.controls.first?.value == 1)
    }

    // MARK: Relationships: one variable, several statements

    /// A fader other statements compute with is tried at both ends and once between, the way a switch is tried
    /// both ways. Here the kick's level goes below zero at the top of the fader.
    @Test func anExpressionThatLeavesItsRangeAtTheTopOfTheFaderIsRejected() {
        let program = Programs.build.replacingOccurrences(of: "1 - 0.8 * $build", with: "1 - 1.5 * $build")
        let result = gate.check(program, base: nil, canvas: demoCanvas)
        #expect(result.failedStep == .values)
        #expect(result.messages == ["r4: end: -0.5 is outside 0-1 (with $build = 1) [range]"])
        // Wherever the performer has left the fader, the answer is the same.
        #expect(gate.check(program, base: nil, state: ["$build": .number(0.2)], canvas: demoCanvas).codes == ["range"])
    }

    @Test func aTernaryOnANumberIsCheckedOnBothSides() {
        let program = Programs.build.replacingOccurrences(of: #""drive""#, with: #""bogus""#)
        let result = gate.check(program, base: nil, canvas: demoCanvas)
        #expect(result.failedStep == .values)
        #expect(result.issues.count == 1)
        #expect(result.issues.first?.statement == "indigo")
        #expect(result.issues.first?.message.hasSuffix("(with $build = 1)") == true)
    }

    /// 1 + 3 * $build is whole at both ends of the fader and nowhere between.
    @Test func aComputedRateMustBeRounded() {
        let program = Programs.build.replacingOccurrences(of: "@Round(1 + 3 * $build)", with: "1 + 3 * $build")
        let result = gate.check(program, base: nil, canvas: demoCanvas)
        #expect(result.failedStep == .values)
        #expect(result.issues.count == 1)
        #expect(result.issues.first?.path == "/rate")
        #expect(result.issues.first?.message.contains("@Round") == true)
        #expect(result.issues.first?.message.hasSuffix("(with $build = 0.37)") == true)
    }

    @Test func aBoundVariableIsSweptOverTheRangeOfItsControl() {
        func uses(_ ranges: [(ClosedRange<Double>?, Bool)]) -> [BindingUse] {
            ranges.map { BindingUse(variable: "$v", statement: "s", argument: "value", range: $0.0, integral: $0.1) }
        }
        #expect(Gate.sweepPoints(of: "$v", in: uses([(0...1, false)])) == [0, 1, 0.37])
        // Bound to two faders: the wider travel.
        #expect(Gate.sweepPoints(of: "$v", in: uses([(0...1, false), (0...2, false)])) == [0, 2, 0.74])
        // A stutter rate moves in whole steps.
        #expect(Gate.sweepPoints(of: "$v", in: uses([(1...8, true)])) == [1, 8, 4])
        // No control moves it, or only a switch: it never changes.
        #expect(Gate.sweepPoints(of: "$v", in: []) == [])
        #expect(Gate.sweepPoints(of: "$v", in: uses([(nil, false)])) == [])
        #expect(Gate.sweepPoints(of: "$other", in: uses([(0...1, false)])) == [])
    }

    // MARK: A second writer upgrades a reading (the seam for "W0 first, W2 after")

    /// A template's reading is applied at once; a slower writer's better one then replaces it by name. The gate
    /// needs nothing new for this: same statement name, same mark, and the performer's value is left alone.
    @Test func aLaterPatchUpgradesAReadingByName() throws {
        let template = gate.check("""
            root = Patch([hats, kick], [indigo], [], [r7], [])
            $roll = 2
            r7 = Stutter(["m7"], "roll", hats, 7, 8, $roll)
            """, base: Programs.a, canvas: demoCanvas)
        #expect(template.passed, "\(template.messages)")
        // The performer drags the roll to 5 before the second writer answers.
        let state: ProgramState = ["$roll": .number(5)]
        let upgrade = gate.check(#"r7 = Stutter(["m7"], "roll into the turnaround", hats, 7.5, 8, $roll)"#,
                                 base: template.program, state: state, canvas: demoCanvas)
        #expect(upgrade.passed, "\(upgrade.messages)")
        #expect(upgrade.config?.ops == [
            FreehandOp(id: "r7", marks: ["m7"], says: "roll into the turnaround", lane: "hat", span: BeatSpan(from: 7.5, to: 8),
                       action: .stutter(rate: 5), variable: "$roll"),
        ])
        // An upgrade under a new name would be a second reading of the same mark.
        let renamed = gate.check("""
            root = Patch([hats, kick], [indigo], [], [roll7], [])
            roll7 = Stutter(["m7"], "roll into the turnaround", hats, 7.5, 8, $roll)
            """, base: template.program, state: state, canvas: demoCanvas)
        #expect(renamed.codes == ["mark-reused"])
        // And it cannot reach further than the mark did, whatever the first writer wrote.
        let wider = gate.check(#"r7 = Stutter(["m7"], "roll the whole bar", hats, 4, 8, $roll)"#,
                               base: template.program, state: state, canvas: demoCanvas)
        #expect(wider.codes == ["scope"])
    }

    @Test func switchCombinationsCoverEveryPositionUpToFour() {
        let live: [String: ProgramState.Value] = ["$a": .bool(true), "$b": .bool(false)]
        let two = Gate.combinations(of: ["$a", "$b"], current: live)
        #expect(two.count == 4)
        #expect(two[0].map(\.on) == [true, false])  // the live position first
        #expect(Set(two.map { $0.map(\.on) }).count == 4)
        #expect(Gate.combinations(of: [], current: [:]).count == 1)
        let six = Gate.combinations(of: (1...6).map { "$s\($0)" }, current: [:])
        #expect(six.count == 1 + 6 + 2)
    }
}
