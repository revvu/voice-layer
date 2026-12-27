/// Splits one string into words the way a shell splits a command line, and does nothing else a shell does: no
/// variable, tilde, glob or command expansion, so `$HOME`, `~`, `*` and `$(date)` stay literal. HostApp uses it for
/// a call whose argument list holds a single string (small models put the whole command line in one string).
///
/// The rule is Python's `shlex.split(s, posix=True)`, which the tests take their expected values from: unquoted
/// spaces, tabs and newlines separate words; a single-quoted span is literal; a double-quoted span keeps its spaces,
/// and inside it a backslash escapes only `"` and `\` (kept before anything else); outside quotes a backslash escapes
/// the next character; adjacent parts join into one word, and `''` is an empty word. An unbalanced quote or a
/// trailing backslash is nil: the caller keeps the string as given.
///
/// Custom, because no maintained library splits a command line without running a shell (surveyed Dec 2, 2026):
/// - Foundation: no splitter (Process takes an argument list; Scanner is a building block, not a rule).
/// - swift-argument-parser 1.6.1 (Apache 2.0, released 2025): parses an argv it is given; no string splitter.
/// - swift-tools-support-core (Apache 2.0, maintained): `spm_shellEscaped` quotes a word; nothing splits.
/// - SwiftPM (Apache 2.0, maintained): PkgConfig's `splitEscapingSpace` is private and handles escaped spaces only.
/// - swift-driver (Apache 2.0, maintained): `tokenizeResponseFileLine` is private, and treats `'` and `"` alike with
///   backslashes live inside both (LLVM response files, not a shell's rule).
/// - Swift Package Index, searched for shlex, shell words, shellwords, shell split, command line split, argv split
///   and split arguments: no package. "shell quote" finds SwiftPackageIndex/ShellQuote (Apache 2.0, 1.0.2, last
///   pushed 2023), which quotes for a shell and does not split.
/// - schwa/Everything 1.2.5 (BSD-3, maintained) has a `shlex` function in a grab-bag utility package; it scans
///   Foundation-style quoted strings, so single quotes and adjacent parts ("a"b) do not follow the rule.
/// - POSIX wordexp(3) in Darwin's libc: verified to run /bin/sh as a child and to expand `$HOME`; out, since the
///   model runs only the app's command, never a shell.
/// No other ecosystem ships an official Swift port of shlex. ShellWordsTests freezes the rule.
public enum ShellWords {
    public static func split(_ line: String) -> [String]? {
        enum Quote { case none, single, double }
        var words: [String] = []
        // Unicode scalars, not Characters: Swift reads "\r\n", or a quote followed by a combining mark, as one Character.
        var word = String.UnicodeScalarView()
        var inWord = false
        var quote = Quote.none
        var escaped = false
        for c in line.unicodeScalars {
            if escaped {
                // Inside double quotes a backslash escapes only " and \; before anything else it stays.
                if quote == .double, c != "\"", c != "\\" { word.append("\\") }
                word.append(c)
                escaped = false
                continue
            }
            switch (quote, c) {
            case (.single, "'"), (.double, "\""): quote = .none
            case (.single, _): word.append(c)
            case (.double, "\\"), (.none, "\\"): escaped = true; inWord = true
            case (.double, _): word.append(c)
            case (.none, "'"): quote = .single; inWord = true
            case (.none, "\""): quote = .double; inWord = true
            case (.none, " "), (.none, "\t"), (.none, "\n"), (.none, "\r"):
                if inWord { words.append(String(word)) }
                word = String.UnicodeScalarView()
                inWord = false
            case (.none, _): word.append(c); inWord = true
            }
        }
        guard quote == .none, !escaped else { return nil }
        if inWord { words.append(String(word)) }
        return words
    }
}
