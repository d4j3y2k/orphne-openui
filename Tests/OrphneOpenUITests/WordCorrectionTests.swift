import Foundation
import Testing
@testable import OrphneOpenUI

// AUTOCORRECT: a reading the layer does not know is put right against the words it knows, at once and with no model,
// only when one word clearly wins. Every misreading here is invented.

@Suite struct WordCorrectionTests {
    /// The table's words and a few settings, as the app hands them over.
    static let words: [KnownWord] = {
        var out = WordCorrection.tableWords
        for (word, meaning) in [("bpm", "tempo"), ("tempo", "tempo"), ("loop", "loop"), ("grid", "grid"), ("fx", "fx"), ("crush", "fx"),
                                ("mute", "mute"), ("major", "scale:major")] {
            out.removeAll { $0.text == word }
            out.append(KnownWord(word, meaning: "setting:\(meaning)"))
        }
        return out
    }()

    func verdict(_ first: String, _ others: [String] = [], acts: (String) -> Bool = { _ in false }) -> WordCorrection.Verdict? {
        WordCorrection.verdict(first: first, others: others, words: Self.words, acts: acts)
    }

    func corrected(_ first: String, _ others: [String] = [], acts: (String) -> Bool = { _ in false }) -> String? {
        if case .corrected(let found)? = verdict(first, others, acts: acts) { return found.phrase }
        return nil
    }

    @Test func theTablesWordsMeanWhatTheySummon() {
        let words = WordCorrection.tableWords
        #expect(Set(words.map(\.text)) == Set(SummonLexicon.ideas.flatMap(\.words)))
        let meaning = { (word: String) in words.first { $0.text == word }?.meaning }
        // One filter is not both: a reading between "lpf" and "filter" is a choice. Two words for one thing never are.
        #expect(meaning("filter") != meaning("lpf"))
        #expect(meaning("lpf") == meaning("lowpass") && meaning("dark") == meaning("darker"))
        #expect(words.first { $0.text == "darker" }?.describes == true && words.first { $0.text == "filter" }?.describes == false)
    }

    @Test func aSloppyFilterIsFilter_atOnce() {
        for read in ["fitter", "falter", "filer", "filtr", "Fitler"] {
            #expect(corrected(read) == "filter", "\(read)")
        }
        guard case .corrected(let found)? = verdict("fitter") else { Issue.record("fitter"); return }
        #expect(found.from == "fitter" && found.word == "filter" && found.weak == 0)
    }

    @Test func lettersThatLookAlikeCostLittle_andAnyOtherChangeMakesTheReadingWeak() {
        #expect(WordCorrection.distance("fitter", "filter") == (0.4, 0))
        #expect(WordCorrection.distance("bprn", "bpm") == (0.3, 0))
        #expect(WordCorrection.distance("filtr", "filter") == (0.6, 0))
        #expect(WordCorrection.distance("filtter", "filter") == (0.3, 0))
        #expect(WordCorrection.distance("fliter", "filter") == (0.6, 0))
        #expect(WordCorrection.distance("dzlay", "delay") == (1, 1))
    }

    @Test func aChangeThatIsNoConfusion_isTakenOnlyWithOneCheapChangeBesideIt() {
        #expect(corrected("falter") == "filter", "one change that is no confusion, in six letters")
        #expect(corrected("fatter") == "filter", "and one cheap change beside it")
        // One that is no confusion and two that are: as near as three tenths a letter, but only offered.
        #expect(corrected("kitten") == nil)
        guard case .choices(let words)? = verdict("kitten") else { Issue.record("kitten"); return }
        #expect(words.first == "filter")
        #expect(corrected("garden") == nil)
    }

    @Test func theWordIsPutRight_andWhatWasWrittenAfterItStays() {
        #expect(corrected("dclay 100") == "delay 100")
        #expect(corrected("BPRN 120") == "bpm 120")
    }

    @Test func twoWordsEquallyNear_areAChoice_neverAGuess() {
        #expect(verdict("deay") == .choices(["decay", "delay"]))
    }

    @Test func aWordThatChangesTheSound_isTakenAtOnceOnlyWhenReadStrongly() {
        let acts: (String) -> Bool = { $0.contains(where: \.isNumber) || $0.hasPrefix("mute") || $0.hasPrefix("major") }
        #expect(corrected("mufe", acts: acts) == "mute")
        #expect(corrected("dclay 100", acts: acts) == "delay 100")
        #expect(verdict("dzlay 100", acts: acts) == .choices(["delay"]))
        #expect(verdict("mojer", acts: acts) == .choices(["major"]))
        // The same weak reading of a word that only opens its panel is taken.
        #expect(corrected("dzlay") == nil, "five letters with a change that is no confusion is never taken at once")
    }

    @Test func pencilKitsOtherReadingsCountALittleLessThanItsFirst() {
        #expect(corrected("filer", ["Wafter"]) == "filter")
        #expect(corrected("xqzv", ["fitter"]) == "filter")
    }

    @Test func aWordThatOnlyDescribesASound_isTakenOnlyWhenClearlyNearer() {
        #expect(SummonLexicon.describes("softer") && SummonLexicon.describes("darker"))
        #expect(!SummonLexicon.describes("filter") && !SummonLexicon.describes("decay") && !SummonLexicon.describes("reverb"))
        // "fatter" is about as near "softer" as "filter" by its letters; a control's name is written far more often.
        #expect(corrected("fatter") == "filter")
    }

    @Test func nothingNear_isUnknown_withTheNearestWords() {
        guard case .unknown(let nearest)? = verdict("banana") else { Issue.record("banana"); return }
        #expect(nearest.count <= 3)
        #expect(verdict("xq") == .unknown(nearest: []))
    }

    @Test func noWordToPutRight() {
        #expect(verdict("120") == nil, "digits are a number")
        #expect(verdict("a") == nil, "one letter is no word")
        #expect(verdict("grid fre") == nil, "its word is known: it is unknown for another reason")
    }

    @Test func offerACompetingGeneralWordBesideTheInstrumentsOwnWord() {
        let own = Self.words.map { word in
            var word = word
            word.own = word.text == "decay"
            return word
        }
        #expect(WordCorrection.verdict(first: "deay", words: own) == .choices(["decay", "delay"]))
        let hat = [KnownWord("pitch", meaning: "hatPitch", own: true), KnownWord("mute", meaning: "mute")]
        #expect(WordCorrection.verdict(first: "mite", words: hat) == .choices(["pitch", "mute"]))
        #expect(WordCorrection.verdict(first: "mute", words: hat) == nil)
        let lead = [KnownWord("release", meaning: "release", own: true), KnownWord("reverb", meaning: "room")]
        guard case .corrected(let room)? = WordCorrection.verdict(first: "revers", words: lead) else { Issue.record("revers"); return }
        #expect(room.word == "reverb")
        guard case .corrected(let found)? = WordCorrection.verdict(first: "decya", words: own) else { Issue.record("decya"); return }
        #expect(found.word == "decay")
    }

    @Test func aShortWordTakesOneCheapChangeAtMost() {
        #expect(corrected("tx") == "fx")
        #expect(corrected("gird") == "grid")
        #expect(corrected("coop") == nil, "\"loop\" from \"coop\" is a change that is no confusion")
    }
}
