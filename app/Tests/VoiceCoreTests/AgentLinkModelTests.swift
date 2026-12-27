import AgentLink
import Foundation
import Testing
@testable import VoiceCore
import VoiceLink

/// A stand-in agentlinkd on a scratch socket: it logs each request line it is sent and answers open with a session,
/// accounts with `accounts`, and send with the events `reply` gives for the words sent (by default a recorded turn of
/// the real agentlinkd, Fixtures/agent-link-haiku-turn.jsonl, with its ids swapped for the request's).
final class FakeAgentLink: @unchecked Sendable {
    let folder: URL
    var socket: URL { folder.appendingPathComponent("s.sock") }
    /// VoiceLink's server and connections, not sockets of its own: they close a descriptor only once nothing reads it.
    /// Closed sooner, its number goes to another test's socket, and that test's request is read here and never answered.
    private let server: LinkServer
    private let lock = NSLock()
    private var _requests: [(connection: Int, request: AgentLink.Request)] = []
    private var _closed: Set<Int> = []
    private var connections: [LinkConnection] = []
    var accounts: [AccountInfo] = [AccountInfo(name: "default", provider: "claude", status: "ready")]
    /// The events of one send, before ids are filled in; done is added unless the list ends the call itself.
    var reply: @Sendable (String) -> [Event] = { _ in FakeAgentLink.recordedTurn }
    /// A send that never ends: its events, then nothing until the connection goes.
    var holdsTurnOpen = false

    static let recordedTurn: [Event] = {
        let text = (try? String(contentsOf: fixtures.appendingPathComponent("agent-link-haiku-turn.jsonl"), encoding: .utf8)) ?? ""
        return text.split(separator: "\n").compactMap { try? Wire.decode(Event.self, Data($0.utf8)) }
    }()

    /// The recorded turn's words, read from its text events.
    static var recordedWords: String { recordedTurn.compactMap(\.text).joined() }

    init() throws {
        // /tmp, not the per-user temporary folder: a socket's path must fit sockaddr_un's 104 bytes.
        folder = URL(fileURLWithPath: "/tmp").appendingPathComponent("vl-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        server = LinkServer(path: folder.appendingPathComponent("s.sock").path)
        try server.start { [weak self] in self?.serve($0) }
    }

    deinit {
        server.stop()
        connections.forEach { $0.abort() }
        try? FileManager.default.removeItem(at: folder)
    }

    var requests: [(connection: Int, request: AgentLink.Request)] { lock.withLock { _requests } }
    var opens: [AgentLink.Request] { requests.map(\.request).filter { $0.call == .open } }
    var sends: [AgentLink.Request] { requests.map(\.request).filter { $0.call == .send } }
    /// The connections that have ended, by number (the first is 1).
    var closed: Set<Int> { lock.withLock { _closed } }

    private func serve(_ link: LinkConnection) {
        let connection = lock.withLock { connections.append(link); return connections.count }
        Task { [weak self] in
            for await line in link.lines() {
                guard let self, let r = try? Wire.decode(AgentLink.Request.self, Data(line.utf8)) else { continue }
                self.lock.withLock { self._requests.append((connection, r)) }
                for e in self.answer(r, connection: connection) {
                    link.send(String(decoding: try! Wire.line(e).dropLast(), as: UTF8.self))
                }
            }
            self?.lock.withLock { _ = self?._closed.insert(connection) }
        }
    }

    private func answer(_ r: AgentLink.Request, connection: Int) -> [Event] {
        switch r.call {
        case .open: return [Event(id: r.id, event: .opened, sessionId: "s\(connection)"), Event(id: r.id, event: .done)]
        case .accounts: return [Event(id: r.id, event: .accounts, accounts: accounts), Event(id: r.id, event: .done)]
        case .send:
            var events = reply(r.text ?? "").map { e -> Event in
                var e = e
                e.id = r.id
                if e.sessionId != nil { e.sessionId = r.sessionId }
                return e
            }
            if !holdsTurnOpen, events.last?.ends != true { events.append(Event(id: r.id, event: .done, sessionId: r.sessionId)) }
            return events
        default: return [Event(id: r.id, event: .done)]
        }
    }

    /// A model on this fake, its session folders under `root`: Claude Haiku, or `provider`'s `model`.
    func model(_ root: URL, systemPrompt: String = "S", config: URL? = nil, model: String = "claude-haiku-5-5",
               provider: String = "claude") -> AgentLinkModel {
        AgentLinkModel(model: model, provider: provider, systemPrompt: systemPrompt, config: config, socket: socket,
                       sessionsRoot: root, toolServer: URL(fileURLWithPath: "/opt/voice/voice-tools"), keepFolders: true)
    }
}

/// The whole reply to a request, as the conversation would read it, with the call records it was handed.
func heard(_ model: AgentLinkModel, _ messages: [ChatMessage], tools: [ToolSpec] = []) async -> (text: String, records: [ToolCallRecord]) {
    var text = ""
    var records: [ToolCallRecord] = []
    do {
        for try await event in model.reply(to: messages, tools: tools) {
            switch event {
            case .text(let piece): text += piece
            case .toolRecords(let r): records += r
            case .toolCall: Issue.record("an agent-link turn yielded a tool call")
            }
        }
    } catch { Issue.record("the stream threw: \(error)") }
    return (text, records)
}

/// Each test has a minute: one whose reply never comes fails by name instead of holding up the whole run.
@Suite(.timeLimit(.minutes(1))) struct AgentLinkModelTests {
    let box = Sandbox()

    // MARK: The session

    @Test func theSessionIsOpenedBeforeTheFirstReplyWithNoToolsForThePlainConversation() async throws {
        let fake = try FakeAgentLink()
        let model = fake.model(box.root, systemPrompt: "Be brief.")
        await until({ fake.opens.count == 1 })
        let open = try #require(fake.opens.first)
        #expect(open.model == "claude-haiku-5-5")
        #expect(open.provider == "claude")
        #expect(open.system == "Be brief.")
        #expect(open.effort == "low")
        #expect(open.mcpServers == nil)
        #expect(open.allowedTools == nil)
        // Voice's own session folder, so the tool server's files land where Voice reads them.
        let cwd = try #require(open.cwd)
        #expect(URL(fileURLWithPath: cwd).deletingLastPathComponent().standardizedFileURL == box.root.standardizedFileURL)
        #expect(fake.sends.isEmpty)
        _ = model
    }

    @Test func besideAnAppTheSessionGetsOnlyVoicesToolServerAndItsOneTool() async throws {
        let fake = try FakeAgentLink()
        let config = URL(fileURLWithPath: "/Users/r/.config/voice-layer/apps/brindle.toml")
        let model = fake.model(box.root, config: config)
        await until({ fake.opens.count == 1 })
        let open = try #require(fake.opens.first)
        let cwd = try #require(open.cwd)
        #expect(open.mcpServers == ["voice": .object(["command": .string("/opt/voice/voice-tools"),
                                                      "args": .array([.string(config.path), .string(cwd)])])])
        #expect(open.allowedTools == ["mcp__voice__run_app"])
        _ = model
    }

    @Test func aReplyIsTheWordsAgentlinkdSent() async throws {
        let fake = try FakeAgentLink()
        let model = fake.model(box.root)
        let reply = await heard(model, [ChatMessage(.system, "S"), ChatMessage(.user, "What day is it?")])
        #expect(!FakeAgentLink.recordedWords.isEmpty)
        #expect(reply.text == FakeAgentLink.recordedWords)
        #expect(reply.records.isEmpty)
        #expect(fake.sends.map(\.text) == ["What day is it?"])
        #expect(fake.sends.map(\.sessionId) == ["s1"])
    }

    @Test func aMatchingSecondTurnSendsOnlyTheNewestWordsToTheSameSession() async throws {
        let fake = try FakeAgentLink()
        let model = fake.model(box.root)
        _ = await heard(model, [ChatMessage(.system, "S"), ChatMessage(.user, "one")])
        _ = await heard(model, [ChatMessage(.system, "S"), ChatMessage(.user, "one"), ChatMessage(.assistant, "A."),
                                ChatMessage(.user, "two")])
        #expect(fake.opens.count == 1)
        #expect(fake.sends.map(\.text) == ["one", "two"])
        #expect(Set(fake.sends.map(\.sessionId)) == ["s1"])
    }

    @Test func aChangedPromptOpensANewSessionWithTheTranscriptAndClosesTheOld() async throws {
        let fake = try FakeAgentLink()
        let model = fake.model(box.root)
        _ = await heard(model, [ChatMessage(.system, "S"), ChatMessage(.user, "one")])
        _ = await heard(model, [ChatMessage(.system, "Other"), ChatMessage(.user, "one"), ChatMessage(.assistant, "A."),
                                ChatMessage(.user, "two")])
        #expect(fake.opens.map(\.system) == ["S", "Other"])
        #expect(fake.sends.last?.text == "Our conversation so far:\nMe: one\nYou: A.\n\nWhat I say now: two")
        #expect(fake.sends.last?.sessionId == "s2")
        await until({ fake.closed.contains(1) })
        #expect(fake.closed.contains(1))
    }

    @Test func cancellingTheReadingTaskClosesTheSessionAndOpensAReplacement() async throws {
        let fake = try FakeAgentLink()
        fake.reply = { _ in [Event(id: "", event: .text, sessionId: "", text: "Well, ")] }
        fake.holdsTurnOpen = true
        let model = fake.model(box.root)
        let reading = Task {
            for try await _ in model.reply(to: [ChatMessage(.system, "S"), ChatMessage(.user, "long")], tools: []) {
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        _ = try? await reading.value
        await until({ fake.opens.count == 2 && fake.closed.contains(1) })
        #expect(fake.opens.count == 2)
        #expect(fake.closed.contains(1))
        #expect(!fake.closed.contains(2))
    }

    @Test func theConnectionClosesWhenTheModelGoesAway() async throws {
        let fake = try FakeAgentLink()
        var model: AgentLinkModel? = fake.model(box.root)
        await until({ fake.opens.count == 1 })
        model = nil
        await until({ fake.closed.contains(1) })
        #expect(fake.closed.contains(1))
        _ = model
    }

    /// A Codex row opens its session on agentlinkd's Codex provider, with the same tools and
    /// folder as a Claude row's.
    @Test func aCodexModelOpensItsSessionOnCodexWithVoicesToolServer() async throws {
        let fake = try FakeAgentLink()
        let config = URL(fileURLWithPath: "/Users/r/.config/voice-layer/apps/brindle.toml")
        let model = fake.model(box.root, config: config, model: "gpt-6-luna", provider: "codex")
        await until({ fake.opens.count == 1 })
        let open = try #require(fake.opens.first)
        #expect(open.provider == "codex")
        #expect(open.model == "gpt-6-luna")
        #expect(open.account == nil)
        let cwd = try #require(open.cwd)
        #expect(open.mcpServers == ["voice": .object(["command": .string("/opt/voice/voice-tools"),
                                                      "args": .array([.string(config.path), .string(cwd)])])])
        #expect(open.allowedTools == ["mcp__voice__run_app"])
        _ = model
    }

    // MARK: Tool calls

    @Test func besideAnAppATurnYieldsItsCallRecordsFromTheToolServersLog() async throws {
        let fake = try FakeAgentLink()
        let config = URL(fileURLWithPath: "/Users/r/.config/voice-layer/apps/brindle.toml")
        // The tool server writes tools.jsonl in the session folder while the turn runs, as voice-tools does.
        fake.reply = { _ in
            [Event(id: "", event: .toolCall, sessionId: "", name: "mcp__voice__run_app",
                   input: .object(["args": .array([.string("today")])])),
             Event(id: "", event: .text, sessionId: "", text: "You have two meetings.")]
        }
        let model = fake.model(box.root, config: config)
        await until({ fake.opens.count == 1 })
        let folder = URL(fileURLWithPath: try #require(fake.opens.first?.cwd))
        try #"{"turn":"1","tool":"brindle","args":["today"],"outcome":"ran","exit":0}"#.appending("\n")
            .write(to: folder.appendingPathComponent("tools.jsonl"), atomically: true, encoding: .utf8)
        let reply = await heard(model, [ChatMessage(.system, "S"), ChatMessage(.user, "What's on today?")],
                                tools: [ToolSpec(name: HostApp.toolName, description: "", parameters: [:], config: config)])
        #expect(reply.text == "You have two meetings.")
        #expect(reply.records.map(\.tool) == ["brindle"])
        #expect(reply.records.map(\.args) == [["today"]])
        #expect(reply.records.map(\.outcome) == [.ran])
        #expect(reply.records.first?.result?.status == 0)
        // The turn number was written before the words went out, so the tool server counts this turn's calls afresh.
        #expect((try? String(contentsOf: folder.appendingPathComponent("turn"), encoding: .utf8)) == "1")
    }

    // MARK: When it cannot answer

    @Test(arguments: [("limit", "Claude's limit is reached."), ("exited", "That didn't work.")])
    func aCutOffTurnSpeaksOneLineAndGetsAFreshSession(_ reason: String, _ line: String) async throws {
        let fake = try FakeAgentLink()
        fake.reply = { _ in [Event(id: "", event: .text, sessionId: "", text: "Sure. "),
                             Event(id: "", event: .cutOff, sessionId: "", reason: reason)] }
        let model = fake.model(box.root)
        let reply = await heard(model, [ChatMessage(.system, "S"), ChatMessage(.user, "hi")])
        #expect(reply.text == "Sure. " + line)
        await until({ fake.opens.count == 2 })
        #expect(fake.opens.count == 2)
    }

    @Test func aCodexTurnCutOffAtItsLimitSpeaksCodexsLimitLine() async throws {
        let fake = try FakeAgentLink()
        fake.accounts = [AccountInfo(name: "codex", provider: "codex", status: "ready")]
        fake.reply = { _ in [Event(id: "", event: .cutOff, sessionId: "", reason: "limit")] }
        let model = fake.model(box.root, model: "gpt-6-luna", provider: "codex")
        let reply = await heard(model, [ChatMessage(.system, "S"), ChatMessage(.user, "hi")])
        #expect(reply.text == "Codex's limit is reached.")
    }

    @Test func aSignedOutCodexSpeaksItsSetupLine() async throws {
        let fake = try FakeAgentLink()
        fake.accounts = [AccountInfo(name: "default", provider: "claude", status: "ready"),
                         AccountInfo(name: "codex", provider: "codex", status: "signed_out", setup: "Sign in to Codex")]
        fake.reply = { _ in [Event(id: "", event: .error, code: "not_ready", message: "Sign in to Codex")] }
        let model = fake.model(box.root, model: "gpt-6-luna", provider: "codex")
        let reply = await heard(model, [ChatMessage(.system, "S"), ChatMessage(.user, "hi")])
        #expect(reply.text == "Sign in to Codex.")
    }

    @Test func aSignedOutClaudeSpeaksItsSetupLine() async throws {
        let fake = try FakeAgentLink()
        fake.accounts = [AccountInfo(name: "default", provider: "claude", status: "signed_out", setup: "Sign in to Claude Code")]
        fake.reply = { _ in [Event(id: "", event: .error, code: "not_ready", message: "Sign in to Claude Code")] }
        let model = fake.model(box.root)
        let reply = await heard(model, [ChatMessage(.system, "S"), ChatMessage(.user, "hi")])
        #expect(reply.text == "Sign in to Claude Code.")
    }

    @Test func withNoAgentlinkdHeHearsStartAgentLink() async throws {
        let model = AgentLinkModel(model: "claude-haiku-5-5", systemPrompt: "S",
                                   socket: URL(fileURLWithPath: "/tmp/vl-none-\(UUID().uuidString.prefix(8)).sock"),
                                   sessionsRoot: box.root)
        let reply = await heard(model, [ChatMessage(.system, "S"), ChatMessage(.user, "hi")])
        #expect(reply.text == "Start agent-link.")
    }

    // MARK: Status and rows

    @Test func theStatusComesFromTheDefaultClaudeAccount() async throws {
        let fake = try FakeAgentLink()
        #expect(await AgentLinkService.status(socket: fake.socket) == .ready)
        fake.accounts = [AccountInfo(name: "default", provider: "claude", status: "too_old", setup: "Update Claude Code"),
                         AccountInfo(name: "work", provider: "claude", status: "ready")]
        #expect(await AgentLinkService.status(socket: fake.socket) == .notReady("Update Claude Code"))
        #expect(await AgentLinkService.status(socket: URL(fileURLWithPath: "/tmp/vl-none.sock")) == .notRunning)
    }

    /// A Codex row's status is Codex's own sign-in's, the account agentlinkd names codex, whatever Claude's is.
    @Test func theCodexStatusComesFromCodexsOwnAccount() async throws {
        let fake = try FakeAgentLink()
        #expect(await AgentLinkService.status(socket: fake.socket, provider: "codex") == .notReady("Connect Codex in agent-link"))
        fake.accounts = [AccountInfo(name: "default", provider: "claude", status: "signed_out", setup: "Sign in to Claude Code"),
                         AccountInfo(name: "codex", provider: "codex", status: "ready")]
        #expect(await AgentLinkService.status(socket: fake.socket, provider: "codex") == .ready)
        fake.accounts = [AccountInfo(name: "default", provider: "claude", status: "ready"),
                         AccountInfo(name: "work", provider: "codex", status: "ready"),
                         AccountInfo(name: "codex", provider: "codex", status: "not_plan",
                                     setup: "Sign in to Codex with ChatGPT and use OpenAI's own servers")]
        #expect(await AgentLinkService.status(socket: fake.socket, provider: "codex")
                == .notReady("Sign in to Codex with ChatGPT and use OpenAI's own servers"))
    }

    @Test func eachStatusHasItsPickerLineAndItsSpokenLine() {
        #expect(AgentLinkStatus.notRunning.setupLine == "Start agent-link")
        #expect(AgentLinkStatus.notRunning.spoken == "Start agent-link.")
        #expect(AgentLinkStatus.notReady("Sign in to Claude Code").spoken == "Sign in to Claude Code.")
        #expect(AgentLinkStatus.ready.setupLine == nil)
    }

    @Test func theBundledAgentLinkRowsRunTheirClaudeModelThroughAgentLink() throws {
        let file = try ModelsFile.load(repoRoot.appendingPathComponent("experiments/models.json"))
        for id in ["claude-opus-5-5", "claude-haiku-5-5"] {
            let row = try #require(file.model("agent-link/" + id))
            #expect(row.isAgentLink)
            #expect(row.agentLinkModel == id)
            #expect(RowText.facts(row).hasSuffix("Your Claude plan"))
            // The Claude Code row of the same model stays, as the fallback.
            #expect(file.model(id)?.isClaudeCode == true)
        }
    }

    @Test func theBundledCodexRowsRunTheirModelOnCodexThroughAgentLink() throws {
        let file = try ModelsFile.load(repoRoot.appendingPathComponent("experiments/models.json"))
        for id in ["gpt-6.3-astra", "gpt-6-luna"] {
            let row = try #require(file.model("agent-link/codex/" + id))
            #expect(row.isAgentLink)
            #expect(row.agentLinkProvider == "codex")
            #expect(row.agentLinkModel == id)
            #expect(!row.isClaudePlan)
            #expect(RowText.facts(row).hasSuffix("Your ChatGPT plan"))
        }
        #expect(file.model("agent-link/claude-opus-5-5")?.agentLinkProvider == "claude")
    }

    @Test func anAgentLinkRowNeedsSetupWhileAgentlinkdIsNotRunning() async throws {
        let file = try ModelsFile.load(repoRoot.appendingPathComponent("experiments/models.json"))
        let row = try #require(file.model("agent-link/claude-haiku-5-5"))
        let probe = Probe(hasKey: { _ in false }, claudeStatus: { .ready }, agentLinkStatus: { _ in .notRunning })
        #expect(await probe.state(of: row) == .needsSetup("Start agent-link"))
        let ready = Probe(hasKey: { _ in false }, claudeStatus: { .notFound }, agentLinkStatus: { _ in .ready })
        #expect(await ready.state(of: row) == .ready)
    }

    /// The probe asks agent-link about the row's own provider, so a Codex row says what Codex needs.
    @Test func aCodexRowNeedsWhatCodexNeeds() async throws {
        let file = try ModelsFile.load(repoRoot.appendingPathComponent("experiments/models.json"))
        let codex = try #require(file.model("agent-link/codex/gpt-6-luna"))
        let claude = try #require(file.model("agent-link/claude-haiku-5-5"))
        let probe = Probe(hasKey: { _ in false }, claudeStatus: { .ready },
                          agentLinkStatus: { $0 == "codex" ? .notReady("Sign in to Codex") : .ready })
        #expect(await probe.state(of: codex) == .needsSetup("Sign in to Codex"))
        #expect(await probe.state(of: claude) == .ready)
    }
}
