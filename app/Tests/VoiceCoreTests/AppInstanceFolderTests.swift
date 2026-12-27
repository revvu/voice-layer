import Foundation
import Testing
@testable import VoiceCore

/// A Voice Layer folder of its own per test: apps/ with config files, as ~/.config/voice-layer/apps is.
final class AppsFolder {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("voice-apps-\(UUID().uuidString)")
        .resolvingSymlinksInPath()
    var apps: URL { root.appendingPathComponent("apps") }
    init() { try? FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: root) }

    /// Writes apps/ID.json with one tool.
    func add(_ id: String, name: String, command: String, about: String = "x.") throws {
        let obj: [String: Any] = ["version": 2, "name": name, "tools": [["name": name, "command": command, "about": about]]]
        try JSONSerialization.data(withJSONObject: obj).write(to: apps.appendingPathComponent(id + ".json"))
    }

    func lookup(_ id: String) -> HostApp.Lookup { HostApp.lookup(bundleID: id, in: apps) }
}

/// Each app works out of its own folder beside its config, which its instance makes and Voice never deletes.
@MainActor
@Suite struct AppInstanceFolderTests {
    func table(_ folder: AppsFolder, model: any LanguageModel = ScriptedModel([])) -> AppInstances {
        let t = AppInstances { _ in model }
        t.lookup = { folder.lookup($0) }
        t.log = { _ in }
        return t
    }

    @Test func anAppsFolderIsItsConfigsPathWithoutJSONAndItsInstanceMakesIt() throws {
        let f = AppsFolder()
        try f.add("com.example.Brindle", name: "date", command: "/bin/date")
        let folder = f.apps.appendingPathComponent("com.example.Brindle")
        #expect(f.lookup("com.example.Brindle").app?.folder.path == folder.path)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        let t = table(f)
        t.reconcile(running: ["com.example.Brindle"], reason: .launch)
        var isDir: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDir) && isDir.boolValue)
        // The same rule for a config loaded by path, as voice-check's --host-app and voice-tools load one.
        #expect(try HostApp.load(f.apps.appendingPathComponent("com.example.Brindle.json")).folder.path == folder.path)
    }

    @Test func theCommandRunsInTheAppsFolderThroughTheTurnsOwnRunner() async throws {
        let f = AppsFolder()
        try f.add("pwd.app", name: "pwd", command: "/bin/pwd", about: "pwd prints the folder it runs in.")
        let model = ScriptedModel([[call(["-P"])], [.text("Done.")]])
        let t = table(f, model: model)
        t.running = { ["pwd.app"] }
        let listener = FakeListener("Where are you?")
        // The conversation's own runTool: CommandRunner, as the app runs it.
        let c = Conversation(instances: t, systemPrompt: "S", listener: listener, speaker: FakeSpeaker())
        let turns = AppTurns(conversation: c)
        turns.activated("pwd.app")
        turns.log = { _ in }
        var record: TurnRecord?
        c.onTurnEnd = { record = $0 }
        await turns.press()
        await turns.press()
        await until { record != nil }
        let ran = try #require(record?.toolCalls.first?.result)
        #expect(ran.status == 0)
        // pwd -P prints the real path (/private/var/…); both sides are resolved the same way.
        let printed = URL(fileURLWithPath: ran.stdout.trimmingCharacters(in: .newlines)).resolvingSymlinksInPath()
        #expect(printed.path == f.apps.appendingPathComponent("pwd.app").resolvingSymlinksInPath().path)
    }

    @Test func aFileLeftInTheFolderOutlivesItsInstanceAndTheNextOneFindsIt() throws {
        let f = AppsFolder()
        try f.add("a", name: "date", command: "/bin/date")
        let t = table(f)
        t.reconcile(running: ["a"], reason: .launch)
        let first = try #require(t.apps["a"])
        let note = try #require(first.app?.folder.appendingPathComponent("note.txt"))
        try Data("Pip".utf8).write(to: note)
        t.reconcile(running: [], reason: .quit)
        #expect(t.apps["a"] == nil && first.ended)
        #expect(FileManager.default.fileExists(atPath: note.path))
        t.reconcile(running: ["a"], reason: .launch)
        let second = try #require(t.apps["a"])
        #expect(second !== first && second.memory.exchanges.isEmpty)
        #expect(second.app?.folder == first.app?.folder)
        #expect(try String(contentsOf: note, encoding: .utf8) == "Pip")
    }

    @Test func aSymlinkedConfigsFolderIsInApps() throws {
        let f = AppsFolder()
        let repo = f.root.appendingPathComponent("Brindle")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        let real = repo.appendingPathComponent("voice-layer.json")
        try JSONSerialization.data(withJSONObject: ["version": 2, "name": "date",
                                                   "tools": [["name": "date", "command": "/bin/date", "about": "x."]]])
            .write(to: real)
        try FileManager.default.createSymbolicLink(at: f.apps.appendingPathComponent("com.example.Brindle.json"), withDestinationURL: real)
        let t = table(f)
        t.reconcile(running: ["com.example.Brindle"], reason: .launch)
        #expect(t.apps["com.example.Brindle"]?.app?.folder.path == f.apps.appendingPathComponent("com.example.Brindle").path)
        #expect(FileManager.default.fileExists(atPath: f.apps.appendingPathComponent("com.example.Brindle").path))
        #expect(!FileManager.default.fileExists(atPath: repo.appendingPathComponent("voice-layer").path))
    }
}

/// With Claude, each instance owns one Claude Code (the fake claude here), started with the instance for its app.
@MainActor
@Suite struct ClaudeInstanceTests {
    @MainActor final class Rig {
        let box = Sandbox()
        let folder = AppsFolder()
        var running: Set<String> = []
        let listener = FakeListener("")
        let instances: AppInstances
        let conversation: Conversation
        let turns: AppTurns
        var front: String? { didSet { turns.activated(front) } }

        init() throws {
            let row = try #require(try ModelsFile.load(repoRoot.appendingPathComponent("experiments/models.json")).model("claude-haiku-5-5"))
            try folder.add("a", name: "date", command: "/bin/date")
            try folder.add("b", name: "cal", command: "/usr/bin/cal")
            let root = box.root
            instances = AppInstances { app in ModelFactory.make(row, for: app, systemPrompt: "S", claude: fakeClaude, claudeDir: root)! }
            let folder = self.folder
            instances.lookup = { folder.lookup($0) }
            instances.log = { _ in }
            conversation = Conversation(instances: instances, systemPrompt: "S", listener: listener, speaker: FakeSpeaker())
            turns = AppTurns(conversation: conversation)
            instances.running = { [unowned self] in running }
            turns.log = { _ in }
        }

        func config(_ id: String) -> String { folder.apps.appendingPathComponent(id + ".json").path }

        /// The launches of Claude Code beside app `id`: its tool server is handed the app's config.
        func launches(_ id: String) -> [FakeLog.Entry] {
            box.log.launches.filter { launch in
                let argv = (launch.fields["argv"] as? [String]) ?? []
                guard let i = argv.firstIndex(of: "--mcp-config"), i + 1 < argv.count,
                      let o = try? JSONSerialization.jsonObject(with: Data(argv[i + 1].utf8)) as? [String: Any],
                      let servers = o["mcpServers"] as? [String: Any], let voice = servers["voice"] as? [String: Any],
                      let args = voice["args"] as? [String] else { return false }
                return args.first == config(id)
            }
        }

        func plainLaunches() -> [FakeLog.Entry] {
            box.log.launches.filter { !(($0.fields["argv"] as? [String]) ?? []).contains("--mcp-config") }
        }

        func turn(in id: String, _ text: String) async {
            front = id
            listener.transcript = text
            var done = false
            conversation.onTurnEnd = { _ in done = true }
            await turns.press()
            await turns.press()
            await until({ done })
        }
    }

    @Test func anAppsClaudeCodeStartsWithItsInstanceAndItsFirstTurnRestartsNothing() async throws {
        let r = try Rig()
        r.running = ["a"]
        r.instances.launched("a")
        await until({ r.box.log.launches.count == 2 })
        let a = try #require(r.launches("a").first)
        let argv = a.fields["argv"] as? [String] ?? []
        #expect(argv.firstIndex(of: "--system-prompt").map { argv[$0 + 1] } == AppInstancesTests.date.systemPrompt("S"))
        await r.turn(in: "a", "What day is it?")
        #expect(r.box.log.launches.count == 2)
        #expect(r.box.log.sent(to: a.session) == ["What day is it?"])
    }

    @Test func twoAppsHaveTwoClaudeCodesBesideThePlainOneAndEachIsSentOnlyItsNewestWords() async throws {
        let r = try Rig()
        r.running = ["a", "b"]
        r.instances.reconcile(running: r.running, reason: .voiceStart)
        await until({ r.box.log.launches.count == 3 })
        #expect(r.plainLaunches().count == 1 && r.launches("a").count == 1 && r.launches("b").count == 1)
        for text in ["a1", "b1", "a2", "b2"] { await r.turn(in: String(text.prefix(1)), text) }
        let log = r.box.log
        #expect(log.launches.count == 3)
        #expect(log.sent(to: r.launches("a")[0].session) == ["a1", "a2"])
        #expect(log.sent(to: r.launches("b")[0].session) == ["b1", "b2"])
        #expect(!log.inputs.contains { ($0.fields["content"] as? String ?? "").hasPrefix("Our conversation so far:") })
    }

    @Test func anInstanceEndingStopsItsClaudeCode() async throws {
        let r = try Rig()
        r.running = ["a"]
        r.instances.launched("a")
        await r.turn(in: "a", "Hello.")
        let pid = try #require(r.launches("a").first?.pid)
        #expect(alive(pid))
        r.running = []
        r.instances.reconcile(running: r.running, reason: .quit)
        await until({ !alive(pid) })
        #expect(!alive(pid))
        #expect(alive(try #require(r.plainLaunches().first?.pid)))
    }

    @Test func aModelChangeStopsEveryClaudeCodeAndStartsFreshOnes() async throws {
        let r = try Rig()
        r.running = ["a", "b"]
        r.instances.reconcile(running: r.running, reason: .voiceStart)
        await r.turn(in: "a", "Hello.")
        await until({ r.box.log.launches.count == 3 })
        let old = r.box.log.launches.map(\.pid)
        let row = try #require(try ModelsFile.load(repoRoot.appendingPathComponent("experiments/models.json")).model("claude-haiku-5-5"))
        let root = r.box.root
        r.instances.restart { app in ModelFactory.make(row, for: app, systemPrompt: "S", claude: fakeClaude, claudeDir: root)! }
        await until({ old.allSatisfy { !alive($0) } && r.box.log.launches.count == 6 })
        #expect(old.allSatisfy { !alive($0) })
        #expect(r.box.log.launches.count == 6)
        #expect(r.box.log.launches.suffix(3).allSatisfy { alive($0.pid) })
    }
}
