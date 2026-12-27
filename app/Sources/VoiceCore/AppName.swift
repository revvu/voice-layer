import Foundation
import NaturalLanguage
import Synchronization

// What this is for: he says an app's name to talk to it ("Brindle, plan my day"). Once his words are written down,
// this finds whether they open with the name in a config file, so the turn goes to that app with no model call
// and no wait. In the prototype wake mode (AppTurns.wakeMode) the same check decides whether a level 2 segment is
// a turn at all.
// Why custom: the Mac's activation notices are AppKit's own, folding case and accents is Foundation's, and splitting
// into words is NaturalLanguage's NLTokenizer. What is left is a word-prefix compare over the config names: no
// library maps a transcript's opening words to a config's name. Keyword spotting (SpeechAnalyzer's custom
// vocabulary, wake-word kits such as Porcupine) answers a different question, listening for a word before a turn,
// and would add a second listener. experiments/wake/README.md surveys those kits for the wake mode and keeps this
// check: they need a per-word model, an account, or a second speech model, where the transcript is already written.
// AppNameTests' match table freezes it.
//
// A near-spelling (a stopgap): the speech-to-text sometimes writes a name a letter off ("Prindle" for Brindle), so when
// no name opens his words exactly, a second pass accepts opening words a letter or two from a name, as long as each
// word that differs is not an English word: that test is what keeps "Click" from waking Clock and "Bridle" from
// waking Brindle, where sound alone (a phonetic code) would let them through. The bound is one edit for a name word
// of four to six letters, two for seven or more; three letters or fewer must match exactly. The English words are
// NaturalLanguage's own (NLEmbedding's English vocabulary); with no vocabulary on the Mac the pass is off. Remove
// this pass once the speech model is taught the names, FluidAudio's custom vocabulary (A1 in
// experiments/turn/wake-fixes.md), which fixes the spelling where it is made.

public enum AppName {
    /// One config file: the app's bundle identifier (the file's name) and the name it gives.
    public struct Config: Equatable, Sendable {
        public let id: String
        public let name: String

        public init(id: String, name: String) {
            self.id = id
            self.name = name
        }
    }

    /// Where a level 1 turn (or a wake-mode level 2 segment) goes, decided once, after his words are written down.
    public enum Resolution: Equatable, Sendable {
        /// His words open with the name of a running app with a config: that app, by the identifier it runs under.
        case named(String)
        /// They open with the name of an app with a config that is not running: the config's name.
        case notOpen(String)
        /// No name: the active app (nil: the plain conversation).
        case active(String?)
    }

    /// Lowercased, accents dropped, split into words: "BRINDLE desktop, export" is brindle, desktop, export.
    static func words(_ text: String) -> [String] {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = folded
        return tokenizer.tokens(for: folded.startIndex..<folded.endIndex).map { String(folded[$0]) }
    }

    /// The config whose name's words open the transcript's words; the longest name wins ("Brindle Desktop" over
    /// "Brindle"). The name must open the sentence: "plan my day in Brindle" is ordinary words. Whole words only:
    /// "Datebook" is not "Date". Two configs whose names fold to the same words never match, as there is no telling
    /// which he means; `log` gets one line naming both. Only when no name opens them exactly, a near-spelling of a
    /// name may (`near`).
    public static func match(_ transcript: String, configs: [Config], log: (String) -> Void = { _ in }) -> Config? {
        let said = words(transcript)
        var best: (config: Config, count: Int)?
        var twice: Set<[String]> = []
        for (i, c) in configs.enumerated() {
            let name = words(c.name)
            guard !name.isEmpty, said.starts(with: name), !twice.contains(name) else { continue }
            if let other = configs[(i + 1)...].first(where: { words($0.name) == name }) {
                twice.insert(name)
                log("Voice: the name \(c.name) is in two config files, \(c.id) and \(other.id): neither is called by name")
                continue
            }
            if name.count > (best?.count ?? 0) { best = (c, name.count) }
        }
        if let best { return best.config }
        // Names in two config files are never called, near or not.
        let names = configs.map { words($0.name) }
        return near(said, configs: configs.filter { c in names.filter { $0 == words(c.name) }.count == 1 }, log: log)
    }

    /// The second pass: the config whose name's words open his words, each word equal or a near-spelling that is not
    /// an English word. The longest name wins; two configs near at the same length match neither, and `log` names
    /// both.
    static func near(_ said: [String], configs: [Config], log: (String) -> Void) -> Config? {
        var found: [(config: Config, count: Int)] = []
        for c in configs {
            let name = words(c.name)
            guard !name.isEmpty, said.count >= name.count,
                  zip(name, said).allSatisfy({ $0 == $1 || isNear($1, to: $0, log: log) }) else { continue }
            found.append((c, name.count))
        }
        guard let longest = found.map(\.count).max() else { return nil }
        let top = found.filter { $0.count == longest }
        if top.count > 1 {
            log("Voice: \(said.prefix(longest).joined(separator: " ")) is near the names \(top[0].config.name) (\(top[0].config.id)) "
                + "and \(top[1].config.name) (\(top[1].config.id)): neither is called by name")
            return nil
        }
        return top[0].config
    }

    /// A heard word within the bound of a name's word (one edit for four to six letters, two for seven or more, none
    /// for three or fewer) that is not itself an English word.
    static func isNear(_ heard: String, to name: String, log: (String) -> Void) -> Bool {
        let bound = name.count <= 3 ? 0 : name.count <= 6 ? 1 : 2
        guard bound > 0, distance(heard, name) <= bound else { return false }
        return isEnglish(heard, log: log) == false
    }

    /// The Mac's English vocabulary, loaded on the first near-spelling (about 0.3 s once). nil: none on this Mac,
    /// said once in the log, and no near-spelling is accepted.
    private static let english = Mutex<(loaded: Bool, vocabulary: NLEmbedding?)>((false, nil))

    static func isEnglish(_ word: String, log: (String) -> Void) -> Bool? {
        english.withLock { state in
            if !state.loaded {
                state = (true, NLEmbedding.wordEmbedding(for: .english))
                if state.vocabulary == nil {
                    log("Voice: no English vocabulary on this Mac, so a near-spelling of an app's name is not accepted")
                }
            }
            return state.vocabulary?.contains(word)
        }
    }

    /// Edit distance with adjacent transpositions (optimal string alignment): "brindel" is one from "brindle".
    /// What this is for: how far a heard word is from a name's word. Why custom: neither the Swift standard library nor
    /// Foundation has an edit distance, and a package for these twenty lines costs more than it saves.
    /// AppNameTests' distance table freezes it.
    static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var d = [[Int]](repeating: [Int](repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in 0...a.count { d[i][0] = i }
        for j in 0...b.count { d[0][j] = j }
        for i in 1...a.count {
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + cost)
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] {
                    d[i][j] = min(d[i][j], d[i - 2][j - 2] + 1)
                }
            }
        }
        return d[a.count][b.count]
    }

    /// The turn's one choice. `running` holds the running apps' bundle identifiers, which the file system's names
    /// match whatever their case, as the lookup does.
    public static func resolve(transcript: String, configs: [Config], running: Set<String>, active: String?,
                               log: (String) -> Void = { _ in }) -> Resolution {
        guard let named = match(transcript, configs: configs, log: log) else { return .active(active) }
        guard let id = running.first(where: { $0.caseInsensitiveCompare(named.id) == .orderedSame }) else {
            return .notOpen(named.name)
        }
        return .named(id)
    }
}
