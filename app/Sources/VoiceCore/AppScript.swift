import Foundation

// What this is for: voice-check's scripted run of apps launching, being talked to and quitting, driven through the
// same table of instances the app uses, so per-app conversations are checked end to end with speech in.
// Why custom: four verbs, one step per line, is the whole format; no scripting format or library is smaller than
// the dozen lines that parse it. AppScriptTests freezes it.

/// One step of a script: `launch BUNDLE_ID`, `turn BUNDLE_ID AUDIO`, `talk AUDIO`, `quit BUNDLE_ID`.
public enum AppScriptStep: Equatable, Sendable {
    case launch(String)
    /// That app comes to the front, then he talks; AUDIO is the file of what he says.
    case turn(String, audio: String)
    /// He talks with no change of the app in front: the turn goes to the active app, or the app he names.
    case talk(audio: String)
    case quit(String)
}

public enum AppScript {
    /// One step per line; blank lines and lines starting with # are skipped. A bad line is refused with its number.
    public static func parse(_ text: String) throws -> [AppScriptStep] {
        var steps: [AppScriptStep] = []
        for (n, raw) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            // AUDIO is the rest of the line, so its path may hold spaces.
            let talk = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true).map(String.init)
            let words = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true).map(String.init)
            switch (words.first, words.count) {
            case ("launch", 2): steps.append(.launch(words[1]))
            case ("quit", 2): steps.append(.quit(words[1]))
            case ("turn", 3): steps.append(.turn(words[1], audio: words[2]))
            case ("talk", 2...): steps.append(.talk(audio: talk[1]))
            default:
                throw HostAppError("script line \(n + 1): \(line) (the steps are launch ID, turn ID AUDIO, talk AUDIO, quit ID)")
            }
        }
        return steps
    }
}
