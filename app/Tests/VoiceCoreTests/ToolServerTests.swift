import Foundation
import Testing
@testable import VoiceCore

/// voice-tools run as Claude Code (or Codex) runs it: a process, spoken to in MCP messages over its stdin and stdout.
/// `make test` builds the program first.
final class ToolServer {
    static let program = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../.build/debug/voice-tools").standardizedFileURL
    static let sample = repoRoot.appendingPathComponent("app/samples/date/voice-layer.json")

    let process = Process()
    let session = FileManager.default.temporaryDirectory.appendingPathComponent("voice-tools-\(UUID().uuidString)")
    /// The sample, copied beside the session as apps/ holds a config, with the working folder its instance makes.
    let config: URL
    private let toServer = Pipe()
    private let fromServer = Pipe()
    private var buffer = Data()
    private var nextID = 0
    /// Every message the server sent, in order.
    private(set) var received: [[String: Any]] = []
    /// The server's answer to initialize.
    private(set) var initialized: [String: Any] = [:]

    /// The capabilities codex-cli 0.177.4's MCP client sends in initialize, as read from its stdin to voice-tools
    /// through agent-link (Dec 22). Its experimental entry holds an object, which the MCP Swift SDK before 1.0.0
    /// could not read, so Codex saw no tool.
    static let codexCapabilities: [String: Any] = [
        "experimental": ["codex/auth-change": [String: Any]()],
        "extensions": ["codex/connection-lease": [String: Any]()],
        "elicitation": ["form": [String: Any](), "url": [String: Any]()],
    ]
    static let codexClient: [String: Any] = ["name": "codex-mcp-client", "title": "Codex", "version": "0.177.4"]

    /// `codex` opens as Codex does: server/discover first, then initialize with Codex's own capabilities.
    init(sample: URL = ToolServer.sample, codex: Bool = false) throws {
        try FileManager.default.createDirectory(at: session, withIntermediateDirectories: true)
        config = session.appendingPathComponent("apps/com.apple.TextEdit.json")
        try FileManager.default.createDirectory(at: HostApp.workFolder(of: config), withIntermediateDirectories: true)
        // As committed, with $SAMPLES made the samples folder (the list sample names its script by it).
        try String(contentsOf: sample, encoding: .utf8).replacingOccurrences(of: "$SAMPLES", with: samplesFolder.path)
            .write(to: config, atomically: true, encoding: .utf8)
        process.executableURL = Self.program
        process.arguments = [config.path, session.path]
        process.standardInput = toServer
        process.standardOutput = fromServer
        process.standardError = FileHandle.nullDevice
        try process.run()
        if codex {
            _ = try request("server/discover", ["_meta": [
                "io.modelcontextprotocol/protocolVersion": "2026-07-28",
                "io.modelcontextprotocol/clientInfo": Self.codexClient,
                "io.modelcontextprotocol/clientCapabilities": Self.codexCapabilities]])
        }
        let capabilities: [String: Any] = codex ? Self.codexCapabilities : [:]
        let client: [String: Any] = codex ? Self.codexClient : ["name": "test", "version": "1"]
        initialized = try request("initialize", ["protocolVersion": "2025-06-18", "capabilities": capabilities,
                                                 "clientInfo": client])
        try send(["jsonrpc": "2.0", "method": "notifications/initialized"])
    }

    deinit {
        if process.isRunning { process.terminate() }
        try? FileManager.default.removeItem(at: session)
    }

    private func send(_ message: [String: Any]) throws {
        try toServer.fileHandleForWriting.write(contentsOf: JSONSerialization.data(withJSONObject: message) + Data("\n".utf8))
    }

    /// Sends a request and returns its response, keeping anything else the server says meanwhile.
    func request(_ method: String, _ params: [String: Any]? = nil) throws -> [String: Any] {
        nextID += 1
        var message: [String: Any] = ["jsonrpc": "2.0", "id": nextID, "method": method]
        if let params { message["params"] = params }
        try send(message)
        while true {
            while let end = buffer.firstIndex(of: 0x0A) {
                let line = buffer[buffer.startIndex..<end]
                buffer = buffer[buffer.index(after: end)...]
                guard let o = try JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
                received.append(o)
                if o["id"] as? Int == nextID, o["method"] == nil { return o }
            }
            let more = fromServer.fileHandleForReading.availableData
            guard !more.isEmpty else { throw ModelError("voice-tools closed its output") }
            buffer.append(more)
        }
    }

    /// Calls run_app and returns the text Claude would read.
    func call(_ arguments: [String: Any]) throws -> String {
        let response = try request("tools/call", ["name": HostApp.toolName, "arguments": arguments])
        let result = try #require(response["result"] as? [String: Any])
        // MCP leaves isError out when it is false, as the SDK has sent it since 1.0.0.
        #expect(result["isError"] as? Bool ?? false == false)
        let content = result["content"] as? [[String: Any]] ?? []
        #expect(content.count == 1)
        #expect(content.first?["type"] as? String == "text")
        return content.first?["text"] as? String ?? ""
    }

    func startTurn(_ number: Int) throws {
        try Data(String(number).utf8).write(to: session.appendingPathComponent("turn"))
    }

    var log: [[String: Any]] {
        let text = (try? String(contentsOf: session.appendingPathComponent("tools.jsonl"), encoding: .utf8)) ?? ""
        return text.split(separator: "\n").compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    }

    func closeInput() { try? toServer.fileHandleForWriting.close() }
}

@Suite struct ToolServerTests {
    @Test func itOffersExactlyTheAppsOneToolAsEveryModelSeesIt() throws {
        let server = try ToolServer()
        let app = try HostApp.load(ToolServer.sample)
        let tools = (try server.request("tools/list")["result"] as? [String: Any])?["tools"] as? [[String: Any]] ?? []
        #expect(tools.count == 1)
        #expect(tools.first?["name"] as? String == "run_app")
        #expect(tools.first?["description"] as? String == app.tool.description)
        let expected = try JSONSerialization.jsonObject(with: JSONSerialization.data(withJSONObject: app.tool.parameters)) as? NSDictionary
        #expect(tools.first?["inputSchema"] as? NSDictionary == expected)
    }

    /// Codex rows through agent-link: Codex's MCP client must get the same one tool, and its call must run.
    @Test func codexsHandshakeGetsTheSameOneToolAndItsCallRuns() throws {
        let server = try ToolServer(codex: true)
        #expect(server.initialized["error"] == nil)
        #expect(server.initialized["result"] != nil)
        let tools = (try server.request("tools/list")["result"] as? [String: Any])?["tools"] as? [[String: Any]] ?? []
        #expect(tools.map { $0["name"] as? String } == ["run_app"])
        try server.startTurn(1)
        #expect(try server.call(["args": ["+%Y"]]).contains(String(Calendar.current.component(.year, from: Date()))))
        #expect(server.log.map { $0["outcome"] as? String } == ["ran"])
    }

    @Test func aCallIsAnsweredByTheSharedRuleAndLogged() async throws {
        let server = try ToolServer()
        let app = try HostApp.load(server.config)
        try server.startTurn(1)
        let call = ToolCall(id: "", name: HostApp.toolName, arguments: #"{"args":["+%A"]}"#)
        #expect(try server.call(["args": ["+%A"]]) == (await AppToolTurn(app).answer(call)).text)
        // A one-string command line is split as the rule splits it, and bad arguments are turned away unrun.
        #expect(try server.call(["args": ["-u +%Y"]]).hasPrefix("exit status: 0\nstdout:\n20"))
        #expect(try server.call(["args": "+%A"]) == "not run: call run_app with {\"args\": [strings]}")
        let log = server.log
        #expect(log.count == 3)
        #expect(log.map { $0["turn"] as? String } == ["1", "1", "1"])
        #expect(log.map { $0["outcome"] as? String } == ["ran", "ran", nil])
        #expect(log.map { $0["tool"] as? String } == ["date", "date", nil])
        #expect(log[2]["tool"] is NSNull)
        #expect(log[0]["args"] as? [String] == ["+%A"])
        #expect(log[1]["args"] as? [String] == ["-u", "+%Y"])
        #expect(log[0]["exit"] as? Int == 0)
        #expect(log[2]["args"] is NSNull)
        #expect((log[0]["end"] as? Double ?? 0) >= (log[0]["start"] as? Double ?? 1))
    }

    @Test func theFourthCallOfATurnIsLimitedAndANewTurnStartsTheCountAfresh() throws {
        let server = try ToolServer()
        try server.startTurn(1)
        for _ in 1...3 { #expect(try server.call(["args": ["+%A"]]).hasPrefix("exit status: 0")) }
        #expect(try server.call(["args": ["+%A"]]) == "limit reached: answer now")
        #expect(try server.call(["args": ["+%A"]]) == "limit reached: answer now")
        try server.startTurn(2)
        #expect(try server.call(["args": ["+%A"]]).hasPrefix("exit status: 0"))
        let log = server.log
        #expect(log.count == 6)
        #expect(log.map { $0["outcome"] as? String } == ["ran", "ran", "ran", "limited", "limited", "ran"])
        #expect(log.map { $0["turn"] as? String } == ["1", "1", "1", "1", "1", "2"])
    }

    @Test func noCallEverAsksAnything() throws {
        let server = try ToolServer()
        try server.startTurn(1)
        for arguments in [["args": ["+%A"]], ["args": ["-j", "bad"]], ["args": 3], [:]] as [[String: Any]] {
            _ = try server.call(arguments)
        }
        // Everything the server sent answers a request (initialize and the four calls): it never asks the client
        // for anything (no question to him, no permission, no sampling).
        #expect(server.received.count == 5)
        #expect(server.received.allSatisfy { $0["method"] == nil && $0["result"] != nil })
    }

    @Test func itEndsWhenClaudeCodeGoesAway() async throws {
        let server = try ToolServer()
        #expect(server.process.isRunning)
        server.closeInput()
        await until({ !server.process.isRunning })
        #expect(!server.process.isRunning)
    }

    @Test func withSeveralToolsItStillOffersOneRunAppThatNamesThem() throws {
        let clock = repoRoot.appendingPathComponent("app/samples/clock/voice-layer.json")
        let server = try ToolServer(sample: clock)
        let tools = (try server.request("tools/list")["result"] as? [String: Any])?["tools"] as? [[String: Any]] ?? []
        #expect(tools.count == 1)
        #expect(tools.first?["name"] as? String == "run_app")
        let schema = tools.first?["inputSchema"] as? [String: Any]
        let tool = (schema?["properties"] as? [String: Any])?["tool"] as? [String: Any]
        #expect(tool?["enum"] as? [String] == ["date", "cal"])
        #expect(schema?["required"] as? [String] == ["tool", "args"])
        try server.startTurn(1)
        let month = DateFormatter()
        month.locale = Locale(identifier: "en_US_POSIX")
        month.dateFormat = "LLLL"
        #expect(try server.call(["tool": "cal", "args": [String]()]).contains(month.string(from: Date())))
        #expect(try server.call(["args": ["+%A"]]) == "not run: call run_app with {\"tool\": one of date, cal, \"args\": [strings]}")
        let log = server.log
        #expect(log.count == 2)
        #expect(log[0]["tool"] as? String == "cal")
        #expect(log[0]["args"] as? [String] == [])
        #expect(log[0]["exit"] as? Int == 0)
        #expect(log[1]["tool"] is NSNull && log[1]["outcome"] is NSNull)
    }
}
