import Foundation
import Testing
@testable import VoiceCore

/// The splitting rule, with every expected value taken from Python's shlex.split(s, posix=True).
@Suite struct ShellWordsTests {
    static let table: [(String, [String])] = [
        ("list --date 2026-12-03", ["list", "--date", "2026-12-03"]),
        (#"add --title "Deep Work" --date 2026-12-03 --start 09:00 --end 11:00"#,
         ["add", "--title", "Deep Work", "--date", "2026-12-03", "--start", "09:00", "--end", "11:00"]),
        (#"add --title 'Deep Work' --note 'say "hi"'"#, ["add", "--title", "Deep Work", "--note", #"say "hi""#]),
        (#"say "a \"quoted\" word and a \\ backslash""#, ["say", #"a "quoted" word and a \ backslash"#]),
        (#""a\$b""#, [#"a\$b"#]),
        (#""a\`b""#, [#"a\`b"#]),
        (#"Deep\ Work"#, ["Deep Work"]),
        ("'+%A %H:%M'", ["+%A %H:%M"]),
        ("$HOME ~ * $(date) `date`", ["$HOME", "~", "*", "$(date)", "`date`"]),
        ("   list    --date  2026-12-03   ", ["list", "--date", "2026-12-03"]),
        ("\tlist\n--date\r\n2026-12-03", ["list", "--date", "2026-12-03"]),
        ("", []),
        ("   ", []),
        (#"a"b c"d"#, ["ab cd"]),
        ("a '' b", ["a", "", "b"]),
        ("+%A", ["+%A"]),
        (#""+%A""#, ["+%A"]),
        ("a # b", ["a", "#", "b"]),
    ]

    @Test(arguments: table)
    func splitsAsShlexDoes(_ line: String, _ words: [String]) {
        #expect(ShellWords.split(line) == words)
    }

    @Test(arguments: [#"add --title "Deep Work"#, "it's", #"end\"#])
    func anUnbalancedQuoteOrTrailingBackslashIsNil(_ line: String) {
        #expect(ShellWords.split(line) == nil)
    }
}
