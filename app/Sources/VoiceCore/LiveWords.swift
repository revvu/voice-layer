import Foundation
import VoiceLink

/// One decoded piece of text from the streaming speech model, timed on the take's audio clock (seconds from its first
/// sample). A piece that begins with a space starts a new word; any other piece continues the word before it.
public struct LivePiece: Equatable, Sendable {
    public let text: String
    public let start: Double
    public let end: Double

    public init(text: String, start: Double, end: Double) {
        self.text = text
        self.start = start
        self.end = end
    }
}

/// What the streaming model has heard of a take so far: the pieces decoded since the last reading, and how far into
/// the take's audio the decoder has read, in seconds.
public struct LiveHeard: Equatable, Sendable {
    public var pieces: [LivePiece]
    public var decodedUntil: Double

    public init(pieces: [LivePiece], decodedUntil: Double) {
        self.pieces = pieces
        self.decodedUntil = decodedUntil
    }
}

/// The streaming side of a live take (`voice listen --live`): fed the take's samples as they arrive, it hands back
/// what it decoded. Voice runs Parakeet Unified at the 640 ms tier; tests use a stand-in.
public protocol LiveTranscribing: AnyObject, Sendable {
    /// The streaming model, as the ready line names it.
    var model: String { get }
    /// Loads the model, and the keyword spotter when `boost` has terms; the first call may download them.
    func prepare(boost: [String]) async throws
    /// Begins a take, forgetting the last one. `boost` is the listen's word list, empty for none.
    func begin(boost: [String]) async throws
    /// Feeds the take's next samples, 16 kHz mono, in order.
    func feed(_ samples: [Float]) async throws -> LiveHeard
    /// Decodes what is left and ends the take. `rescored` is the whole take's text after vocabulary boosting, when
    /// boosting changed it.
    func finish() async throws -> (heard: LiveHeard, rescored: String?)
    /// Drops the take.
    func cancel() async
}

/// The words heard since a live take's start, split into confirmed and volatile text: scratch-ear's rules.
///
/// The streaming model's greedy decoder never takes a piece back, so a word is settled once nothing more can attach
/// to it: another word has begun after it, or the decoder has read `closeAfter` seconds of audio past its last piece
/// without extending it, or the take has ended. Only the newest word can still be volatile, so confirmed text only
/// grows during a take. The final line is the one exception: with vocabulary boosting it carries the rescored text,
/// which may replace confirmed words (a heard "be" becoming "B").
/// Frozen by LiveWordsTests.
public struct LiveWords: Sendable {
    struct Word: Equatable, Sendable {
        var w: String
        var start: Double
        var end: Double
        /// Start of the word's last piece: a word can only grow from pieces decoded after it.
        var lastPieceStart: Double
    }

    private(set) var words: [Word] = []
    public private(set) var decodedUntil: Double = 0
    public let closeAfter: Double
    /// The model sometimes emits the word boundary as a piece of its own (a lone space before "2" or "X"), which
    /// glued "radius2" before this carried the boundary over to the next piece.
    private var spacePending = false

    public init(closeAfter: Double = 0.16) {
        self.closeAfter = closeAfter
    }

    public var isEmpty: Bool { words.isEmpty }
    public var texts: [String] { words.map(\.w) }

    public mutating func add(_ heard: LiveHeard) {
        for piece in heard.pieces {
            let startsWord = piece.text.hasPrefix(" ") || spacePending || words.isEmpty
            let text = piece.text.trimmingCharacters(in: .whitespaces)
            if text.isEmpty {
                spacePending = spacePending || piece.text.hasPrefix(" ")
                continue
            }
            spacePending = false
            if startsWord || Self.continuesLetterRun(words.last?.w, text) {
                words.append(Word(w: text, start: piece.start, end: piece.end, lastPieceStart: piece.start))
            } else {
                words[words.count - 1].w += text
                words[words.count - 1].end = piece.end
                words[words.count - 1].lastPieceStart = piece.start
            }
        }
        // A piece's end is provisional until the next piece arrives (the decoder emits pieces at a frame, with no
        // duration), so a word ends where the next word starts when that is earlier.
        for i in words.indices.dropLast() where words[i].end > words[i + 1].start {
            words[i].end = max(words[i].start, words[i + 1].start)
        }
        decodedUntil = max(decodedUntil, heard.decodedUntil)
    }

    /// Replaces the words' text with the rescored text of the whole take, keeping each word's timing when the rescored
    /// text has as many words. One that changes the count (a term of two words) spreads the words over the span.
    public mutating func replaceText(with text: String) {
        let newWords = text.split(separator: " ").map(String.init)
        guard !newWords.isEmpty, !words.isEmpty else { return }
        if newWords.count == words.count {
            for i in words.indices { words[i].w = newWords[i] }
            return
        }
        let start = words.first!.start, end = words.last!.end
        let step = (end - start) / Double(newWords.count)
        words = newWords.enumerated().map { i, w in
            let s = start + step * Double(i)
            return Word(w: w, start: s, end: s + step, lastPieceStart: s)
        }
    }

    /// Letters said without commas come out run together ("label it A B C" as "ABC"). An app that names things by a
    /// capital letter (3D Scratch's points) needs each as a word of its own, so a run of single capitals splits; an
    /// acronym such as "TV" splits too.
    static func continuesLetterRun(_ word: String?, _ piece: String) -> Bool {
        guard let word, !word.isEmpty, piece.count == 1, piece.first!.isUppercase, piece.first!.isASCII else { return false }
        return word.allSatisfy { $0.isUppercase && $0.isASCII && $0.isLetter }
    }

    /// How many leading words are confirmed; `final` confirms them all.
    public func confirmedCount(final: Bool) -> Int {
        guard let last = words.last else { return 0 }
        if final || decodedUntil >= last.lastPieceStart + closeAfter { return words.count }
        return words.count - 1
    }

    public struct Line: Equatable, Sendable {
        public let confirmed: String
        public let volatile: String
        public let words: [VoiceLink.Word]
        public let final: Bool

        /// The update line, sent `t` seconds after the take's start on the wall clock.
        public func json(t: Double) -> String {
            VoiceLink.update(t: t, confirmed: confirmed, volatile: volatile, words: words, final: final)
        }

        /// Two lines that say the same thing; an unchanged line is not sent again.
        public func sameText(as other: Line?) -> Bool {
            guard let other else { return false }
            return confirmed == other.confirmed && volatile == other.volatile && final == other.final
        }
    }

    public func line(final: Bool) -> Line {
        let n = confirmedCount(final: final)
        return Line(
            confirmed: words[..<n].map(\.w).joined(separator: " "),
            volatile: words[n...].map(\.w).joined(separator: " "),
            words: words.map { VoiceLink.Word(w: $0.w, start: $0.start, end: $0.end) },
            final: final)
    }
}
