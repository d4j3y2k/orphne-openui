import Foundation
import Testing
@testable import OrphneOpenUI

// The toy instrument: what the compiled config does to the drawn strokes. These are the checks that a program
// is the engine and not a caption: change a statement, and the hits change.

@MainActor @Suite struct ToyTests {
    let gate = Gate()
    let section = UUID()

    func hits(_ program: String, state: ProgramState = [:]) throws -> [HitSummary] {
        let toy = ToyInstrument.demo()
        let result = gate.check(program, base: nil, state: state, api: toy, section: section)
        let config = try #require(result.config, "\(result.messages)")
        return toy.preview(config, section: section)
    }

    func close(_ a: Double?, _ b: Double) -> Bool { a.map { abs($0 - b) < 1e-9 } ?? false }

    @Test func programAPlaysEveryDrawnHitWhereItWasDrawn() throws {
        let hits = try hits(Programs.a)
        // Twenty hits were drawn in the hat lane and six in the kick lane. Indigo and cyan marks are effect inks, not hits.
        #expect(hits.filter { $0.lane == "hat" }.count == 20)
        #expect(hits.filter { $0.lane == "kick" }.count == 6)
        #expect(hits.allSatisfy { $0.beat == $0.drawnBeat && $0.sub == 0 && $0.gain == 1 })
        #expect(hits.map(\.beat) == hits.map(\.beat).sorted())
        // A hit's height in its lane is how hard it plays: the first kick was drawn at 0.9.
        let kick = try #require(hits.first { $0.lane == "kick" })
        #expect(close(kick.velocity, 0.9))
        // Indigo opens the hat, and only the hat: a kick has no `open`.
        let hat = try #require(hits.first { $0.lane == "hat" })
        #expect(close(hat.values["open"], 0.12))
        #expect(kick.values["open"] == nil)
        // The value holds until the next indigo mark (3.45, at 0.85).
        #expect(close(hits.last { $0.lane == "hat" && $0.drawnBeat < 3.3 }?.values["open"], 0.12))
        #expect(close(hits.first { $0.lane == "hat" && $0.drawnBeat >= 3.5 }?.values["open"], 0.85))
    }

    /// The same ink, re-read: nothing was redrawn.
    @Test func programBMovesTheKicksToTheGridAndGivesAmberAndRedNewMeanings() throws {
        let a = try hits(Programs.a).filter { $0.lane == "kick" }
        let b = try hits(Programs.b).filter { $0.lane == "kick" }
        #expect(a.map(\.drawnBeat) == [0, 1.78, 2.5, 4, 5.62, 6.5])
        #expect(b.map(\.drawnBeat).sorted() == a.map(\.drawnBeat))
        #expect(b.map(\.beat) == [0, 2, 2.5, 4, 5.5, 6.5])
        // Indigo is now a filter on every lane (0.15-1), cyan a delay send (0-0.7).
        let four = try #require(b.first { $0.drawnBeat == 4 })
        #expect(close(four.values["lpf"], 0.15 + 0.3 * 0.85))
        #expect(close(four.values["delay"], 0.04 * 0.7))
        #expect(a.allSatisfy { $0.values["lpf"] == nil && $0.values["delay"] == nil })
        #expect(try hits(Programs.b).filter { $0.lane == "hat" }.allSatisfy { $0.values["open"] == nil })
    }

    @Test func aStutterRepeatsTheHitsUnderItsMark() throws {
        let plain = try hits(Programs.a).filter { $0.lane == "hat" }
        let rolled = try hits(Programs.roll).filter { $0.lane == "hat" }
        // Two hat marks start in beats 7-8 (7.54 and 7.76); at rate 3 each plays three times.
        #expect(plain.filter { $0.drawnBeat >= 7 }.count == 2)
        #expect(rolled.count == plain.count + 4)
        let roll = rolled.filter { $0.drawnBeat == 7.54 }
        #expect(roll.map(\.sub) == [0, 1, 2])
        #expect(close(roll[1].beat, 7.54 + 0.125))
        #expect(roll[1].velocity < roll[0].velocity)
        // Hits outside the mark are as they were.
        #expect(rolled.filter { $0.drawnBeat < 7 } == plain.filter { $0.drawnBeat < 7 })
        // The performer drags the roll up: no new program, more hits.
        let more = try hits(Programs.roll, state: ["$roll": .number(5)]).filter { $0.lane == "hat" }
        #expect(more.count == plain.count + 8)
    }

    /// Program A with one reading added.
    func withReading(_ statement: String) throws -> [HitSummary] {
        let program = Programs.a.replacingOccurrences(of: "[], [], [])", with: "[], [r], [])") + "\nr = " + statement
        return try hits(program)
    }

    @Test func aMuteSilencesOnlyItsSpanAndLane() throws {
        let hits = try withReading(#"Mute(["m6"], "drop the kicks", kick, 2, 3)"#)
        let silent = hits.filter { $0.gain == 0 }
        #expect(silent.map(\.lane) == ["kick"])
        #expect(silent.map(\.drawnBeat) == [2.5])
    }

    @Test func anAccentLiftsTheHitTowardsFull() throws {
        let plain = try hits(Programs.a).first { $0.lane == "kick" }?.velocity ?? 0
        let accented = try withReading(#"Accent(["m5"], "hit harder", kick, 0, 0.5, 0.5)"#).first { $0.lane == "kick" }?.velocity
        #expect(close(accented, plain + 0.5 * (1 - plain)))
    }

    @Test func aRepeatFillsTheLaneWithItsCell() throws {
        let stepped = try withReading(#"Repeat(["m1"], "four to the bar", hats, 0, 1, [0, 0.5], 4)"#).filter { $0.lane == "hat" }
        // The cell replaces what was drawn in beats 0-4: two steps, four times.
        #expect(stepped.filter { $0.drawnBeat < 4 }.map(\.drawnBeat) == [0, 0.5, 1, 1.5, 2, 2.5, 3, 3.5])
        // Only the first pass can belong to a drawn stroke, and made-up steps belong to none.
        #expect(stepped.filter { $0.drawnBeat < 4 }.allSatisfy { $0.stroke == nil })
        // Beats 4-8 are untouched.
        #expect(stepped.filter { $0.drawnBeat >= 4 } == (try self.hits(Programs.a)).filter { $0.lane == "hat" && $0.drawnBeat >= 4 })
    }

    @Test func aRepeatWithoutStepsRepeatsTheDrawnHits() throws {
        let plain = try hits(Programs.a).filter { $0.lane == "hat" }
        let cell = plain.filter { $0.drawnBeat < 1 }
        // Three marks start in the first beat. The third was drawn a hair early, at 0.99: the toy goes by where
        // the pen landed, so it belongs to this cell.
        #expect(cell.map(\.drawnBeat) == [0, 0.52, 0.99])
        let hits = try withReading(#"Repeat(["m1"], "loop beat 1", hats, 0, 1, null, 4)"#).filter { $0.lane == "hat" }
        let looped = hits.filter { $0.drawnBeat < 4 }
        #expect(looped.count == 12)
        #expect(close(looped[3].drawnBeat, 1) && close(looped[4].drawnBeat, 1.52) && close(looped[11].drawnBeat, 3.99))
        // The first pass is still the drawn strokes; the copies are not.
        #expect(looped.prefix(3).map(\.stroke) == cell.map(\.stroke))
        #expect(looped.dropFirst(3).allSatisfy { $0.stroke == nil })
        // A copy hits as hard as the hit it copies.
        #expect(looped[3].velocity == looped[0].velocity)
    }

    @Test func aCopyPlaysTheSourceAgainAndAMoveSilencesIt() throws {
        let plain = try hits(Programs.a).filter { $0.lane == "kick" }
        // m2 runs 2-6 over both lanes: the kicks in 2-4 (one, at 2.5) also play from beat 4.
        let copied = try withReading(#"Copy(["m2"], "again in bar 2", kick, 2, 4, 4)"#).filter { $0.lane == "kick" }
        #expect(copied.count == plain.count + 1)
        #expect(copied.contains { $0.drawnBeat == 4.5 && $0.stroke == nil })
        let moved = try withReading(#"Copy(["m2"], "push to bar 2", kick, 2, 4, 4, "move")"#).filter { $0.lane == "kick" }
        #expect(moved.count == plain.count)
        #expect(!moved.contains { $0.drawnBeat == 2.5 })
        // Onto the other lane.
        let across = try withReading(#"Copy(["m2"], "kick on the hats", kick, 2, 4, 4, "copy", hats)"#)
        #expect(across.filter { $0.lane == "kick" }.count == plain.count)
        #expect(across.filter { $0.lane == "hat" }.count == 21)
    }

    @Test func aRampMovesItsTargetAcrossTheSpan() throws {
        let hits = try withReading(#"Ramp(["m4"], "build", hats, 6, 8, "lpf", 0, 1)"#).filter { $0.lane == "hat" }
        let inside = hits.filter { $0.drawnBeat >= 6 }.compactMap { $0.values["lpf"] }
        #expect(inside.count == hits.filter { $0.drawnBeat >= 6 }.count)
        #expect(inside == inside.sorted() && Set(inside).count > 1)
        #expect(hits.filter { $0.drawnBeat < 6 }.allSatisfy { $0.values["lpf"] == nil })
        let fade = try withReading(#"Ramp(["m4"], "fade", hats, 6, 8, "level", 1, 0)"#).filter { $0.lane == "hat" && $0.drawnBeat >= 6 }
        #expect(fade.map(\.gain) == fade.map(\.gain).sorted(by: >))
        // A hit on the first beat of the fade is still at full level; the last one is nearly gone.
        #expect(fade.first?.gain == 1)
        #expect((fade.last?.gain ?? 1) < 0.15)
    }

    @Test func aPinnedFaderOnlyAffectsItsSpan() throws {
        // Program C: swing pinned over bar 2 of the hats, and `late` on everything.
        let straight = try hits(Programs.c, state: ["$swing": .number(0), "$late": .number(0)])
        let swung = try hits(Programs.c, state: ["$swing": .number(60), "$late": .number(0)])
        func beats(_ hits: [HitSummary], _ lane: String, _ bar: Range<Double>) -> [Double] {
            hits.filter { $0.lane == lane && bar.contains($0.drawnBeat) }.sorted { $0.drawnBeat < $1.drawnBeat }.map(\.beat)
        }
        #expect(beats(swung, "hat", 0..<4) == beats(straight, "hat", 0..<4))
        #expect(beats(swung, "hat", 4..<8) != beats(straight, "hat", 4..<8))
        #expect(beats(swung, "kick", 0..<8) == beats(straight, "kick", 0..<8))
        // Swing only ever moves a hit later.
        #expect(zip(beats(swung, "hat", 4..<8), beats(straight, "hat", 4..<8)).allSatisfy { $0 >= $1 })
        // `late` at 1 pushes every hit 60 ms behind: 0.09 beat at 90 BPM.
        let late = try hits(Programs.c, state: ["$swing": .number(0), "$late": .number(1)])
        #expect(zip(beats(late, "kick", 0..<8), beats(straight, "kick", 0..<8)).allSatisfy { abs($0 - $1 - 0.09) < 1e-9 })
    }

    @Test func drunkTimingIsTheSameEveryLoop() throws {
        let once = try withReading(#"Feel(["m3"], "drunk bar 2", hats, 4, 8, "drunk", 0.8)"#)
        let again = try withReading(#"Feel(["m3"], "drunk bar 2", hats, 4, 8, "drunk", 0.8)"#)
        #expect(once == again)
        let hats = once.filter { $0.lane == "hat" }
        #expect(hats.filter { $0.drawnBeat < 4 }.allSatisfy { $0.beat == $0.drawnBeat })
        #expect(hats.filter { $0.drawnBeat >= 4 }.contains { $0.beat != $0.drawnBeat })
        #expect(hats.allSatisfy { abs($0.beat - $0.drawnBeat) <= 0.8 * 0.09 / (60.0 / 90) + 1e-9 })
    }

    /// The Build patch, heard: one fader, three changes, two lanes, and no new program between its positions.
    @Test func theBuildFaderChangesTheHatsAndTheKickTogether() throws {
        let rest = try hits(Programs.build)
        let full = try hits(Programs.build, state: ["$build": .number(1)])
        func lane(_ hits: [HitSummary], _ name: String) -> [HitSummary] { hits.filter { $0.lane == name } }

        // At rest the drawing plays as drawn: every hit once, the kick at full level.
        #expect(lane(rest, "hat").count == 20 && lane(rest, "kick").count == 6)
        #expect(rest.allSatisfy { $0.gain == 1 && $0.sub == 0 })

        // Fully up, the two hat hits in the last beat play four times each...
        #expect(lane(full, "hat").count == 26)
        // ...the hats under the line get the high-pass filter, and only those...
        #expect(lane(full, "hat").filter { $0.drawnBeat >= 6 }.allSatisfy { $0.values["hpf"] == 1 })
        #expect(lane(full, "hat").filter { $0.drawnBeat < 6 }.allSatisfy { $0.values["hpf"] == nil })
        #expect(lane(rest, "hat").filter { $0.drawnBeat >= 6 }.allSatisfy { $0.values["hpf"] == 0 })
        // ...and the kick under the line is ducked, on its way from 1 down to 0.2 (it sits a quarter of the way in).
        let kicks = lane(full, "kick")
        #expect(kicks.filter { $0.drawnBeat < 6 }.allSatisfy { $0.gain == 1 })
        #expect(close(kicks.first { $0.drawnBeat == 6.5 }?.gain, 0.8))
        #expect(lane(full, "kick").allSatisfy { $0.values["hpf"] == nil })
        // Past halfway indigo means drive, not how open the hat is.
        #expect(lane(rest, "hat").allSatisfy { $0.values["open"] != nil && $0.values["drive"] == nil })
        #expect(lane(full, "hat").allSatisfy { $0.values["drive"] != nil && $0.values["open"] == nil })
    }

    // MARK: The instrument

    @Test func applyTakesAGatedConfigAndRecordsOneStepPerPatch() throws {
        let toy = ToyInstrument.demo()
        let first = gate.check(Programs.a, base: nil, api: toy, section: section)
        try toy.apply(try #require(first.config), section: section, at: .nextBar)
        #expect(toy.liveHits().count == 26)

        let second = gate.check("""
            root = Patch([hats, kick], [indigo], [], [r7], [])
            $roll = 3
            r7 = Stutter(["m7"], "roll the last beat", hats, 7, 8, $roll)
            """, base: first.program, api: toy, section: section)
        try toy.apply(try #require(second.config, "\(second.messages)"), section: section, at: .nextBar)
        #expect(toy.liveHits().count == 30)
        #expect(toy.history.count == 2)
        #expect(toy.history.map(\.moment) == [.nextBar, .nextBar])
        #expect(toy.history.first?.config == first.config)
    }

    @Test func setControlMovesALiveControlWithoutANewProgram() throws {
        let toy = ToyInstrument.demo()
        let result = gate.check(Programs.c, base: nil, api: toy, section: section)
        try toy.apply(try #require(result.config), section: section, at: .nextLoopTop)
        let before = toy.liveHits()
        toy.setControl("lazy", value: 1)
        #expect(toy.live?.controls.last?.value == 1)
        #expect(toy.liveHits() != before)
        #expect(toy.history.count == 1)
        toy.setControl("nothing", value: 1)
        #expect(toy.controlMoves.map(\.id) == ["lazy", "nothing"])
    }

    @Test func applyRefusesWhatValidateRejects() throws {
        let toy = ToyInstrument.demo()
        var config = try #require(gate.check(Programs.a, base: nil, api: toy, section: section).config)
        config.lanes.removeFirst()  // only the kick is left, and no kick has `open`: indigo means nothing here
        #expect(!toy.validate(config, section: section).isEmpty)
        #expect(throws: ToyInstrumentError.self) { try toy.apply(config, section: section, at: .nextBar) }
        #expect(toy.live == nil && toy.history.isEmpty)
    }

    @Test func onlyAHatOpens() {
        let toy = ToyInstrument.demo()
        #expect(toy.availableTargets(lane: "hat").contains(.open))
        #expect(!toy.availableTargets(lane: "kick").contains(.open))
        #expect(!toy.availableTargets(lane: "kick").contains(.metal))
        #expect(toy.availableTargets(lane: "kick").contains(.lpf))
    }
}
