import Foundation
import Testing
@testable import VoiceCore

/// The lookup: one file per app in one folder, named by the app's bundle identifier, read afresh each time.
@Suite struct HostAppLookupTests {
    let sample = repoRoot.appendingPathComponent("app/samples/date/voice-layer.json")
    let root: URL
    let apps: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("lookup-\(UUID().uuidString)").resolvingSymlinksInPath()
        apps = root.appendingPathComponent("apps")
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
    }

    func find(_ id: String?) -> HostApp.Lookup {
        HostApp.lookup(bundleID: id, in: apps)
    }

    @Test func aFileNamedByTheBundleIdentifierIsFound() throws {
        try FileManager.default.copyItem(at: sample, to: apps.appendingPathComponent("com.apple.TextEdit.json"))
        let app = try #require(find("com.apple.TextEdit").app)
        #expect(app.name == "date" && app.tools.map(\.command) == ["/bin/date"])
        // The working folder is the file's path with .json removed, beside it in apps/.
        #expect(app.file?.path == apps.appendingPathComponent("com.apple.TextEdit.json").path)
        #expect(app.folder.path == apps.appendingPathComponent("com.apple.TextEdit").path)
        #expect(HostApp.logLine(bundleID: "com.apple.TextEdit", .app(app)) == "Voice: active app com.apple.TextEdit: date")
    }

    @Test func noFileIsThePlainConversation() {
        #expect(find("com.apple.finder") == .none)
        #expect(HostApp.logLine(bundleID: "com.apple.finder", .none) == "Voice: active app com.apple.finder: none")
    }

    @Test func noFolderIsNoFile() {
        let missing = root.appendingPathComponent("no-such-folder")
        #expect(HostApp.lookup(bundleID: "com.apple.TextEdit", in: missing) == .none)
    }

    /// An unknown line in a version-2 file is refused, naming the field.
    @Test func aBrokenFileIsRefusedWithTheFieldNamed() throws {
        var obj = try JSONSerialization.jsonObject(with: Data(contentsOf: sample)) as! [String: Any]
        obj["confirm"] = "ask"
        try JSONSerialization.data(withJSONObject: obj).write(to: apps.appendingPathComponent("com.apple.TextEdit.json"))
        let found = find("com.apple.TextEdit")
        let reason = "confirm: not a field (the fields are version, name, tools)"
        #expect(found == .refused(reason))
        #expect(found.app == nil)
        #expect(HostApp.logLine(bundleID: "com.apple.TextEdit", found) == "Voice: active app com.apple.TextEdit: refused: " + reason)
    }

    /// A link is read through, not resolved: the working folder stays in apps/, never beside the real file, which
    /// may sit in the app's own repo or data.
    @Test func aSymbolicLinksWorkingFolderIsInApps() throws {
        let real = root.appendingPathComponent("Brindle")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: sample, to: real.appendingPathComponent("voice-layer.json"))
        try FileManager.default.createSymbolicLink(at: apps.appendingPathComponent("com.example.Brindle.json"),
                                                   withDestinationURL: real.appendingPathComponent("voice-layer.json"))
        let app = try #require(find("com.example.Brindle").app)
        #expect(app.folder.path == apps.appendingPathComponent("com.example.Brindle").path)
        #expect(app.name == "date")
        // A link whose file is gone is no file.
        try FileManager.default.removeItem(at: real)
        #expect(find("com.example.Brindle") == .none)
    }

    @Test func noIdentifierOrVoiceItselfIsThePlainConversation() throws {
        // The same folder finds a file for another app, so these are refused by the rule, not by an empty folder.
        for name in ["com.revvu.Voice.json", ".json", "com.apple.TextEdit.json"] {
            try FileManager.default.copyItem(at: sample, to: apps.appendingPathComponent(name))
        }
        #expect(find("com.apple.TextEdit").app != nil)
        #expect(find(nil) == .none)
        #expect(find("") == .none)
        #expect(find("com.revvu.Voice") == .none)
        #expect(find("com.revvu.voice") == .none)
        #expect(find("../apps/com.apple.TextEdit") == .none)
        #expect(HostApp.logLine(bundleID: nil, .none) == "Voice: active app unknown: none")
    }

    @Test func bothSamplesAreFoundUnderAnAppsName() throws {
        for (sample, id, command) in [("date", "com.apple.TextEdit", "/bin/date"), ("cal", "com.apple.calculator", "/usr/bin/cal")] {
            try FileManager.default.copyItem(at: repoRoot.appendingPathComponent("app/samples/\(sample)/voice-layer.json"),
                                             to: apps.appendingPathComponent(id + ".json"))
            let app = try #require(find(id).app)
            #expect(app.name == sample && app.tools.map(\.command) == [command])
        }
    }

    @Test func aNewFileWorksOnTheNextLookup() throws {
        #expect(find("com.apple.TextEdit") == .none)
        try FileManager.default.copyItem(at: sample, to: apps.appendingPathComponent("com.apple.TextEdit.json"))
        #expect(find("com.apple.TextEdit").app != nil)
    }

    /// Brindle's file today, the version-1 shape: refused, saying version 2 or 3 is needed and where the guide is.
    @Test func aVersionOneFileIsRefusedPointingAtTheGuide() throws {
        let old: [String: Any] = ["version": 1, "name": "Brindle", "command": "/bin/date", "about": "x."]
        try JSONSerialization.data(withJSONObject: old).write(to: apps.appendingPathComponent("com.example.Brindle.json"))
        #expect(find("com.example.Brindle") == .refused("version: must be 2 or 3 (version 1 named one command; see docs/voice-layer-apps.md)"))
    }
}
