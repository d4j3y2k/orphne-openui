import Foundation
import Testing
@testable import OrphneOpenUI

@Suite struct WrittenSettingsTests {
    @Test func freeNamesTimingUnlessQualifiedByScale() {
        for text in ["free", "F r e e.", "grid free", "snap off", "grid off"] {
            for roll in [false, true] {
                #expect(WrittenSettings.read(text, overRoll: roll) == .init(.grid, .grid(.free, snap: 0)))
            }
        }
        for text in ["free scale", "FreeScale", "scale free"] {
            #expect(WrittenSettings.read(text) == .init(.scale, .tone(nil, .free)))
        }
        for text in ["chrom", "chromatic"] {
            #expect(WrittenSettings.read(text) == .init(.scale, .tone(nil, .chromatic)))
        }
        #expect(WrittenSettings.read("D free") == .init(.scale, .tone(.d, .free)))
        #expect(WrittenSettings.read("snap on") == .init(.grid, .grid(.sixteenth, snap: 1)))
        #expect(WrittenSettings.read("grid 1/16") == WrittenSettings.read("snap on"))
        #expect(WrittenSettings.read("freeze") == nil)
        #expect(WrittenSettings.read("free 1/8") == nil)
    }

    @Test func gridDivisionsAreSeparateFromStrengthAndTapLength() {
        #expect(WrittenSettings.read("grid") == .init(.grid))
        #expect(WrittenSettings.read("grid free")?.value == .grid(.free, snap: 0))
        #expect(WrittenSettings.read("grid 8")?.value == .grid(.eighth, snap: 1))
        #expect(WrittenSettings.read("grid triplet")?.value == .grid(.triplet, snap: 1))
        #expect(WrittenSettings.read("snap 50")?.value == .grid(nil, snap: 0.5))
        #expect(WrittenSettings.read("quantize 1/10")?.value == .division(10))
        #expect(WrittenSettings.read("quantise 1/8") == WrittenSettings.read("grid 8"))
        #expect(WrittenSettings.read("grid 1/16T")?.value == .division(24))
        for n in [1, 5, 7, 10, 12, 32, 63, 64] {
            #expect(WrittenSettings.read("Grid 1 / \(n)")?.value == .division(n))
            #expect(WrittenSettings.read("1⁄\(n)", overRoll: true) == .init(.grid, .division(n)))
        }
        #expect(WrittenSettings.read("1/8", overRoll: true)?.target == .grid)
        #expect(WrittenSettings.read("1/8")?.target == .length)
        #expect(WrittenSettings.read("length 1/8", overRoll: true)?.target == .length)
        #expect(WrittenSettings.read("grid 1/0") == nil)
        #expect(WrittenSettings.read("grid 1/65") == nil)
        #expect(WrittenSettings.read("grid 127") == nil)
        #expect(WrittenSettings.read("1/\(Int.max)", overRoll: true) == nil)
        #expect(WrittenSettings.read("grid 1/-3") == nil)
        #expect(WrittenSettings.read("grid 1/3.2") == nil)
    }

    @Test func aliasesDoNotShadowSoundOrGeneralControlWords() {
        let sound = Set(WrittenSettings.entries.filter { $0.target == .sound }.flatMap(\.words))
        let general = Set(SummonLexicon.ideas.flatMap(\.words))
        for entry in WrittenSettings.entries where entry.target != .sound {
            for word in entry.words {
                #expect(!sound.contains(word), "\(word)")
                #expect(WrittenSettings.read(word)?.target == entry.target, "\(word)")
                // Plain snap goes to Grid. Glide, octave and swing already
                // use the same faders through the general control words.
                if word == "snap" || entry.control == .faders { continue }
                #expect(!general.contains(word), "\(word)")
                #expect(SummonLexicon.readExactly(phrase: word) == nil, "\(word)")
            }
        }
    }

    @Test func nativeControlsHaveDistinctNamesAndKeepTheirPanel() {
        for field in WrittenSettings.Field.allCases {
            #expect(WrittenSettings.read(field.rawValue) == .init(field.target, .field(field)))
        }
        #expect(WrittenSettings.read("res") == .init(.fx, .field(.res)))
        #expect(WrittenSettings.read("synth res") == .init(.synth, .field(.resonance)))
        #expect(WrittenSettings.read("B i t  Crusher") == .init(.fx, .field(.crush)))
        #expect(WrittenSettings.read("filter resonance") == .init(.fx, .field(.res)))
        // The host resolves these words against the selected instrument.
        for word in ["resonance", "amp attack", "amp release"] {
            #expect(WrittenSettings.read(word) == nil)
        }
        #expect(WrittenSettings.read("patches") == .init(.synth))
        #expect(WrittenSettings.read("isolate") == .init(.solo))
        #expect(WrittenSettings.read("silence") == .init(.mute))
        for text in ["isolated", "silencer", "resend", "pancake", "synth release 20", "fx volume 30"] {
            #expect(WrittenSettings.read(text) == nil, "\(text)")
        }
    }

    @Test func parsesFullWordsAndMusicalNotation() {
        #expect(Set(WrittenSettings.entries.map(\.target)) == Set(WrittenSettings.Target.allCases))
        #expect(WrittenSettings.read("D minor")?.value == .tone(.d, .minor))
        #expect(WrittenSettings.read("pentatonic")?.value == .tone(nil, .pentMaj))
        #expect(WrittenSettings.read("D pentatonic") == WrittenSettings.read("D major pentatonic"))
        #expect(WrittenSettings.read("D minor pentatonic")?.value == .tone(.d, .pentMin))
        #expect(WrittenSettings.read("Eb")?.value == .tone(.eFlat, nil))
        #expect(WrittenSettings.read("Key: E♭")?.value == .tone(.eFlat, nil))
        #expect(WrittenSettings.read("dorian")?.value == .tone(nil, .dorian))
        #expect(WrittenSettings.read("Chromatic.")?.value == .tone(nil, .chromatic))
        #expect(WrittenSettings.read("BPM: 12O")?.value == .number(120))
        #expect(WrittenSettings.read("90") == nil)
        #expect(WrittenSettings.read("90", overTempo: true)?.value == .number(90))
        #expect(WrittenSettings.read("loop8") == .init(.loop, .number(8)))
        #expect(WrittenSettings.read("1 / 8") == .init(.length, .number(0.5)))
        #expect(WrittenSettings.read("grid 1/8")?.value == .grid(.eighth, snap: 1))
        #expect(WrittenSettings.read("snap 40")?.value == .grid(nil, snap: 0.4))
        #expect(WrittenSettings.read("GLIDE")?.control == .faders)
        #expect(WrittenSettings.read("octave -1")?.target == .octave)
        #expect(WrittenSettings.read("swing 55")?.target == .swing)
        #expect(WrittenSettings.read("F X")?.control == .effects)
        #expect(WrittenSettings.read("M u t e.") == .init(.mute))
        #expect(WrittenSettings.read("SOLO") == .init(.solo))
        #expect(WrittenSettings.read("solo")?.control == .action)
        #expect(WrittenSettings.read("mute 25") == nil)
        #expect(WrittenSettings.read("soloist") == nil)
        for text in ["", "expression", "D drum", "fix", "bpm 123abc", "swinging", "1/0", "reverb 55"] {
            #expect(WrittenSettings.read(text) == nil)
        }
    }

    /// EVERY CURVE: `draw` and a curve's name picks that curve's ink; `draw` alone shows every curve. No spelling of
    /// a curve takes a word another reading owns: each is read only after `draw`, and `draw` starts no other word.
    @Test func drawNamesACurveWithoutTakingAnotherWord() {
        #expect(WrittenSettings.read("draw") == .init(.draw, .curve(nil)))
        #expect(WrittenSettings.read("Draw res") == .init(.draw, .curve("res")))
        #expect(WrittenSettings.read("draw  Pan.") == .init(.draw, .curve("place")))
        #expect(WrittenSettings.read("draw space") == .init(.draw, .curve("dub")))
        #expect(WrittenSettings.read("draw air") == .init(.draw, .curve("air")))
        #expect(WrittenSettings.read("draw airy") == nil)
        #expect(WrittenSettings.read("draw delay time") == .init(.draw, .curve("time")))
        #expect(WrittenSettings.read("draw high pass") == .init(.draw, .curve("high-pass")))
        #expect(WrittenSettings.read("draw crush")?.control == .monitor)
        for text in ["drawing", "drawn", "draw 50", "drawer", "draw xyz"] {
            #expect(WrittenSettings.read(text) == nil, "\(text)")
        }
        // The other readings keep their words: "res", "pan", "crush", "time" alone are not `draw`.
        for text in ["res", "reso", "crush", "pitch", "pan", "time", "space", "air", "airy"] {
            #expect(WrittenSettings.read(text)?.target != .draw)
        }
        // `draw` is no lexicon word, starts none, and no other setting's word starts it.
        let lexicon = SummonLexicon.ideas.flatMap(\.words)
        let others = WrittenSettings.entries.filter { $0.target != .draw }.flatMap(\.words)
        for word in lexicon + others {
            #expect(word.hasPrefix("draw") == false && "draw".hasPrefix(word) == false, "\(word)")
        }
        #expect(SummonLexicon.match("draw") == nil)
        // Every curve name is reachable, by the name the chip shows.
        #expect(Set(WrittenSettings.curveWords.values) == ["filter", "high-pass", "res", "delay", "time", "dub", "room", "air",
                                                          "drive", "crush", "level", "place", "pitch"])
        for (word, name) in WrittenSettings.curveWords {
            #expect(WrittenSettings.read("draw " + word) == .init(.draw, .curve(name)))
        }
    }

    @Test func aHostOwnsItsSoundWordsAndThePackageOnlyReadsTheirValues() {
        #expect(WrittenSettings.read("sound") == .init(.sound))
        #expect(WrittenSettings.read("snap 41")?.target == .grid)
        #expect(WrittenSettings.read("glide 75")?.target == .glide)
        #expect(WrittenSettings.read("closed") == nil)
        for field in WrittenSettings.SoundParameter.allCases {
            #expect(WrittenSettings.read(field.rawValue)?.target != .sound)
            #expect(WrittenSettings.soundValue(field, suffix: "") == .sound(field, nil))
            if [.voicing, .inversion, .reverse, .choke].contains(field) { continue }
            if [.frequency, .cutoff, .filter].contains(field) {
                #expect(WrittenSettings.soundValue(field, suffix: "75 Hz") == .sound(field, 75))
                #expect(WrittenSettings.soundValue(field, suffix: "75") == .sound(field, 20 * pow(field == .filter ? 1000.0 : 900.0, 0.75)))
                continue
            }
            #expect(WrittenSettings.soundValue(field, suffix: "75") == .sound(field, 75))
        }
        #expect(WrittenSettings.soundValue(.open, suffix: ".75") == .sound(.open, 75))
        #expect(WrittenSettings.soundValue(.metal, suffix: "120%") == .sound(.metal, 100))
        #expect(WrittenSettings.soundValue(.pitch, suffix: "−3") == .sound(.pitch, -3))
        #expect(WrittenSettings.soundValue(.pitch, suffix: "+0.5") == .sound(.pitch, 0.5))
        #expect(WrittenSettings.soundValue(.pitch, suffix: "30%") == nil)
        #expect(WrittenSettings.soundValue(.pitch, suffix: "2oops") == nil)
        #expect(WrittenSettings.soundValue(.decay, suffix: "30bad") == nil)
    }

    @Test func soundAmountsCorrectDigitLookalikesOnlyInsideAWholeNumber() {
        #expect(WrittenSettings.soundValue(.decay, suffix: "4O") == .sound(.decay, 40))
        #expect(WrittenSettings.soundValue(.open, suffix: "7o%") == .sound(.open, 70))
        #expect(WrittenSettings.soundValue(.tone, suffix: "l 0") == .sound(.tone, 10))
        #expect(WrittenSettings.soundValue(.pitch, suffix: "−I0") == .sound(.pitch, -10))
        #expect(WrittenSettings.soundValue(.fine, suffix: "+2.O5") == .sound(.fine, 2.05))
        #expect(WrittenSettings.soundValue(.voicing, suffix: "HIGH") == .sound(.voicing, 2))
        #expect(WrittenSettings.generalReading(of: .pitch, in: "pitch −I0") == SummonLexicon.read(phrase: "pitch -10"))
        #expect(WrittenSettings.generalReading(of: .decay, in: "decayO5") == SummonLexicon.read(phrase: "decay 05"))
        #expect(WrittenSettings.generalReading(of: .soundSnap, in: "sound snap 4O") == nil)
        for invalid in ["O", "IO", "l", "i0", "2O%", "4Oops", "4O.5.2"] {
            #expect(WrittenSettings.soundValue(.pitch, suffix: invalid) == nil)
        }
    }

    @Test func sampleSoundUsesSignedTuningAndExplicitSwitches() {
        #expect(WrittenSettings.soundValue(.start, suffix: "25%") == .sound(.start, 25))
        #expect(WrittenSettings.soundValue(.end, suffix: ".85") == .sound(.end, 85))
        #expect(WrittenSettings.soundValue(.tune, suffix: "−12") == .sound(.tune, -12))
        #expect(WrittenSettings.soundValue(.fine, suffix: "+12.5") == .sound(.fine, 12.5))
        #expect(WrittenSettings.soundValue(.reverse, suffix: "on") == .sound(.reverse, 1))
        #expect(WrittenSettings.soundValue(.reverse, suffix: "off") == .sound(.reverse, 0))
        #expect(WrittenSettings.soundValue(.choke, suffix: "self") == .sound(.choke, -1))
        #expect(WrittenSettings.soundValue(.choke, suffix: "off") == .sound(.choke, 0))
        #expect(WrittenSettings.soundValue(.choke, suffix: "3") == .sound(.choke, 3))
        #expect(WrittenSettings.soundValue(.choke, suffix: "group 16") == .sound(.choke, 16))
        #expect(WrittenSettings.soundValue(.reverse, suffix: "2") == nil)
        for invalid in ["17", "-1", "3.5"] {
            #expect(WrittenSettings.soundValue(.choke, suffix: invalid) == nil)
        }
        #expect(WrittenSettings.soundValue(.fine, suffix: "50%") == nil)
        #expect(WrittenSettings.soundValue(.tune, suffix: "7%") == nil)
    }

    @Test func melodicWordsUsePhysicalUnits() {
        #expect(WrittenSettings.soundValue(.frequency, suffix: "1600") == .sound(.frequency, 1600))
        #expect(WrittenSettings.soundValue(.env, suffix: "−0.5") == .sound(.env, -0.5))
        #expect(WrittenSettings.soundValue(.filterDecay, suffix: "425") == .sound(.filterDecay, 425))
        #expect(WrittenSettings.soundValue(.ampAttack, suffix: "0.5") == .sound(.ampAttack, 0.5))
        #expect(WrittenSettings.soundValue(.ampRelease, suffix: "250%") == nil)
        #expect(WrittenSettings.soundValue(.subLevel, suffix: "45%") == .sound(.subLevel, 45))
        #expect(WrittenSettings.soundValue(.voicing, suffix: "spread") == .sound(.voicing, 3))
        #expect(WrittenSettings.soundValue(.inversion, suffix: "2") == .sound(.inversion, 2))
        #expect(WrittenSettings.soundValue(.inversion, suffix: "1.5") == nil)
        #expect(WrittenSettings.soundValue(.inversion, suffix: "5") == nil)
    }

    @Test @MainActor func localPanelGoesThroughGateAndUndo() async throws {
        var canvas = ToyInstrument.demoCanvas
        var request = SummonRequest(id: "m91", word: "fx", span: BeatSpan(from: 1, to: 2), lane: nil)
        request.setting = WrittenSettings.read(request.word)
        canvas.marks.append(request.mark)
        let toy = ToyInstrument(canvas: canvas, strokes: ToyInstrument.demoStrokes)
        let store = try ProgramStore(program: Programs.a, api: toy, section: UUID())
        let pipeline = MarkPipeline(store: store, api: toy, emit: { _ in })
        let initial = store.program
        let result = await pipeline.summon(request)
        #expect(result == .onDevice(reason: nil))
        let panel = try #require(store.config.panels.last)
        #expect(panel.title == "fx")
        #expect(pipeline.dismiss(panel: panel.id))
        #expect(store.config.panels.isEmpty)
        #expect(pipeline.undo())
        #expect(store.config.panels.last == panel)
        #expect(pipeline.undo())
        #expect(store.program == initial)
    }

    @Test func laneEditsKeepUnrelatedBindingsAndLeaveOtherLanesAlone() throws {
        let canvas = CanvasDescription(loopBeats: 8, tempo: 120, lanes: [
            .init(name: "bass", family: "bass", tonal: .init(key: "F", scale: "major", lowOctave: 2, octaves: 2))
        ])
        let program = #"bass = Lane("bass", "eighth", $pull, 4, "F", "major")"#
        var setting = try #require(WrittenSettings.read("Eb"))
        setting.lanes = ["bass"]
        #expect(W0Templates.laneSettings(setting, program: program, canvas: canvas) ==
            #"bass = Lane("bass", "eighth", $pull, 4, "Eb", "major")"#)
        setting.value = .grid(.triplet, snap: 0.75)
        #expect(W0Templates.laneSettings(setting, program: program, canvas: canvas) ==
            #"bass = Lane("bass", "triplet", 0.75, 4, "F", "major")"#)
    }

    @Test func twoChipsShareOneSettingWithoutWideningToOtherLanes() throws {
        let canvas = CanvasDescription(loopBeats: 8, tempo: 120, lanes: [
            .init(name: "bass", family: "bass", tonal: .init(key: "F", scale: "major", lowOctave: 2, octaves: 2)),
            .init(name: "bass 2", family: "bass", tonal: .init(key: "C", scale: "minor", lowOctave: 1, octaves: 2)),
            .init(name: "hat", family: "hat")
        ])
        let program = """
        bass = Lane("bass", "free", 0)
        second = Lane("bass 2", "eighth", 1)
        hat = Lane("hat", "free", 0)
        """
        var request = SummonRequest(id: "m31", word: "chromatic", span: .init(from: 1, to: 2), lane: "bass")
        request.mark.lanes = ["bass", "bass 2"]
        var setting = try #require(WrittenSettings.read(request.word))
        setting.lanes = request.mark.lanes
        let panel = try #require(W0Templates.settingsPanel(setting, for: request, program: program, canvas: canvas))
        #expect(panel.text.contains(#"bass = Lane("bass", "free", 0, 0, "F", "chromatic")"#))
        #expect(panel.text.contains(#"second = Lane("bass 2", "eighth", 1, 0, "C", "chromatic")"#))
        #expect(!panel.text.contains("hat = Lane"))
        #expect(panel.text.components(separatedBy: " = Panel(").count == 2)
        request.mark.lanes = ["bass", "hat"]
        #expect(W0Templates.settingsPanel(setting, for: request, program: program, canvas: canvas) == nil)
        setting.lanes = ["bass"]
        #expect(W0Templates.settingsPanel(setting, for: request, program: program, canvas: canvas) != nil)
    }

    @Test func twoGlideControlsStartAtTheirOwnValuesAndOneNumberSetsBoth() throws {
        let canvas = CanvasDescription(loopBeats: 8, tempo: 120, lanes: [])
        let controls: [CanvasControl] = [.init(.glide, lane: "bass", value: 0.1), .init(.glide, lane: "bass 2", value: 0.2)]
        let program = """
        bass = Lane("bass", "free", 0)
        second = Lane("bass 2", "free", 0)
        """
        var request = SummonRequest(id: "m53", word: "glide", span: .init(from: 1, to: 2), lane: "bass")
        request.mark.lanes = ["bass", "bass 2"]
        let setting = try #require(WrittenSettings.read("glide"))
        func patch() throws -> SummonPatch {
            try #require(W0Templates.settingsPanel(setting, for: request, program: program, canvas: canvas, controls: controls))
        }
        let before = try patch()
        #expect(before.targets == [.glide, .glide])
        #expect(Set(before.variables).count == 2)
        #expect(before.text.contains("\(before.variables[0]) = 0.1"))
        #expect(before.text.contains("\(before.variables[1]) = 0.2"))
        request.value = SummonValue("55")
        let after = try patch()
        #expect(after.variables.allSatisfy { after.text.contains("\($0) = 0.55") })
    }
}
