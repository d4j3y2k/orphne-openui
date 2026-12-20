import Testing
@testable import OrphneOpenUI

/// SCOPE: a panel's faders put on other instruments (`SummonLanes.rescoped`). The rule is text in, text out; what
/// an instrument has of its own is given by the caller.
@Suite struct SummonScopeTests {
    private let program = """
    hat = Lane("hat")
    bass = Lane("bass")
    lead = Lane("lead")
    $room5 = 0.55
    $size5 = 0.75
    wash5 = Fader("Room", "room", $room5)
    p5 = Panel(["m5"], "reverb", [wash5, Fader("Echo", "delay", 0.1 + 0.4 * $room5), Fader("Size ◇", "roomSize", $size5)])
    root = Patch([], [], [], [], [p5])
    """

    /// Every lane has a room and a delay of its own; the room's size is only the canvas's.
    private func own(_ target: ControlTarget, _ lane: String) -> Bool { [.room, .delay, .gain].contains(target) }
    private func wide(_ target: ControlTarget) -> Bool { [.room, .delay, .roomSize].contains(target) }

    private func apply(_ changes: [ProgramStatement], to text: String) -> String {
        var out = ProgramText.statements(in: text)
        for change in changes {
            if let index = out.firstIndex(where: { $0.name == change.name }) {
                if change.expression == "null" { out.remove(at: index) } else { out[index] = change }
            } else { out.append(change) }
        }
        return ProgramText.join(out)
    }

    @Test func aPanelForEveryone_isPutOnTwoInstruments_eachFaderOnceForEach_onTheSameVariable() {
        let changes = SummonLanes.rescoped(panel: "p5", in: ProgramText.statements(in: program), to: ["bass", "lead"], own: own, wide: wide)
        #expect(changes.map(\.name) == ["wash5", "p5"])
        #expect(changes[0].expression == #"Fader("Room", "room", $room5, bass)"#, "the statement stays, on the first of them")
        #expect(changes[1].expression == #"Panel(["m5"], "reverb", [wash5, Fader("Room", "room", $room5, lead), "#
            + #"Fader("Echo", "delay", 0.1 + 0.4 * $room5, bass), Fader("Echo", "delay", 0.1 + 0.4 * $room5, lead), Fader("Size ◇", "roomSize", $size5)])"#,
                "the room's size is no instrument's: it stays the canvas's")
    }

    @Test func andBackToEveryone_theCopiesFoldIntoOne_andTheProgramIsAsItWas() {
        let statements = ProgramText.statements(in: program)
        let narrow = apply(SummonLanes.rescoped(panel: "p5", in: statements, to: ["bass", "lead"], own: own, wide: wide), to: program)
        let back = SummonLanes.rescoped(panel: "p5", in: ProgramText.statements(in: narrow), to: [], own: own, wide: wide)
        #expect(apply(back, to: narrow) == ProgramText.join(statements))
        // To one of the two: one fader each.
        let one = apply(SummonLanes.rescoped(panel: "p5", in: ProgramText.statements(in: narrow), to: ["lead"], own: own, wide: wide), to: narrow)
        #expect(one.contains(#"wash5 = Fader("Room", "room", $room5, lead)"#))
        #expect(one.contains(#"p5 = Panel(["m5"], "reverb", [wash5, Fader("Echo", "delay", 0.1 + 0.4 * $room5, lead), Fader("Size ◇", "roomSize", $size5)])"#))
    }

    @Test func nothingChanges_whereItAlreadyIs_orWhereNoInstrumentHasIt() {
        let statements = ProgramText.statements(in: program)
        #expect(SummonLanes.rescoped(panel: "p5", in: statements, to: [], own: own, wide: wide).isEmpty, "it is everyone's already")
        #expect(SummonLanes.rescoped(panel: "p5", in: statements, to: ["bass"], own: { _, _ in false }, wide: wide).isEmpty, "the bass has none of these")
        #expect(SummonLanes.rescoped(panel: "nope", in: statements, to: ["bass"], own: own, wide: wide).isEmpty)
    }

    @Test func aFaderOnlyAnInstrumentHas_staysOnItsInstrument_whenThePanelGoesToEveryone() {
        let text = """
        kick = Lane("kick")
        $gain2 = 1.2
        $level2 = 1
        p2 = Panel(["m2"], "louder", [Fader("Gain", "gain", $gain2, kick), Fader("Level", "level", $level2)])
        root = Patch([], [], [], [], [p2])
        """
        let statements = ProgramText.statements(in: text)
        #expect(SummonLanes.rescoped(panel: "p2", in: statements, to: [], own: own, wide: { $0 == .level }).isEmpty)
        // A switch, and a fader whose target is worked out, are left as they are.
        let odd = text.replacingOccurrences(of: #"Fader("Level", "level", $level2)"#, with: #"Toggle("Mute", "mute", $level2), Fader("X", $level2 > 0 ? "room" : "delay", $level2)"#)
        let changes = SummonLanes.rescoped(panel: "p2", in: ProgramText.statements(in: odd), to: ["hat"], own: own, wide: wide)
        #expect(changes.map(\.expression) == [#"Panel(["m2"], "louder", [Fader("Gain", "gain", $gain2, hat), Toggle("Mute", "mute", $level2), Fader("X", $level2 > 0 ? "room" : "delay", $level2)])"#])
    }
}
