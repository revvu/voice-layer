import Testing
@testable import VoiceCore

/// Feeds pieces as a model would stream them and collects sentences as they complete.
func split(_ pieces: [String]) -> (streamed: [[String]], all: [String]) {
    var s = SentenceSplitter()
    var streamed: [[String]] = []
    for p in pieces { streamed.append(s.append(p)) }
    let rest = s.finish()
    return (streamed, streamed.flatMap { $0 } + rest)
}

@Suite struct SentenceSplitterTests {
    @Test func completesASentenceWhenTheNextBegins() {
        let r = split(["Hello", " there", ".", " How", " are", " you", "?"])
        #expect(r.all == ["Hello there.", "How are you?"])
        // "Hello there." is released as soon as "How" arrives, before the stream ends.
        #expect(r.streamed[3] == ["Hello there."])
    }

    @Test func keepsTitlesInsideTheSentence() {
        let r = split(["I saw Dr", ". Smith", " today", ". He", " was", " kind", "."])
        #expect(r.all == ["I saw Dr. Smith today.", "He was kind."])
    }

    @Test func keepsDecimalsInsideTheSentence() {
        let r = split(["It costs 3", ".", "5 dollars", " now", ". That", " is", " cheap", "."])
        #expect(r.all == ["It costs 3.5 dollars now.", "That is cheap."])
    }

    @Test func joinsASentenceCutAcrossPieces() {
        let r = split(["The wea", "ther is ni", "ce tod", "ay! Let's g", "o out", "side."])
        #expect(r.all == ["The weather is nice today!", "Let's go outside."])
    }

    @Test func lastSentenceWithoutPunctuationEndsWithTheStream() {
        let r = split(["Sure", ". Talk soon"])
        #expect(r.all == ["Sure.", "Talk soon"])
    }

    @Test func emptyStreamGivesNothing() {
        #expect(split([]).all.isEmpty)
        #expect(split(["  "]).all.isEmpty)
    }
}
