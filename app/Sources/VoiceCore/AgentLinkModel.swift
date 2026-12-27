import AgentLink
import Foundation

// What this is for: Claude and Codex behind the picker through agent-link, the daemon on this Mac that runs Claude
// Code and Codex for every app that asks, so Voice's turns on either plan share one place that holds the accounts and
// reads the plan's limits. The session is the same as ClaudeCodeModel's: the same flags for Claude (agentlinkd builds
// them), the same voice-tools server, the same history rule and the same tools.jsonl records, whichever provider runs
// it. ClaudeCodeModel stays as the fallback rows for Claude; Codex has no direct path. Frozen by AgentLinkModelTests.

/// Whether agent-link can answer with a provider on this Mac. One value for the picker's setup line and the spoken failure.
public enum AgentLinkStatus: Equatable, Sendable {
    /// Nothing listens at agent-link's socket.
    case notRunning
    /// agentlinkd runs, but the provider's own account cannot answer; the line says what to do ("Sign in to Claude Code",
    /// "Sign in to Codex").
    case notReady(String)
    case ready

    public var setupLine: String? {
        switch self {
        case .notRunning: return "Start agent-link"
        case .notReady(let line): return line
        case .ready: return nil
        }
    }

    public var spoken: String? { setupLine.map { $0 + "." } }
}

public enum AgentLinkService {
    /// A Claude row's id is "agent-link/" and the model's full id, so a Claude model can have a row on each path.
    public static let rowPrefix = "agent-link/"
    /// A Codex row's id is "agent-link/codex/" and the model's full id.
    public static let codexRowPrefix = "agent-link/codex/"
    /// agentlinkd's provider names, as open and accounts carry them.
    public static let claude = "claude"
    public static let codex = "codex"

    /// The account agentlinkd runs a provider's own sign-in as: Claude Code's is "default", Codex's (~/.codex) "codex".
    static func ownAccount(_ provider: String) -> String { provider == codex ? "codex" : "default" }

    /// Asks agentlinkd for its accounts and reads the provider's own account's status; it sends the provider nothing.
    public static func status(socket: URL = AgentLinkHome.socket(), provider: String = claude) async -> AgentLinkStatus {
        guard let client = try? AgentLinkClient(socket: socket) else { return .notRunning }
        defer { client.close() }
        guard let accounts = try? await client.accounts() else { return .notRunning }
        let name = provider == codex ? "Codex" : "Claude"
        guard let own = accounts.first(where: { $0.provider == provider && $0.name == ownAccount(provider) }) else {
            return .notReady("Connect \(name) in agent-link")
        }
        let signIn = provider == codex ? "Sign in to Codex" : "Sign in to Claude Code"
        return own.status == "ready" ? .ready : .notReady(own.setup ?? signIn)
    }
}

/// Claude or Codex through agent-link, as a `LanguageModel`. It holds one connection and one session of agentlinkd's,
/// opened warm when it is created and closed when it goes away (closing the connection closes its sessions). Like
/// ClaudeCodeModel it never yields a tool call: Claude Code or Codex runs its own tool loop against voice-tools, and the
/// turn's records are read from the session folder's tools.jsonl at its end.
public final class AgentLinkModel: LanguageModel, @unchecked Sendable {
    public let model: String
    /// "claude" or "codex": whose accounts agentlinkd runs the session on.
    public let provider: String
    private let socket: URL
    private let sessionsRoot: URL
    private let toolServer: URL
    private let keepFolders: Bool
    private let status: @Sendable () async -> AgentLinkStatus
    private let current = Guarded<LinkSession?>(nil)

    /// Voice keeps the folder each session works in (the tool server's turn file and tools.jsonl), as for Claude Code.
    public static var defaultSessionsRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Voice/agent-link")
    }

    /// `model` is a full id (claude-opus-5-5, gpt-6-luna) of `provider`'s. `systemPrompt` and `config` are the session
    /// opened now, before he speaks. `keepFolders` leaves each session's folder behind, with the events agentlinkd sent beside it, for
    /// voice-check's evidence.
    public init(model: String, provider: String = AgentLinkService.claude, systemPrompt: String, config: URL? = nil,
                socket: URL = AgentLinkHome.socket(),
                sessionsRoot: URL = defaultSessionsRoot, toolServer: URL = ClaudeCodeModel.defaultToolServer,
                keepFolders: Bool = false, status: (@Sendable () async -> AgentLinkStatus)? = nil) {
        self.model = model
        self.provider = provider
        self.socket = socket
        self.sessionsRoot = sessionsRoot
        self.toolServer = toolServer
        self.keepFolders = keepFolders
        self.status = status ?? { await AgentLinkService.status(socket: socket, provider: provider) }
        current.with { $0 = start(systemPrompt: systemPrompt, config: config) }
    }

    deinit { current.with { $0 }.map(stop) }

    // MARK: - Launch

    /// The session's MCP servers and allowed tools: beside an app, Voice's tool server with its one tool allowed up
    /// front, exactly as ClaudeCodeModel.arguments hands them to Claude Code; none for the plain conversation.
    static func tools(config: URL?, sessionFolder: URL, toolServer: URL) -> (servers: [String: JSONValue]?, allowed: [String]?) {
        guard let config else { return (nil, nil) }
        let server: JSONValue = .object(["command": .string(toolServer.path),
                                         "args": .array([.string(config.path), .string(sessionFolder.path)])])
        return ([ClaudeCodeModel.toolServerName: server], [ClaudeCodeModel.allowedTool])
    }

    private func start(systemPrompt: String, config: URL?) -> LinkSession {
        let folder = sessionsRoot.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let (servers, allowed) = Self.tools(config: config, sessionFolder: folder, toolServer: toolServer)
        let record = keepFolders ? sessionsRoot.appendingPathComponent(folder.lastPathComponent + ".events.jsonl") : nil
        let (socket, model, provider) = (self.socket, self.model, self.provider)
        // Opened now, so the first turn finds Claude Code or Codex already started; a failure waits for that turn to
        // say it.
        let opened = Task { () -> Result<(AgentLinkClient, String), Error> in
            do {
                let client = try AgentLinkClient(socket: socket)
                do {
                    let id = try await client.open(model: model, system: systemPrompt, provider: provider,
                                                   mcpServers: servers, allowedTools: allowed, cwd: folder.path,
                                                   effort: "low")
                    return .success((client, id))
                } catch {
                    client.close()
                    throw error
                }
            } catch {
                return .failure(error)
            }
        }
        return LinkSession(systemPrompt: systemPrompt, config: config, folder: folder, opened: opened, record: record)
    }

    private func stop(_ session: LinkSession) {
        session.stop()
        if !keepFolders { try? FileManager.default.removeItem(at: session.folder) }
    }

    /// Stops `session` and opens its replacement at once, if it is still the current one.
    private func replace(_ session: LinkSession) {
        current.with {
            guard $0 === session else { return }
            stop(session)
            $0 = start(systemPrompt: session.systemPrompt, config: session.config)
        }
    }

    /// ClaudeCodeModel's history rule, unchanged: the current session when prompt, app and history match, else a
    /// new one in its place.
    private func session(for request: ClaudeCodeModel.Request) -> (LinkSession, String) {
        current.with { slot in
            if let s = slot, s.systemPrompt == request.systemPrompt, s.config == request.config {
                if s.sent.isEmpty {
                    s.sent = request.said
                    return (s, request.transcript)
                }
                if ClaudeCodeModel.continues(sent: s.sent, request: request) {
                    s.sent.append(request.newest)
                    return (s, request.newest)
                }
            }
            slot.map(stop)
            let s = start(systemPrompt: request.systemPrompt, config: request.config)
            s.sent = request.said
            slot = s
            return (s, request.transcript)
        }
    }

    // MARK: - A turn

    static let codexLimitSpoken = "Codex's limit is reached."

    /// The one line he hears when a turn could not answer: agent-link's setup line if it cannot answer, the limit
    /// line of the provider's plan when its limit cut the reply off, else "That didn't work."
    static func spokenFailure(status: AgentLinkStatus, limited: Bool, provider: String = AgentLinkService.claude) -> String {
        if let line = status.spoken { return line }
        guard limited else { return ClaudeCode.failedSpoken }
        return provider == AgentLinkService.codex ? codexLimitSpoken : ClaudeCode.limitSpoken
    }

    public func reply(to messages: [ChatMessage], tools: [ToolSpec]) -> AsyncThrowingStream<ModelEvent, Error> {
        let request = ClaudeCodeModel.Request(messages, tools: tools)
        return AsyncThrowingStream { continuation in
            let (session, text) = self.session(for: request)
            // As in ClaudeCodeModel: cancelling the reading task (Stop, or talking over it) ends the session and opens
            // its replacement at once; the handler is set before the task exists, and `cut` keeps a reply cancelled
            // before then from starting one.
            let work = Guarded<(task: Task<Void, Never>?, cut: Bool)>((nil, false))
            continuation.onTermination = { reason in
                guard case .cancelled = reason else { return }
                work.with { $0.cut = true; $0.task?.cancel() }
                self.replace(session)
            }
            work.with { w in
                guard !w.cut else { return }
                w.task = Task {
                    var limited = false
                    var ended = false
                    var failed = false
                    do {
                        let (client, id) = try await session.opened.value.get()
                        let turn = session.nextTurn()
                        for try await e in client.send(id, text) {
                            session.keep(e)
                            switch e.event {
                            case .text: if let piece = e.text { continuation.yield(.text(piece)) }
                            case .cutOff:
                                if e.reason == "limit" { limited = true }
                                failed = true
                            case .done:
                                ended = true
                                if session.config != nil {
                                    let records = ClaudeCodeModel.records(in: session.folder, turn: turn)
                                    if !records.isEmpty { continuation.yield(.toolRecords(records)) }
                                }
                            default: break
                            }
                        }
                    } catch {
                        failed = true
                    }
                    if Task.isCancelled { return }
                    if !ended || failed {
                        // It ended without answering (agentlinkd not running, the provider signed out, at its limit,
                        // or the process died): the next turn gets a fresh session, and he hears why.
                        self.replace(session)
                        continuation.yield(.text(Self.spokenFailure(status: await self.status(), limited: limited,
                                                                    provider: self.provider)))
                    }
                    continuation.finish()
                }
            }
        }
    }
}

/// One agentlinkd session of Voice's: its prompt and app, what it has been sent, and its open connection.
final class LinkSession: @unchecked Sendable {
    let systemPrompt: String
    let config: URL?
    let folder: URL
    /// What he said that this session has been sent, oldest first. Read and written under the model's lock.
    var sent: [String] = []
    let opened: Task<Result<(AgentLinkClient, String), Error>, Never>
    private let turn = Guarded(0)
    private let record: FileHandle?

    init(systemPrompt: String, config: URL?, folder: URL, opened: Task<Result<(AgentLinkClient, String), Error>, Never>,
         record: URL?) {
        self.systemPrompt = systemPrompt
        self.config = config
        self.folder = folder
        self.opened = opened
        self.record = record.flatMap { url in
            FileManager.default.createFile(atPath: url.path, contents: nil)
            return try? FileHandle(forWritingTo: url)
        }
    }

    deinit { try? record?.close() }

    /// The next turn's number. Beside an app it is written to the folder first, so the tool server starts the
    /// turn's call count afresh.
    func nextTurn() -> Int {
        let n = turn.with { $0 += 1; return $0 }
        if config != nil { try? Data(String(n).utf8).write(to: folder.appendingPathComponent("turn")) }
        return n
    }

    /// Keeps one event agentlinkd sent, when the folder is evidence.
    func keep(_ e: Event) {
        guard let record, let line = try? Wire.line(e) else { return }
        try? record.write(contentsOf: line)
    }

    /// Closes the connection, which ends the session and the Claude Code or Codex (and tool server) agentlinkd ran for it.
    func stop() {
        let opened = self.opened
        Task {
            if case .success(let (client, _)) = await opened.value { client.close() }
        }
    }
}
