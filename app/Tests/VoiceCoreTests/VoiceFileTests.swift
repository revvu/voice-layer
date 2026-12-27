import Foundation
import Testing
@testable import VoiceCore

/// An app's VOICE.md: what Voice Layer is for inside the app, in the app's own words, read with its config at every
/// turn and put first in each of its conversations, before Voice Layer's own rules.
@MainActor
@Suite struct VoiceFileTests {
    let sample = repoRoot.appendingPathComponent("app/samples/date/voice-layer.json")
    static let id = "com.example.voicemd"
    let root: URL
    let apps: URL
    var config: URL { apps.appendingPathComponent(Self.id + ".json") }
    var voiceFile: URL { HostApp.voiceFile(of: config) }

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("voicemd-\(UUID().uuidString)").resolvingSymlinksInPath()
        apps = root.appendingPathComponent("apps")
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
    }

    func find() -> HostApp.Lookup { HostApp.lookup(bundleID: Self.id, in: apps) }
    func addConfig() throws { try FileManager.default.copyItem(at: sample, to: config) }
    func write(_ text: String) throws { try Data(text.utf8).write(to: voiceFile) }

    // MARK: Load

    /// The path sits beside the config, out of the working folder where the app's tools run.
    @Test func theFileSitsBesideTheConfig() {
        #expect(voiceFile.path == apps.appendingPathComponent(Self.id + ".md").path)
        #expect(voiceFile.deletingLastPathComponent().path != HostApp.workFolder(of: config).path)
    }

    @Test func aVoiceFileIsReadWithTheConfig() throws {
        try addConfig()
        try write("In this app, begin every reply with the word Ahoy.\n\n")
        let app = try #require(find().app)
        #expect(app.voiceText == "In this app, begin every reply with the word Ahoy.")
    }

    @Test(arguments: [nil, "", "  \n\t\n "])
    func noFileOrOnlyWhitespaceIsNoText(_ text: String?) throws {
        try addConfig()
        if let text { try write(text) }
        let app = try #require(find().app)
        #expect(app.voiceText == nil)
        // The same app as the config alone builds.
        #expect(app == (try HostApp.decode(Data(contentsOf: config), folder: HostApp.workFolder(of: config), file: config)))
    }

    @Test func aFileThatIsNotUTF8RefusesTheApp() throws {
        try addConfig()
        try Data([0x41, 0xFF, 0xFE, 0x42]).write(to: voiceFile)
        guard case .refused(let reason) = find() else { Issue.record("not refused: \(find())"); return }
        #expect(reason.hasPrefix("VOICE.md: "))
    }

    @Test func aVoiceFileWithNoConfigDoesNothing() throws {
        try write("Ahoy.")
        #expect(find() == .none)
        #expect(HostApp.configs(in: apps).isEmpty)
    }

    /// A VOICE.md the app's tools could reach, in its working folder, is not the app's VOICE.md.
    @Test func aVoiceFileInTheWorkingFolderIsIgnored() throws {
        try addConfig()
        let work = HostApp.workFolder(of: config)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        try Data("Ahoy.".utf8).write(to: work.appendingPathComponent("VOICE.md"))
        #expect(try #require(find().app).voiceText == nil)
    }

    /// Read through a link, as the config is.
    @Test func aLinkedVoiceFileIsReadThrough() throws {
        try addConfig()
        let real = root.appendingPathComponent("VOICE.md")
        try Data("Ahoy.".utf8).write(to: real)
        try FileManager.default.createSymbolicLink(at: voiceFile, withDestinationURL: real)
        #expect(try #require(find().app).voiceText == "Ahoy.")
    }

    // MARK: Order

    @Test func theTextComesFirstAndTheRulesAfterUnchanged() throws {
        let plain = try HostApp.load(sample)
        let text = HostApp(name: plain.name, tools: plain.tools, folder: plain.folder, file: plain.file, voiceText: "T")
        #expect(text.systemPrompt("BASE") == "T\n\n" + plain.systemPrompt("BASE"))
        // Without text, the base's prompt byte for byte.
        #expect(Data(plain.systemPrompt("BASE").utf8) == (try Data(contentsOf: fixtures.appendingPathComponent("date-system-prompt.txt")))
                + Data((" " + HostApp.heldSentence).utf8))
    }

    /// Claude Code is started with the app's prompt, VOICE.md first.
    @Test func claudeCodeIsStartedWithTheTextFirst() async throws {
        try addConfig()
        try write("T says hello.")
        let app = try #require(find().app)
        let box = Sandbox()
        let row = try #require(try ModelsFile.load(repoRoot.appendingPathComponent("experiments/models.json")).model("claude-haiku-5-5"))
        let model = try #require(ModelFactory.make(row, for: app, systemPrompt: "S", claude: fakeClaude, claudeDir: box.root))
        await until({ box.log.launches.count == 1 })
        let argv = try #require(box.log.launches.first?.fields["argv"] as? [String])
        let prompt = try #require(argv.firstIndex(of: "--system-prompt").map { argv[$0 + 1] })
        #expect(prompt.hasPrefix("T says hello.\n\nS\n\n"))
        #expect(prompt == app.systemPrompt("S"))
        _ = model
    }

    // MARK: Fresh start

    @Test func addingChangingOrDeletingTheFileStartsTheConversationFresh() throws {
        try addConfig()
        var lines: [String] = []
        let instances = AppInstances { _ in ScriptedModel([]) }
        instances.lookup = { [apps] id in HostApp.lookup(bundleID: id, in: apps) }
        instances.running = { [Self.id] }
        instances.log = { lines.append($0) }
        let first = instances.turn(active: Self.id).0
        #expect(lines == ["Voice: instance started \(Self.id) (first turn)"])

        // Unchanged: the same instance.
        #expect(instances.turn(active: Self.id).0 === first)
        #expect(lines.count == 1)

        let restarted = ["Voice: instance ended \(Self.id) (config change)", "Voice: instance started \(Self.id) (config change)"]
        try write("Ahoy.")
        let added = instances.turn(active: Self.id).0
        #expect(added !== first && added.app?.voiceText == "Ahoy.")
        #expect(Array(lines.suffix(2)) == restarted)
        #expect(instances.turn(active: Self.id).0 === added)

        try write("Ahoy there.")
        let changed = instances.turn(active: Self.id).0
        #expect(changed !== added && changed.app?.voiceText == "Ahoy there.")
        #expect(Array(lines.suffix(2)) == restarted)

        try FileManager.default.removeItem(at: voiceFile)
        let deleted = instances.turn(active: Self.id).0
        #expect(deleted !== changed && deleted.app?.voiceText == nil)
        #expect(Array(lines.suffix(2)) == restarted)
        #expect(lines.count == 7)
    }

    // MARK: Log line

    @Test func theLogLineNotesTheFile() throws {
        try addConfig()
        let plain = find()
        #expect(HostApp.logLine(bundleID: Self.id, plain) == "Voice: active app \(Self.id): date")
        try write("Ahoy.")
        #expect(HostApp.logLine(bundleID: Self.id, find()) == "Voice: active app \(Self.id): date, with VOICE.md")
    }
}
