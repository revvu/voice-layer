// What this is for: the tool server Claude Code (or Codex, through agent-link) starts beside itself when Voice talks
// to an app. The agent runs with every tool of its own off; this hands it exactly one, the app's run_app (which names
// one of the app's programs when it has several), and answers each call by Voice's rules. Usage: voice-tools CONFIG
// SESSION_FOLDER (the agent starts it; nobody runs it by hand).
// Why no library beyond the protocol: the official MCP Swift SDK (modelcontextprotocol/swift-sdk) does the
// protocol over stdin and stdout. What is custom is the wiring below: the tool is HostApp.tool, so Claude reads
// the same name, description and arguments as any model; each call is answered by AppToolTurn, the rule the
// conversation loop uses, not a copy of it, so it runs with VOICE_LAYER_CONFIRM=ask and never with yes; and the turn file tells the server when a new turn starts, because
// Claude Code, not Voice, drives the calls here and the protocol has no word for "his next turn".
// Frozen by ToolServerTests, which runs this program and talks to it as Claude Code does.

import Foundation
import MCP
import VoiceCore

/// The turn's rules and its log. The model writes the turn's number to SESSION_FOLDER/turn before each thing he
/// says; a changed number starts a fresh AppToolTurn, so the three-call limit is per turn here too.
actor Turns {
    let app: HostApp
    let folder: URL
    private var number = ""
    private var rules: AppToolTurn

    init(app: HostApp, folder: URL) {
        self.app = app
        self.folder = folder
        rules = AppToolTurn(app)
    }

    func answer(_ call: ToolCall) async -> String {
        let now = ((try? String(contentsOf: folder.appendingPathComponent("turn"), encoding: .utf8)) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if now != number {
            number = now
            rules = AppToolTurn(app)
        }
        let start = Date()
        let (text, record) = await rules.answer(call)
        var line: [String: Any] = [
            "turn": now, "tool": record.map { $0.tool as Any } ?? NSNull(), "args": record.map { $0.args as Any } ?? NSNull(),
            "outcome": record.map { $0.outcome.rawValue as Any } ?? NSNull(),
            "exit": record?.result?.status.map { Int($0) as Any } ?? NSNull(),
            "start": start.timeIntervalSince1970, "end": Date().timeIntervalSince1970,
        ]
        // A held call's line, program and folder: Voice reads the turn's lines back at its end and holds the call
        // in its batch, checked against the app (the rerun after his yes is Voice's, never this server's).
        if let held = record?.held {
            line["line"] = held.line
            line["command"] = held.command
            line["folder"] = held.folder.path
        }
        log(line)
        return text
    }

    /// One JSON line per call in SESSION_FOLDER/tools.jsonl: its turn, tool, arguments, outcome (ran, limited, held;
/// null when turned away), exit status and times, and a held call's line, command and folder. ClaudeCodeModel reads
/// a turn's lines back at its end.
    private func log(_ line: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys]) else { return }
        let url = folder.appendingPathComponent("tools.jsonl")
        if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data + Data("\n".utf8))
    }
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("voice-tools: \(message)\n".utf8))
    exit(2)
}

let arguments = CommandLine.arguments
guard arguments.count == 3 else { fail("usage: voice-tools CONFIG SESSION_FOLDER") }
let app: HostApp
do { app = try HostApp.load(URL(fileURLWithPath: arguments[1])) } catch { fail(error.localizedDescription) }
let turns = Turns(app: app, folder: URL(fileURLWithPath: arguments[2]))

let spec = app.tool
let schema = try JSONDecoder().decode(Value.self, from: JSONSerialization.data(withJSONObject: spec.parameters))
let server = Server(name: ClaudeCodeModel.toolServerName, version: "1", capabilities: .init(tools: .init(listChanged: false)))
await server.setHandler(for: ListTools.self) { _, _ in
    .init(tools: [Tool(name: spec.name, description: spec.description, inputSchema: schema)])
}
await server.setHandler(for: CallTool.self) { params, _ in
    let json = (try? JSONEncoder().encode(params.arguments ?? [:])).map { String(decoding: $0, as: UTF8.self) } ?? ""
    let text = await turns.answer(ToolCall(id: "", name: params.name, arguments: json))
    return .init(content: [.text(text)], isError: false)
}
try await server.start(transport: StdioTransport())
try await server.waitUntilFinished()
