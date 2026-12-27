import Foundation
import Testing
@testable import VoiceCore

let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")
let fakeClaude = fixtures.appendingPathComponent("fake-claude").path

/// What the fake claude logged: its launches and the lines it was sent, in order.
struct FakeLog {
    struct Entry { let event: String; let session: String; let pid: Int32; let fields: [String: Any] }
    let entries: [Entry]

    init(_ root: URL) {
        let text = (try? String(contentsOf: root.appendingPathComponent("log.jsonl"), encoding: .utf8)) ?? ""
        entries = text.split(separator: "\n").compactMap { line in
            guard let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { return nil }
            return Entry(event: o["event"] as? String ?? "", session: o["session"] as? String ?? "",
                         pid: Int32(o["pid"] as? Int ?? 0), fields: o)
        }
    }

    var launches: [Entry] { entries.filter { $0.event == "launch" } }
    var inputs: [Entry] { entries.filter { $0.event == "input" } }
    func sent(to session: String) -> [String] {
        inputs.filter { $0.session == session }.map { $0.fields["content"] as? String ?? "" }
    }

    /// One line per entry (its event, session, and an input's turn and first words), for a failing check's message:
    /// it shows which session each turn went to and what was launched or ended around it.
    var timeline: String {
        entries.map { e in
            var line = "\(e.event) \(e.session.prefix(8))"
            if let turn = e.fields["turn"] as? String { line += " turn \(turn)" }
            if let content = e.fields["content"] as? String { line += " " + String(content.prefix(40)).debugDescription }
            return line
        }.joined(separator: "\n")
    }
}

/// A sessions root of its own per test, removed afterwards; the fake claude writes its log there.
final class Sandbox {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("voice-claude-\(UUID().uuidString)")
    init() { try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: root) }
    var log: FakeLog { FakeLog(root) }

    func model(systemPrompt: String = "S") -> ClaudeCodeModel {
        ClaudeCodeModel(model: "claude-haiku-5-5", systemPrompt: systemPrompt, claude: fakeClaude, sessionsRoot: root,
                        toolServer: URL(fileURLWithPath: "/opt/voice/voice-tools"), keepFolders: true)
    }
}

/// The whole reply to a request, as the conversation would read it.
func words(_ model: ClaudeCodeModel, _ messages: [ChatMessage], tools: [ToolSpec] = []) async -> String {
    var text = ""
    do {
        for try await event in model.reply(to: messages, tools: tools) {
            guard case .text(let piece) = event else { Issue.record("a Claude turn yielded a tool call"); continue }
            text += piece
        }
    } catch { Issue.record("the stream threw: \(error)") }
    return text
}

func alive(_ pid: Int32) -> Bool { kill(pid, 0) == 0 }

@Suite struct ClaudeCodeModelTests {
    // MARK: Recorded streams

    /// The text of a recorded stream's whole assistant messages.
    func assistantText(_ lines: [String]) -> String {
        lines.compactMap { line -> String? in
            guard let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  o["type"] as? String == "assistant", let message = o["message"] as? [String: Any],
                  let content = message["content"] as? [[String: Any]] else { return nil }
            return content.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined()
        }.joined()
    }

    @Test(arguments: ["claude-resident-opus-fact", "claude-perturn-opus-thinking", "claude-haiku-tool-turn"])
    func aRecordedStreamYieldsItsWordsAndNothingElse(_ name: String) throws {
        let lines = try String(contentsOf: fixtures.appendingPathComponent(name + ".jsonl"), encoding: .utf8)
            .split(separator: "\n").map(String.init)
        var text = ""
        var results = 0
        for line in lines {
            switch ClaudeCodeModel.read(line) {
            case .text(let piece): text += piece
            case .result(let error):
                results += 1
                #expect(error == nil)
            case .limited: Issue.record("a recorded turn was not limited")
            case .other: break
            }
        }
        #expect(!text.isEmpty)
        #expect(text == assistantText(lines))
        #expect(results == 1)
    }

    @Test func thinkingToolUseAndToolResultLinesYieldNothing() throws {
        let thinking = try String(contentsOf: fixtures.appendingPathComponent("claude-perturn-opus-thinking.jsonl"), encoding: .utf8)
        let tool = try String(contentsOf: fixtures.appendingPathComponent("claude-haiku-tool-turn.jsonl"), encoding: .utf8)
        let quiet = (thinking + tool).split(separator: "\n").map(String.init).filter {
            $0.contains("thinking_delta") || $0.contains("signature_delta") || $0.contains("input_json_delta")
                || $0.contains("\"tool_use\"") || $0.contains("\"tool_result\"")
        }
        #expect(quiet.contains { $0.contains("thinking_delta") })
        #expect(quiet.contains { $0.contains("\"tool_use\"") })
        #expect(quiet.contains { $0.contains("\"tool_result\"") })
        for line in quiet { #expect(ClaudeCodeModel.read(line) == .other) }
    }

    // MARK: Transcript

    @Test func theTranscriptIsTheStudysFormat() {
        let messages = [ChatMessage(.system, "S"), ChatMessage(.user, "Name a cat."), ChatMessage(.assistant, "Midnight."),
                        ChatMessage(.user, "He stopped this one."), ChatMessage(.user, "Why that one?")]
        // Memory joins two things he said in a row; here they are apart, to show a turn with no reply.
        #expect(ClaudeCodeModel.Request(messages, tools: []).transcript
            == "Our conversation so far:\nMe: Name a cat.\nYou: Midnight.\nMe: He stopped this one.\n\nWhat I say now: Why that one?")
        #expect(ClaudeCodeModel.Request([ChatMessage(.system, "S"), ChatMessage(.user, "Hello.")], tools: []).transcript == "Hello.")
    }

    // MARK: History

    @Test func theProcessRunsBeforeTheFirstReply() async {
        let box = Sandbox()
        let model = box.model()
        await until({ box.log.launches.count == 1 })
        #expect(box.log.launches.count == 1)
        #expect(box.log.inputs.isEmpty)
        _ = model
    }

    @Test func tenTurnsPastTheWindowWithOneInterruptionUseTwoProcessesAndOneTranscript() async {
        let box = Sandbox()
        let model = box.model()
        var memory = Memory(limit: 6)
        for n in 1...10 {
            let said = n == 5 ? "turn 5 SLOW" : "turn \(n)"
            let messages = memory.messages(system: "S", newTurn: said)
            if n == 5 {
                // He talks over the reply: the task reading the stream is cancelled after its first words.
                let reading = Task {
                    for try await _ in model.reply(to: messages, tools: []) { withUnsafeCurrentTask { $0?.cancel() } }
                }
                _ = try? await reading.value
                memory.add(.init(said: said, reply: "Reply to: …"))
            } else {
                let reply = await words(model, messages)
                // The fake answers with the last line it was sent: the transcript's, on the replacement's first turn.
                #expect(reply == (n == 6 ? "Reply to: What I say now: turn 6." : "Reply to: \(said)."))
                memory.add(.init(said: said, reply: reply))
            }
        }
        await until({ box.log.launches.count == 2 })
        let log = box.log
        #expect(log.launches.count == 2)
        let (first, second) = (log.launches[0].session, log.launches[1].session)
        // Every matching turn sends only the newest words.
        #expect(log.sent(to: first) == ["turn 1", "turn 2", "turn 3", "turn 4", "turn 5 SLOW"])
        let replacement = log.sent(to: second)
        #expect(replacement.count == 5)
        // The transcript goes in once, to the replacement.
        #expect(replacement.first == "Our conversation so far:\n"
            + (1...4).map { "Me: turn \($0)\nYou: Reply to: turn \($0).\n" }.joined()
            + "Me: turn 5 SLOW\nYou: Reply to: …\n\nWhat I say now: turn 6")
        #expect(Array(replacement.dropFirst()) == ["turn 7", "turn 8", "turn 9", "turn 10"])
        #expect(log.inputs.filter { ($0.fields["content"] as? String ?? "").hasPrefix("Our conversation so far:") }.count == 1)
    }

    /// Two turns; the second differs from what the session was sent in the way `change` makes.
    func secondTurn(_ change: (inout [ChatMessage], inout [ToolSpec]) -> Void) async -> FakeLog {
        let box = Sandbox()
        let model = box.model()
        _ = await words(model, [ChatMessage(.system, "S"), ChatMessage(.user, "one")])
        var messages = [ChatMessage(.system, "S"), ChatMessage(.user, "one"), ChatMessage(.assistant, "Reply to: one."),
                        ChatMessage(.user, "two")]
        var tools: [ToolSpec] = []
        change(&messages, &tools)
        _ = await words(model, messages, tools: tools)
        return box.log
    }

    @Test func aMatchingSecondTurnStaysInTheSession() async {
        let log = await secondTurn { _, _ in }
        #expect(log.launches.count == 1)
        #expect(log.inputs.map { $0.fields["content"] as? String } == ["one", "two"])
    }

    @Test func aChangedSystemPromptStartsANewSession() async {
        let log = await secondTurn { messages, _ in messages[0] = ChatMessage(.system, "Another prompt") }
        #expect(log.launches.count == 2)
        #expect(log.sent(to: log.launches[1].session) == ["Our conversation so far:\nMe: one\nYou: Reply to: one.\n\nWhat I say now: two"])
        let argv = log.launches[1].fields["argv"] as? [String] ?? []
        #expect(argv.firstIndex(of: "--system-prompt").map { argv[$0 + 1] } == "Another prompt")
    }

    @Test func aChangedEarlierUserMessageStartsANewSession() async {
        let log = await secondTurn { messages, _ in messages[1] = ChatMessage(.user, "one, edited") }
        #expect(log.launches.count == 2)
        #expect(log.sent(to: log.launches[1].session).first?.hasPrefix("Our conversation so far:\nMe: one, edited\n") == true)
    }

    @Test func aFreshConversationStartsANewSession() async {
        let log = await secondTurn { messages, _ in messages = [ChatMessage(.system, "S"), ChatMessage(.user, "two")] }
        #expect(log.launches.count == 2)
        #expect(log.sent(to: log.launches[1].session) == ["two"])
    }

    // MARK: Launch

    func value(after flag: String, in argv: [String]) -> String? {
        argv.firstIndex(of: flag).flatMap { $0 + 1 < argv.count ? argv[$0 + 1] : nil }
    }

    @Test func withNoAppClaudeCodeGetsNoToolsAndNoServer() async {
        let box = Sandbox()
        _ = await words(box.model(), [ChatMessage(.system, "S"), ChatMessage(.user, "one")])
        let launch = box.log.launches[0]
        let argv = launch.fields["argv"] as? [String] ?? []
        #expect(argv == ClaudeCodeModel.arguments(model: "claude-haiku-5-5", systemPrompt: "S", config: nil,
                                                 sessionFolder: box.root.appendingPathComponent(launch.session),
                                                 toolServer: URL(fileURLWithPath: "/opt/voice/voice-tools")))
        #expect(value(after: "--tools", in: argv) == "")
        #expect(value(after: "--setting-sources", in: argv) == "")
        #expect(value(after: "--model", in: argv) == "claude-haiku-5-5")
        #expect(argv.contains("--strict-mcp-config"))
        #expect(!argv.contains("--mcp-config"))
        #expect(!argv.contains("--allowedTools"))
        #expect(!argv.contains("--bare"))
        #expect(launch.fields["has_api_key"] as? Bool == false)
        #expect(launch.fields["max_thinking"] as? String == "0")
        // The working folder is the session's own, and empty: no turn file with no app.
        #expect(launch.fields["turn_file"] as? Bool == false)
        #expect(box.log.inputs[0].fields["turn"] is NSNull)
    }

    @Test func besideAnAppClaudeCodeGetsOnlyVoicesToolServerAndItsOneTool() async throws {
        let config = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../samples/date/voice-layer.json").standardizedFileURL
        let app = try HostApp.load(config)
        let box = Sandbox()
        let model = box.model()
        // The session started for the plain conversation is up before he speaks beside the app.
        await until({ box.log.launches.count == 1 })
        let prompt = app.systemPrompt("S")
        _ = await words(model, [ChatMessage(.system, prompt), ChatMessage(.user, "What day is it?")], tools: [app.tool])
        _ = await words(model, [ChatMessage(.system, prompt), ChatMessage(.user, "What day is it?"),
                                ChatMessage(.assistant, "Wednesday."), ChatMessage(.user, "And tomorrow?")], tools: [app.tool])
        let log = box.log
        // It is replaced by one beside the app, which serves both turns.
        #expect(log.launches.count == 2)
        let launch = try #require(log.launches.last)
        let argv = launch.fields["argv"] as? [String] ?? []
        #expect(value(after: "--tools", in: argv) == "")
        #expect(value(after: "--setting-sources", in: argv) == "")
        #expect(argv.contains("--strict-mcp-config"))
        #expect(!argv.contains("--bare"))
        #expect(value(after: "--system-prompt", in: argv) == prompt)
        let servers = try #require(value(after: "--mcp-config", in: argv))
        let parsed = try JSONSerialization.jsonObject(with: Data(servers.utf8)) as? NSDictionary
        let session = box.root.appendingPathComponent(launch.session).path
        #expect(parsed == ["mcpServers": ["voice": ["command": "/opt/voice/voice-tools", "args": [config.path, session]]]] as NSDictionary)
        // The one allowed tool is the last argument: nothing else is allowed.
        #expect(Array(argv.suffix(2)) == ["--allowedTools", "mcp__voice__run_app"])
        #expect(argv.filter { $0 == "--allowedTools" || $0 == "--mcp-config" }.count == 2)
        #expect(launch.fields["has_api_key"] as? Bool == false)
        // The turn's number is written before each thing he says.
        #expect(log.inputs.filter { $0.session == launch.session }.map { $0.fields["turn"] as? String } == ["1", "2"])
    }

    @Test func theEnvironmentCarriesNoAPIKey() {
        let env = ClaudeCodeModel.environment(from: ["ANTHROPIC_API_KEY": "sk-x", "HOME": "/h", "PATH": "/bin"], path: "/opt/bin:/bin")
        #expect(env == ["HOME": "/h", "PATH": "/opt/bin:/bin", "MAX_THINKING_TOKENS": "0"])
    }

    // MARK: Cancel

    @Test func cancellingTheReadingTaskStopsClaudeCodeAndStartsAReplacement() async {
        let box = Sandbox()
        let model = box.model()
        let reading = Task {
            for try await _ in model.reply(to: [ChatMessage(.system, "S"), ChatMessage(.user, "SLOW")], tools: []) {
                // The first words arrived: the process is alive, mid-reply.
                let pid = box.log.launches[0].pid
                #expect(alive(pid))
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        _ = try? await reading.value
        let pid = box.log.launches[0].pid
        await until({ !alive(pid) })
        #expect(!alive(pid))
        // It was stopped, not left to reach the end of its input after its 60 s wait.
        #expect(!box.log.entries.contains { $0.event == "ended" && $0.pid == pid })
        await until({ box.log.launches.count == 2 })
        #expect(box.log.launches.count == 2)
        #expect(alive(box.log.launches[1].pid))
        // The next turn, which no longer matches the stopped session, goes to the replacement.
        let reply = await words(model, [ChatMessage(.system, "S"), ChatMessage(.user, "SLOW"), ChatMessage(.user, "again")])
        #expect(reply == "Reply to: What I say now: again.")
        #expect(box.log.launches.count == 2)
    }

    @Test func theProcessStopsWhenTheModelGoesAway() async {
        let box = Sandbox()
        var model: ClaudeCodeModel? = box.model()
        _ = await words(model!, [ChatMessage(.system, "S"), ChatMessage(.user, "one")])
        let pid = box.log.launches[0].pid
        #expect(alive(pid))
        model = nil
        await until({ !alive(pid) })
        #expect(!alive(pid))
    }

    // MARK: Status

    @Test func eachStatusHasItsPickerLineAndItsSpokenLine() {
        let table: [(ClaudeCodeStatus, String?, String?)] = [
            (.notFound, "Install Claude Code", "Install Claude Code."),
            (.tooOld, "Update Claude Code", "Update Claude Code."),
            (.signedOut, "Sign in to Claude Code", "Sign in to Claude Code."),
            (.ready, nil, nil),
        ]
        #expect(table.map(\.0) == ClaudeCodeStatus.allCases)
        for (status, picker, spoken) in table {
            #expect(status.setupLine == picker)
            #expect(status.spoken == spoken)
            // A turn that could not answer speaks the status line when Claude Code is not ready.
            if let spoken { #expect(ClaudeCodeModel.spokenFailure(status: status, limited: true, error: "limit") == spoken) }
        }
        #expect(ClaudeCodeModel.spokenFailure(status: .ready, limited: true, error: nil) == "Claude's limit is reached.")
        #expect(ClaudeCodeModel.spokenFailure(status: .ready, limited: false, error: "You've hit your limit") == "Claude's limit is reached.")
        #expect(ClaudeCodeModel.spokenFailure(status: .ready, limited: false, error: "error_during_execution") == "That didn't work.")
        #expect(ClaudeCodeModel.spokenFailure(status: .ready, limited: false, error: nil) == "That didn't work.")
    }

    @Test func theStatusComesFromTheVersionAndTheSignIn() async {
        func status(version: String?, auth: (Int32, String)?) async -> ClaudeCodeStatus {
            await ClaudeCode.status(claude: "/x/claude") { _, arguments in
                if arguments == ["--version"] { return version.map { (0, $0) } }
                return auth.map { ($0.0, $0.1) }
            }
        }
        #expect(await ClaudeCode.status(claude: nil) { _, _ in (0, "") } == .notFound)
        #expect(await status(version: nil, auth: (0, "{\"loggedIn\": true}")) == .notFound)
        #expect(await status(version: "2.1.321 (Claude Code)", auth: (0, "{\"loggedIn\": true}")) == .tooOld)
        #expect(await status(version: "2.0.400 (Claude Code)", auth: (0, "{\"loggedIn\": true}")) == .tooOld)
        #expect(await status(version: "2.1.322 (Claude Code)", auth: (0, "{\"loggedIn\": false}")) == .signedOut)
        #expect(await status(version: "2.1.322 (Claude Code)", auth: (1, "")) == .signedOut)
        #expect(await status(version: "2.1.322 (Claude Code)", auth: nil) == .signedOut)
        #expect(await status(version: "2.1.322 (Claude Code)", auth: (0, "{\n  \"loggedIn\": true\n}")) == .ready)
        #expect(await status(version: "3.0.0 (Claude Code)", auth: (0, "{\"loggedIn\": true}")) == .ready)
    }

    @Test(arguments: [("LIMIT", "Reply to: LIMIT.Claude's limit is reached."), ("BROKEN", "Reply to: BROKEN.That didn't work."),
                      ("DIE", "Reply to: That didn't work.")])
    func aTurnThatCouldNotAnswerSpeaksOneLineAndGetsAFreshSession(_ said: String, _ heard: String) async {
        let box = Sandbox()
        let model = box.model()
        #expect(await words(model, [ChatMessage(.system, "S"), ChatMessage(.user, said)]) == heard)
        await until({ box.log.launches.count == 2 })
        #expect(box.log.launches.count == 2)
    }

    /// Claude Code closing its input and staying alive costs that turn alone: he hears the failure line, and the
    /// next turn is answered. Broken, the write ends the test process with SIGPIPE, or the turn waits for good.
    @Test(.timeLimit(.minutes(1))) func aTurnSentToAClosedInputSpeaksTheFailureLineAndTheNextIsAnswered() async {
        let box = Sandbox()
        let model = box.model()
        var messages = [ChatMessage(.system, "S"), ChatMessage(.user, "DEAF")]
        #expect(await words(model, messages) == "Reply to: DEAF.")
        await until({ box.log.entries.contains { $0.event == "deaf" } })
        messages += [ChatMessage(.assistant, "Reply to: DEAF."), ChatMessage(.user, "two")]
        #expect(await words(model, messages) == "That didn't work.")
        messages += [ChatMessage(.assistant, "That didn't work."), ChatMessage(.user, "three")]
        #expect(await words(model, messages) == "Reply to: What I say now: three.")
        // The turn it could not take reached no Claude Code, and the deaf one is gone.
        #expect(box.log.inputs.map { ($0.fields["content"] as? String ?? "").split(separator: "\n").last } == ["DEAF", "What I say now: three"])
        let deaf = box.log.launches[0].pid
        await until({ !alive(deaf) })
        #expect(!alive(deaf))
    }

    @Test func withNoClaudeCodeHeHearsInstallClaudeCode() async {
        let box = Sandbox()
        let model = ClaudeCodeModel(model: "claude-haiku-5-5", systemPrompt: "S", claude: box.root.appendingPathComponent("no-claude").path,
                                    sessionsRoot: box.root)
        #expect(await words(model, [ChatMessage(.system, "S"), ChatMessage(.user, "Hello.")]) == "Install Claude Code.")
    }

    // MARK: Rows

    @Test func theBundledFileHoldsTheTwoClaudeRows() throws {
        let file = try ModelsFile.load(repoRoot.appendingPathComponent("experiments/models.json"))
        let box = Sandbox()
        for id in ["claude-opus-5-5", "claude-haiku-5-5"] {
            let row = try #require(file.model(id))
            #expect(row.runtime == "claude-code")
            #expect(row.isClaudeCode && row.isHosted && row.key == nil && row.baseURL == nil)
            let model = ModelFactory.make(row, claude: fakeClaude, claudeDir: box.root)
            #expect((model as? ClaudeCodeModel)?.model == id)
        }
        #expect(file.defaultModel == "mlx-community/gemma-4-e2b-it-4bit")
    }
}
