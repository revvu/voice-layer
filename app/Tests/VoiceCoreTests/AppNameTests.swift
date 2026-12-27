import Foundation
import Testing
@testable import VoiceCore

/// Calling an app by name: whether his words open with the name in a config file. The table freezes AppName.
@Suite struct AppNameTests {
    static let brindle = AppName.Config(id: "dw", name: "Brindle")
    static let desktop = AppName.Config(id: "dwd", name: "Brindle Desktop")
    static let date = AppName.Config(id: "date", name: "Date")
    static let cafe = AppName.Config(id: "cafe", name: "Café Notes")

    func resolve(_ said: String, _ configs: [AppName.Config], running: Set<String> = ["dw", "dwd", "date", "cafe"],
                 active: String? = "front") -> AppName.Resolution {
        AppName.resolve(transcript: said, configs: configs, running: running, active: active)
    }

    @Test(arguments: ["Brindle, plan my day", "brindle plan", "Brindle.", "BRINDLE: export", "  Brindle plan my day"])
    func theNameOpeningHisWordsNamesTheApp(_ said: String) {
        #expect(resolve(said, [Self.brindle, Self.date]) == .named("dw"))
    }

    @Test func theLongestNameWins() {
        for configs in [[Self.brindle, Self.desktop], [Self.desktop, Self.brindle]] {
            #expect(resolve("BRINDLE desktop, export", configs) == .named("dwd"))
            #expect(resolve("Brindle, export the desktop", configs) == .named("dw"))
        }
    }

    @Test func aNameIsWholeWordsAtTheStartOnly() {
        #expect(resolve("Datebook, what's on today?", [Self.date]) == .active("front"))
        #expect(resolve("plan my day in Brindle", [Self.brindle]) == .active("front"))
        #expect(resolve("Brindle desk", [Self.desktop]) == .active("front"))
        #expect(resolve("", [Self.brindle]) == .active("front"))
    }

    @Test func caseAndAccentsAreFolded() {
        #expect(resolve("cafe notes, add milk", [Self.cafe]) == .named("cafe"))
        #expect(resolve("CAFÉ NOTES add milk", [Self.cafe]) == .named("cafe"))
    }

    @Test func twoConfigsWithTheSameFoldedNameNeverMatchAndOneLineNamesBoth() {
        var lines: [String] = []
        let twins = [AppName.Config(id: "one", name: "Brindle"), AppName.Config(id: "two", name: "BRINDLE"), Self.date]
        let found = AppName.resolve(transcript: "Brindle, plan my day", configs: twins, running: ["one", "two", "date"],
                                    active: "front") { lines.append($0) }
        #expect(found == .active("front"))
        #expect(lines == ["Voice: the name Brindle is in two config files, one and two: neither is called by name"])
        // The other names still work.
        #expect(resolve("Date, what day is it?", twins) == .named("date"))
    }

    @Test func aNamedAppThatIsNotRunningIsNotOpen() {
        #expect(resolve("Brindle, plan my day", [Self.brindle], running: ["date"]) == .notOpen("Brindle"))
    }

    @Test func theRunningAppsIdentifierWinsWhateverItsCase() {
        let c = [AppName.Config(id: "com.apple.textedit", name: "Notes")]
        #expect(resolve("Notes, read it", c, running: ["com.apple.TextEdit"]) == .named("com.apple.TextEdit"))
    }

    @Test func noNameIsTheActiveApp() {
        #expect(resolve("What day is it?", [Self.brindle, Self.date]) == .active("front"))
        #expect(resolve("What day is it?", [], active: nil) == .active(nil))
    }

    // A near-spelling: the speech-to-text writes a name a letter off. Only when no name matches exactly, and only
    // when the heard word is not an English word.
    static let clock = AppName.Config(id: "clk", name: "Clock")
    static let fox = AppName.Config(id: "fox", name: "Fox")

    @Test func aNearSpellingThatIsNoEnglishWordNamesTheApp() {
        let apps = [Self.brindle, Self.clock]
        #expect(resolve("Prindle, plan the week", apps, running: ["dw", "clk"]) == .named("dw"))
        #expect(resolve("Prindle, plan the week", apps, running: ["clk"]) == .notOpen("Brindle"))
        #expect(resolve("Brindel, add gym", apps, running: ["dw", "clk"]) == .named("dw"))
        #expect(resolve("Clok, what day is it?", apps, running: ["dw", "clk"]) == .named("clk"))
    }

    @Test func anEnglishWordNearANameIsOrdinaryWords() {
        let apps = [Self.brindle, Self.clock]
        #expect(resolve("Click on the link", apps) == .active("front"))
        #expect(resolve("Bridle me", apps) == .active("front"))
        #expect(resolve("Kindle, read it", apps) == .active("front"))  // two from Brindle, and English
        #expect(resolve("Block it", apps) == .active("front"))
    }

    @Test func aNearSpellingIsBoundByTheNamesLength() {
        #expect(resolve("Quindle, plan", [Self.brindle]) == .named("dw"))  // two edits, seven letters
        #expect(resolve("Klok, what day is it?", [Self.clock]) == .active("front"))  // two edits, five letters
        #expect(resolve("Daet, what day?", [Self.date]) == .named("date"))  // one transposition, four letters
        #expect(resolve("Fax, send it", [Self.fox]) == .active("front"))  // three letters: exact only
        #expect(resolve("Fxo, send it", [Self.fox]) == .active("front"))
        #expect(resolve("Fox, send it", [Self.fox], running: ["fox"]) == .named("fox"))
    }

    @Test func aNameOfSeveralWordsIsNearOnlyIfEveryWordIs() {
        #expect(resolve("Brindel Desktop, export", [Self.desktop]) == .named("dwd"))
        #expect(resolve("Brindel desk, export", [Self.desktop]) == .active("front"))
        #expect(resolve("Brindel", [Self.desktop]) == .active("front"))  // fewer words than the name
    }

    @Test func anExactNameIsNeverReroutedByANearOne() {
        let prindle = AppName.Config(id: "tw", name: "Prindle")
        #expect(resolve("Brindle, plan", [prindle, Self.brindle], running: ["tw", "dw"]) == .named("dw"))
        #expect(resolve("Prindle, plan", [prindle, Self.brindle], running: ["tw", "dw"]) == .named("tw"))
    }

    @Test func twoConfigsEquallyNearMatchNeitherAndOneLineNamesBoth() {
        var lines: [String] = []
        let apps = [AppName.Config(id: "dw", name: "Brindle"), AppName.Config(id: "tw", name: "Prindles")]
        let found = AppName.resolve(transcript: "Prindle, plan", configs: apps, running: ["dw", "tw"],
                                    active: "front") { lines.append($0) }
        #expect(found == .active("front"))
        #expect(lines == ["Voice: prindle is near the names Brindle (dw) and Prindles (tw): neither is called by name"])
    }

    @Test func theLongestNearNameWins() {
        #expect(resolve("Brindel Desktop, export", [Self.brindle, Self.desktop]) == .named("dwd"))
    }

    @Test func twoConfigsWithTheSameNameAreNotCalledNearEither() {
        var lines: [String] = []
        let twins = [AppName.Config(id: "one", name: "Brindle"), AppName.Config(id: "two", name: "BRINDLE")]
        let found = AppName.resolve(transcript: "Prindle, plan", configs: twins, running: ["one", "two"],
                                    active: "front") { lines.append($0) }
        #expect(found == .active("front"))
        #expect(lines.isEmpty)
    }

    /// The distance table: optimal string alignment (an adjacent swap is one edit).
    @Test(arguments: [
        ("prindle", "brindle", 1), ("brindel", "brindle", 1), ("bridle", "brindle", 1), ("rindle", "brindle", 1),
        ("quindle", "brindle", 2), ("kindle", "brindle", 2), ("spindle", "brindle", 2),
        ("click", "clock", 1), ("clok", "clock", 1), ("block", "clock", 1), ("klok", "clock", 2),
        ("brindle", "brindle", 0), ("", "", 0), ("", "abc", 3), ("abc", "", 3), ("ab", "ba", 1), ("abcd", "badc", 2),
        ("ca", "abc", 3), ("datebook", "date", 4), ("kitten", "sitting", 3), ("brindleplan", "brindle", 4),
        ("café", "cafe", 1), ("a", "b", 1),
    ])
    func theDistanceTable(_ a: String, _ b: String, _ d: Int) {
        #expect(AppName.distance(a, b) == d)
        #expect(AppName.distance(b, a) == d)
    }
}
