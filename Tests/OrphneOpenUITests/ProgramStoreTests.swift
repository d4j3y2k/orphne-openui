import Foundation
import Testing
@testable import OrphneOpenUI

@MainActor
@Suite struct ProgramStoreTests {
    static let rollPatch = """
        $roll = 3
        r7 = Stutter(["m7"], "roll the last beat", hats, 7, 8, $roll)
        root = Patch([], [], [], [r7], [])
        """

    @Test func theFirstProgramIsVersionZeroAndIsPlaying() throws {
        let (store, toy) = try toyStore()
        #expect(store.versions.map(\.id) == [0])
        #expect(!store.canUndo)
        #expect(toy.live == store.config)
        #expect(throws: ProgramStoreError.self) {
            _ = try ProgramStore(program: "root = Patch([nope], [], [], [], [])", api: ToyInstrument.demo(), section: UUID())
        }
    }

    /// An invalid program leaves the old one playing, with no undo entry.
    @Test func anInvalidPatchLeavesTheOldProgramPlaying() throws {
        let (store, toy) = try toyStore()
        let (text, config, applies) = (store.program, store.config, toy.history.count)
        let bad = [
            #"r7 = Stutter(["m7"], "roll", hats, 7, 9, 3)\#nroot = Patch([], [], [], [r7], [])"#,   // past the loop end
            #"r7 = Stutter(["m7"], "roll", hats, 7, 8, 3)"#,                                        // root never lists it
            "here is a patch, enjoy",                                                                // no statements
            #"indigo = Ink("indigo", "loud", 0, 1)"#,                                                  // not a target
        ]
        for patch in bad {
            let result = store.submit(patch, author: .model("test"))
            #expect(!result.passed, "\(patch)")
        }
        #expect(store.program == text && store.config == config)
        #expect(store.versions.count == 1 && !store.canUndo)
        #expect(toy.history.count == applies && toy.live == config)

        // The instrument's own refusal counts the same way.
        toy.frozenLanes = ["hat"]
        let refused = store.submit(Self.rollPatch, author: .onDevice)
        #expect(refused.failedStep == .native)
        #expect(store.program == text && store.versions.count == 1 && toy.live == config)
    }

    /// Undo restores the text, the values and the compiled config byte for byte.
    @Test func undoIsByteExact() throws {
        let (store, toy) = try toyStore()
        let text = Data(store.program.utf8)
        let state = try jsonBytes(store.state)
        let config = try jsonBytes(store.config)

        #expect(store.submit(Self.rollPatch, author: .onDevice, at: .nextBeat).passed)
        #expect(store.setValue(.number(6), for: "$roll"))
        #expect(store.versions.count == 2 && store.program.contains("r7 = Stutter"))
        #expect(toy.history.last?.moment == .nextBeat)

        #expect(store.undo())
        #expect(Data(store.program.utf8) == text)
        #expect(try jsonBytes(store.state) == state)
        #expect(try jsonBytes(store.config) == config)
        #expect(try jsonBytes(try #require(toy.live)) == config)
        #expect(toy.history.last?.moment == .nextBar)
        #expect(!store.canUndo && !store.undo())
    }

    /// ONE HISTORY (Dec 16): the host's history is told before every version, and can give back what an undo
    /// removed, byte for byte: the text, the values the performer set, and the compiled config.
    @Test func redoGivesBackWhatUndoRemoved_andTheHostIsToldBeforeEveryVersion() throws {
        let (store, toy) = try toyStore()
        var steps = 0
        var versionsWhenTold: [Int] = []
        store.willStep = { _ in
            steps += 1
            versionsWhenTold.append(store.current.id)
        }
        #expect(store.submit(Self.rollPatch, author: .onDevice, mark: "m7", at: .nextBeat).passed)
        #expect(store.setValue(.number(6), for: "$roll"))
        #expect(steps == 1 && versionsWhenTold == [0], "told once, before the version: a drag changes it in place")
        #expect(!store.submit("here is a patch, enjoy", author: .model("test")).passed)
        #expect(steps == 1, "a patch that does not pass is no step")
        let text = Data(store.program.utf8)
        let state = try jsonBytes(store.state)
        let config = try jsonBytes(store.config)
        let before = store.versions

        #expect(store.undo())
        let undone = before.filter { $0.id > store.current.id }
        #expect(undone.count == 1 && steps == 1, "an undo is no step")
        #expect(store.restore(undone, at: .nextBeat))
        #expect(steps == 1, "nor is a redo")
        #expect(Data(store.program.utf8) == text)
        #expect(try jsonBytes(store.state) == state)
        #expect(try jsonBytes(store.config) == config)
        #expect(try jsonBytes(try #require(toy.live)) == config)
        #expect(toy.history.last?.moment == .nextBeat)
        #expect(store.versions.map(\.id) == before.map(\.id))
        #expect(store.undo(), "and it can be undone again")

        // What does not follow the live version is refused, with nothing changed.
        #expect(store.submit(#"kick = Lane("kick", "eighth", 1)"#, author: .hand).passed)
        let live = store.program
        #expect(!store.restore(undone))
        #expect(!store.restore([]))
        #expect(store.program == live)
        #expect(steps == 2)
    }

    /// A version that joins the live one's group is the same gesture; any other is a new one.
    @Test func theHostIsToldWhetherAVersionContinuesTheGesture() throws {
        let (store, _) = try toyStore()
        var continued: [Bool] = []
        store.willStep = { continued.append($0) }
        let group = store.newGroup()
        #expect(store.submit(Self.rollPatch, author: .onDevice, mark: "m7", group: group).passed)
        #expect(store.submit(#"r7 = Stutter(["m7"], "a hard roll into the turn", hats, 7, 8, $roll)"#, author: .model("test"), mark: "m7", group: group).passed)
        #expect(store.submit(#"kick = Lane("kick", "eighth", 1)"#, author: .hand).passed)
        #expect(continued == [false, true, false])
        // A native edit's own version (a Snap reset) is a new gesture too.
        _ = store.recordNativeEdit()
        #expect(continued == [false, true, false, false])
    }

    /// A template's reading and its refinement are one gesture: one undo removes both.
    @Test func oneUndoRemovesAWholeGroup() throws {
        let (store, _) = try toyStore()
        let before = store.program
        let group = store.newGroup()
        #expect(store.submit(Self.rollPatch, author: .onDevice, mark: "m7", group: group).passed)
        #expect(store.submit(#"r7 = Stutter(["m7"], "a hard roll into the turn", hats, 7, 8, $roll)"#, author: .model("test"), mark: "m7", group: group).passed)
        #expect(store.submit(#"kick = Lane("kick", "eighth", 1)"#, author: .hand).passed)
        #expect(store.versions.map(\.group) == [0, group, group, group + 1])
        #expect(store.holds(group: group))

        #expect(store.undo())   // the hand edit
        #expect(store.program.contains("a hard roll"))
        #expect(store.undo())   // the reading and its refinement together
        #expect(store.program == before && !store.holds(group: group))
    }

    @Test func aPatchThatChangesNothingMakesNoVersion() throws {
        let (store, toy) = try toyStore()
        let applies = toy.history.count
        #expect(store.submit(#"hats = Lane("hat", "free", 0)"#, author: .hand).passed)
        #expect(store.versions.count == 1 && toy.history.count == applies)
    }

    /// Moving a control: the value changes, the program text does not, and no undo entry is made.
    @Test func movingAControlNeverRewritesTheProgram() throws {
        let (store, toy) = try toyStore()
        #expect(store.submit(Self.rollPatch, author: .onDevice).passed)
        let text = Data(store.program.utf8)
        let (versions, applies) = (store.versions.count, toy.history.count)
        #expect(store.value(of: "$roll") == .number(3))

        #expect(store.setValue(.number(5), for: "$roll"))
        #expect(Data(store.program.utf8) == text)
        #expect(store.value(of: "$roll") == .number(5) && store.state["$roll"] == .number(5))
        #expect(store.controls.first?.value == 5)
        #expect(store.versions.count == versions && toy.history.count == applies)
        #expect(toy.controlMoves.map(\.id) == ["r7"] && toy.controlMoves.last?.value == 5)
        // The instrument, told only through setControl, plays what the store compiled.
        #expect(toy.live == store.config)
        #expect(toy.liveHits().contains { $0.sub == 4 })

        // A value past the fader's travel is held at its end, and a rate lands on a whole step.
        #expect(store.setValue(.number(12), for: "$roll"))
        #expect(store.value(of: "$roll") == .number(8) && toy.live == store.config)
        #expect(store.setValue(.number(2.4), for: "$roll"))
        #expect(store.value(of: "$roll") == .number(2) && toy.live == store.config)
    }

    /// One fader other statements compute with: the store applies the recompiled config, since `setControl`
    /// alone cannot carry `1 - 0.8 * $build`.
    @Test func aComputedRelationshipIsReapplied() throws {
        let (store, toy) = try toyStore(Programs.build)
        let applies = toy.history.count
        #expect(store.setValue(.number(1), for: "$build"))
        #expect(toy.history.count == applies + 1 && toy.history.last?.moment == .nextBeat)
        #expect(toy.live == store.config)
        #expect(store.config.ops.first { $0.id == "r7" }?.action == .stutter(rate: 4))
        #expect(store.program == ProgramText.join(ProgramText.statements(in: Programs.build)) || store.program.contains("$build = 0"))
    }
}
