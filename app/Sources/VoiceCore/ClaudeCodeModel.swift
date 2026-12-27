import Foundation
import Subprocess
import System

// What this is for: Claude as a model behind the picker, through the Claude Code he is signed in to, so his Claude
// plan pays and the app holds no key. One Claude Code is started when the model is picked and kept running; each
// thing he says is one line on its input, and its reply streams back a few words at a time.
// Why no library: the Swift wrappers of Claude Code (all MIT) either start it afresh for every question
// (jamesrochabrun/ClaudeCodeSDK) or keep it running but have one maintainer and one to three stars
// (melMass/claude-agent-sdk-swift, kiliczsh/claude-agents-sdk-swift); Anthropic's Agent SDK has no Swift version,
// needs Node 18.14 or later and ships its own 400 MB Claude Code. The process layer is Apple's swift-subprocess,
// already a dependency (CommandRunner); what is custom is the launch flags, the history rule and reading the
// stream's lines. Frozen by ClaudeCodeModelTests.

/// Whether Claude Code can answer on this Mac. One value for the picker's setup line and the spoken failure.
public enum ClaudeCodeStatus: Equatable, Sendable, CaseIterable {
    case notFound, tooOld, signedOut, ready

    /// What the picker row says to do, as it is; nil when ready.
    public var setupLine: String? {
        switch self {
        case .notFound: return "Install Claude Code"
        case .tooOld: return "Update Claude Code"
        case .signedOut: return "Sign in to Claude Code"
        case .ready: return nil
        }
    }

    /// The same line as one spoken sentence.
    public var spoken: String? { setupLine.map { $0 + "." } }
}

/// Claude Code as it is installed on this Mac: where it is, and whether it can answer.
public enum ClaudeCode {
    /// The version the study and this build were measured on; an older one is "too old".
    public static let minimumVersion = [2, 1, 322]
    public static let limitSpoken = "Claude's limit is reached."
    public static let failedSpoken = "That didn't work."

    /// Runs a program and gives its exit status and what it printed; nil when it could not start or ran too long.
    public typealias Run = @Sendable (_ executable: String, _ arguments: [String]) async -> (status: Int32, output: String)?

    /// Where `claude` is and the PATH it needs, asked of his login shell: an app opened from the Dock inherits a
    /// bare PATH that holds neither.
    public static func find(run: Run = run) async -> (claude: String, path: String)? {
        guard let shell = await run("/bin/zsh", ["-lic", "print -r -- \"__PATH__$PATH\"; command -v claude"]) else { return nil }
        let lines = shell.output.split(separator: "\n").map(String.init)
        guard let claude = lines.last(where: { $0.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: $0) }),
              let path = lines.last(where: { $0.hasPrefix("__PATH__") }) else { return nil }
        return (claude, String(path.dropFirst(8)))
    }

    /// Asked once per app run, and shared by every Claude model the picker builds.
    static let found = Task { await find() }

    /// Not found with no `claude`; too old below `minimumVersion`; signed out when `claude auth status` says so
    /// or fails; else ready. Sends no message, so it costs nothing on the plan.
    public static func status(claude: String?, run: Run = run) async -> ClaudeCodeStatus {
        guard let claude, let version = await run(claude, ["--version"]), version.status == 0 else { return .notFound }
        if isBelowMinimum(version.output) { return .tooOld }
        guard let auth = await run(claude, ["auth", "status"]), auth.status == 0 else { return .signedOut }
        if let obj = (try? JSONSerialization.jsonObject(with: Data(auth.output.utf8))) as? [String: Any],
           obj["loggedIn"] as? Bool == false { return .signedOut }
        return .ready
    }

    /// `claude --version` prints "2.1.322 (Claude Code)".
    static func isBelowMinimum(_ printed: String) -> Bool {
        let numbers = printed.split(separator: " ").first?.split(separator: ".").map { Int($0) } ?? []
        guard numbers.count == minimumVersion.count, !numbers.contains(nil) else { return false }
        return numbers.compactMap { $0 }.lexicographicallyPrecedes(minimumVersion)
    }

    /// A program run to its end through swift-subprocess (an argument list, no shell of ours), given 15 s.
    public static let run: Run = { executable, arguments in
        let work = Task { () -> (status: Int32, output: String)? in
            guard let r = try? await Subprocess.run(.path(FilePath(executable)), arguments: Arguments(arguments),
                                                    input: .none, output: .string(limit: 1 << 20), error: .discarded),
                  case .exited(let code) = r.terminationStatus else { return nil }
            return (code, r.standardOutput)
        }
        let timer = Task {
            guard (try? await Task.sleep(for: .seconds(15))) != nil else { return }
            work.cancel()
        }
        defer { timer.cancel() }
        return await work.value
    }
}

/// Claude through Claude Code, as a `LanguageModel`. It owns one Claude Code process, started when it is created
/// and stopped when it goes away, and never yields a tool call: beside an app Claude Code runs its own tool loop
/// against Voice's tool server (voice-tools), whose one tool is the app's, held to AppToolTurn's rules. At a turn's
/// end it yields that turn's call records, read from the server's tools.jsonl, so the conversation sees Claude's
/// calls (and holds its held ones) as it sees the built-in loop's.
public final class ClaudeCodeModel: LanguageModel, @unchecked Sendable {
    public let model: String
    private let claude: @Sendable () async -> (claude: String, path: String?)?
    private let sessionsRoot: URL
    private let toolServer: URL
    private let keepFolders: Bool
    private let current = Guarded<Session?>(nil)

    /// Where sessions keep their folders unless told otherwise.
    public static var defaultSessionsRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Voice/claude-code")
    }

    /// The tool server beside the running executable (Voice.app/Contents/MacOS/voice-tools).
    public static var defaultToolServer: URL {
        (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0]))
            .resolvingSymlinksInPath().deletingLastPathComponent().appendingPathComponent("voice-tools")
    }

    /// `model` is a full id (claude-opus-5-5). `systemPrompt` and `config` are the prompt and app of the session
    /// started now, before he speaks: an app's instance passes its app's (config nil is the plain conversation).
    /// `claude` nil asks his login shell where Claude Code is. `keepFolders` leaves each session's folder (and its
    /// tools.jsonl) behind, for voice-check's evidence.
    public init(model: String, systemPrompt: String, config: URL? = nil, claude: String? = nil,
                sessionsRoot: URL = defaultSessionsRoot, toolServer: URL = defaultToolServer, keepFolders: Bool = false) {
        self.model = model
        if let claude {
            self.claude = { (claude, nil) }
        } else {
            self.claude = { await ClaudeCode.found.value.map { ($0.claude, $0.path) } }
        }
        self.sessionsRoot = sessionsRoot
        self.toolServer = toolServer
        self.keepFolders = keepFolders
        current.with { $0 = start(systemPrompt: systemPrompt, config: config) }
    }

    deinit { current.with { $0 }.map(stop) }

    // MARK: - Launch

    /// Claude Code's arguments: its own tools all off, no settings, no MCP server but the one named here. Beside an
    /// app (`config`), Voice's tool server, with its one tool allowed up front so nothing ever asks.
    public static func arguments(model: String, systemPrompt: String, config: URL?, sessionFolder: URL,
                                 toolServer: URL) -> [String] {
        var args = ["-p", "--model", model, "--setting-sources", "", "--strict-mcp-config", "--tools", "",
                    "--system-prompt", systemPrompt, "--effort", "low", "--input-format", "stream-json",
                    "--output-format", "stream-json", "--verbose", "--include-partial-messages",
                    "--no-session-persistence"]
        if let config {
            let servers = ["mcpServers": [toolServerName: ["command": toolServer.path,
                                                           "args": [config.path, sessionFolder.path]]]]
            let json = (try? JSONSerialization.data(withJSONObject: servers, options: [.sortedKeys])) ?? Data()
            args += ["--mcp-config", String(decoding: json, as: UTF8.self), "--allowedTools", allowedTool]
        }
        return args
    }

    public static let toolServerName = "voice"
    public static let allowedTool = "mcp__\(toolServerName)__\(HostApp.toolName)"

    /// The environment: no API key (the plan pays; Claude Code would bill a key it finds), no thinking, and the
    /// login shell's PATH when it was asked.
    public static func environment(from inherited: [String: String], path: String?) -> [String: String] {
        var env = inherited
        env["ANTHROPIC_API_KEY"] = nil
        env["MAX_THINKING_TOKENS"] = "0"
        if let path { env["PATH"] = path }
        return env
    }

    private func start(systemPrompt: String, config: URL?) -> Session {
        let folder = sessionsRoot.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let args = Self.arguments(model: model, systemPrompt: systemPrompt, config: config, sessionFolder: folder,
                                  toolServer: toolServer)
        // Kept folders are evidence: Claude Code's own lines are kept beside the folder too (never in it, so the
        // folder Claude Code works in stays empty).
        let record = keepFolders ? sessionsRoot.appendingPathComponent(folder.lastPathComponent + ".stream.jsonl") : nil
        return Session(systemPrompt: systemPrompt, config: config, folder: folder, arguments: args, claude: claude,
                       record: record)
    }

    private func stop(_ session: Session) {
        session.stop()
        if !keepFolders { try? FileManager.default.removeItem(at: session.folder) }
    }

    /// Stops `session` and starts its replacement at once, launched and waiting, if it is still the current one.
    private func replace(_ session: Session) {
        current.with {
            guard $0 === session else { return }
            stop(session)
            $0 = start(systemPrompt: session.systemPrompt, config: session.config)
        }
    }

    // MARK: - History

    /// What a request asks of a session: its prompt, its app, and what he said, oldest first.
    struct Request {
        let systemPrompt: String
        let config: URL?
        let exchanges: [(said: String, reply: String?)]

        init(_ messages: [ChatMessage], tools: [ToolSpec]) {
            systemPrompt = messages.first { $0.role == .system }?.content ?? ""
            config = tools.first { $0.name == HostApp.toolName }?.config
            var list: [(said: String, reply: String?)] = []
            for m in messages {
                if m.role == .user {
                    list.append((m.content, nil))
                } else if m.role == .assistant, !list.isEmpty, list[list.count - 1].reply == nil, !m.content.isEmpty {
                    list[list.count - 1].reply = m.content
                }
            }
            exchanges = list
        }

        var said: [String] { exchanges.map(\.said) }
        var newest: String { exchanges.last?.said ?? "" }

        /// Claude Code answers every message it is handed, so earlier turns go in as one transcript, in the
        /// format the study measured; with no earlier turn, just the newest words.
        var transcript: String {
            guard exchanges.count > 1 else { return newest }
            var s = "Our conversation so far:\n"
            for e in exchanges.dropLast() {
                s += "Me: \(e.said)\n"
                if let r = e.reply { s += "You: \(r)\n" }
            }
            return s + "\nWhat I say now: \(newest)"
        }
    }

    /// The one history rule. A session that has been sent nothing takes the request as a transcript. One that has
    /// continues only when what he said before the newest words is the tail of what it was sent (so the app's
    /// memory window sliding never restarts it), and is then sent the newest words alone. Replies are never
    /// compared: the app keeps a reply as its spoken sentences, never Claude's text.
    static func continues(sent: [String], request: Request) -> Bool {
        let earlier = request.said.dropLast()
        return !earlier.isEmpty && sent.count >= earlier.count && sent.suffix(earlier.count).elementsEqual(earlier)
    }

    /// The session this request goes to and the line it is sent: the current one when prompt, app and history
    /// match, else a new one in its place.
    private func session(for request: Request) -> (Session, String) {
        current.with { slot in
            if let s = slot, s.systemPrompt == request.systemPrompt, s.config == request.config {
                if s.sent.isEmpty {
                    s.sent = request.said
                    return (s, request.transcript)
                }
                if Self.continues(sent: s.sent, request: request) {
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

    /// What one line of Claude Code's stream means to a turn.
    enum Line: Equatable {
        case text(String)
        /// The turn's result line: nil when it succeeded, else its error text.
        case result(error: String?)
        /// The plan's limit turned the request away.
        case limited
        case other
    }

    /// Words come only from a stream event's text delta. Thinking, tool-use and tool-result lines, the init line
    /// and whole-message lines are all `other`.
    static func read(_ line: String) -> Line {
        guard let o = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { return .other }
        switch o["type"] as? String {
        case "stream_event":
            guard let event = o["event"] as? [String: Any], event["type"] as? String == "content_block_delta",
                  let delta = event["delta"] as? [String: Any], delta["type"] as? String == "text_delta",
                  let text = delta["text"] as? String else { return .other }
            return .text(text)
        case "rate_limit_event":
            let info = o["rate_limit_info"] as? [String: Any]
            return info?["status"] as? String == "rejected" ? .limited : .other
        case "result":
            guard o["is_error"] as? Bool == true else { return .result(error: nil) }
            return .result(error: (o["result"] as? String) ?? (o["subtype"] as? String) ?? "error")
        default:
            return .other
        }
    }

    /// The one line he hears when a turn could not answer: Claude Code's status line if it is not ready, the
    /// limit line for a usage-limit result, else "That didn't work."
    static func spokenFailure(status: ClaudeCodeStatus, limited: Bool, error: String?) -> String {
        if let line = status.spoken { return line }
        if limited || (error ?? "").lowercased().contains("limit") { return ClaudeCode.limitSpoken }
        return ClaudeCode.failedSpoken
    }

    /// The records of one turn's calls, from the tool server's log: its lines of that turn, in order, each with its
    /// tool, arguments, outcome, exit status and, when held, its line. Lines of other turns, and calls turned away
    /// unrun (no tool), are left out, as the loop records none for them.
    static func records(in folder: URL, turn: Int) -> [ToolCallRecord] {
        let text = (try? String(contentsOf: folder.appendingPathComponent("tools.jsonl"), encoding: .utf8)) ?? ""
        return text.split(separator: "\n").compactMap { raw -> ToolCallRecord? in
            guard let o = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any],
                  o["turn"] as? String == String(turn), let tool = o["tool"] as? String,
                  let outcome = (o["outcome"] as? String).flatMap(ToolCallRecord.Outcome.init(rawValue:)) else { return nil }
            var r = ToolCallRecord(tool: tool, args: o["args"] as? [String] ?? [], outcome: outcome, line: o["line"] as? String)
            if let exit = o["exit"] as? Int { r.result = CommandResult(status: Int32(exit)) }
            return r
        }
    }

    public func reply(to messages: [ChatMessage], tools: [ToolSpec]) -> AsyncThrowingStream<ModelEvent, Error> {
        let request = Request(messages, tools: tools)
        return AsyncThrowingStream { continuation in
            let (session, text) = self.session(for: request)
            // Cancelling the task that reads the stream (Stop, or talking over it) stops Claude Code mid-reply
            // and starts its replacement at once. The handler is set before the task starts: a handler set after
            // the stream has finished is kept, and called with `.cancelled` when the stream goes away, which would
            // replace a session whose reply finished (on a busy Mac the task can finish first). `cut` keeps a
            // reply cancelled before its task exists from starting one.
            let work = Guarded<(task: Task<Void, Never>?, cut: Bool)>((nil, false))
            continuation.onTermination = { reason in
                guard case .cancelled = reason else { return }
                work.with { $0.cut = true; $0.task?.cancel() }
                self.replace(session)
            }
            work.with { w in
                guard !w.cut else { return }
                w.task = Task {
                    let turn = session.send(text)
                    var limited = false
                    var failure: String?
                    var ended = false
                    reading: for await line in session.lines {
                        switch Self.read(line) {
                        case .text(let piece): continuation.yield(.text(piece))
                        case .limited: limited = true
                        case .result(let error):
                            failure = error
                            ended = true
                            if session.config != nil {
                                let records = Self.records(in: session.folder, turn: turn)
                                if !records.isEmpty { continuation.yield(.toolRecords(records)) }
                            }
                            break reading
                        case .other: break
                        }
                    }
                    if Task.isCancelled { return }
                    if !ended || failure != nil {
                        // It ended without answering (not installed, signed out, at its limit, or it died): the next
                        // turn gets a fresh one, and he hears why.
                        self.replace(session)
                        let status = await ClaudeCode.status(claude: self.claude()?.claude)
                        continuation.yield(.text(Self.spokenFailure(status: status, limited: limited, error: failure)))
                    }
                    continuation.finish()
                }
            }
        }
    }
}

/// One running Claude Code: its prompt and app, what it has been sent, its input and its output lines.
final class Session: @unchecked Sendable {
    let systemPrompt: String
    let config: URL?
    let folder: URL
    /// What he said that this session has been sent, oldest first. Read and written under the model's lock.
    var sent: [String] = []
    private var turn = 0
    let lines: AsyncStream<String>
    private let input: AsyncStream<String>.Continuation
    private var process: Task<Void, Never>?

    init(systemPrompt: String, config: URL?, folder: URL, arguments: [String],
         claude: @escaping @Sendable () async -> (claude: String, path: String?)?, record: URL? = nil) {
        self.systemPrompt = systemPrompt
        self.config = config
        self.folder = folder
        let (lines, output) = AsyncStream.makeStream(of: String.self)
        let (toWrite, input) = AsyncStream.makeStream(of: String.self)
        self.lines = lines
        self.input = input
        process = Task.detached {
            defer { output.finish() }
            guard let found = await claude(), let stdin = try? InputPipe() else { return }
            defer { stdin.close() }
            let env = ClaudeCodeModel.environment(from: ProcessInfo.processInfo.environment, path: found.path)
            var options = PlatformOptions()
            // Cancelling this task runs CommandRunner's stop sequence: terminate, then kill after the grace period.
            options.teardownSequence = CommandRunner.stopSequence
            _ = try? await Subprocess.run(
                .path(FilePath(found.claude)), arguments: Arguments(arguments),
                environment: .custom(Dictionary(uniqueKeysWithValues: env.map { (Environment.Key(rawValue: $0.key)!, $0.value) })),
                workingDirectory: FilePath(folder.path), platformOptions: options,
                input: .fileDescriptor(stdin.readEnd, closeAfterSpawningProcess: true), output: .sequence, error: .discarded
            ) { execution in
                async let written: Void = {
                    do {
                        for await line in toWrite { try await stdin.write(line + "\n") }
                        stdin.close()
                    } catch {
                        // Claude Code closed its input, so it can never answer. Stopping it ends its output, which
                        // ends the turn waiting there, after whatever it had already printed (a limit, say).
                        await execution.teardown(using: CommandRunner.stopSequence)
                    }
                }()
                // One JSON object per line; only a line feed ends one (a reply's text may hold other line breaks).
                let stdout = execution.standardOutput.strings(separatedBy: .unicodeScalarSequence(["\n"]), bufferingPolicy: .unbounded)
                let kept = record.flatMap { url -> FileHandle? in
                    FileManager.default.createFile(atPath: url.path, contents: nil)
                    return try? FileHandle(forWritingTo: url)
                }
                defer { try? kept?.close() }
                do {
                    for try await line in stdout {
                        try? kept?.write(contentsOf: Data((line + "\n").utf8))
                        output.yield(line)
                    }
                } catch {}
                input.finish()
                await written
            }
        }
    }

    /// One thing he said, as one line on Claude Code's input. Beside an app the turn's number is written first,
    /// so the tool server starts the turn's call count afresh. Returns the number.
    @discardableResult
    func send(_ text: String) -> Int {
        turn += 1
        if config != nil {
            try? Data(String(turn).utf8).write(to: folder.appendingPathComponent("turn"))
        }
        let message: [String: Any] = ["type": "user", "message": ["role": "user", "content": text]]
        guard let data = try? JSONSerialization.data(withJSONObject: message) else { return turn }
        input.yield(String(decoding: data, as: UTF8.self))
        return turn
    }

    /// Stops Claude Code, and with it the tool server it started.
    func stop() {
        input.finish()
        process?.cancel()
    }
}

/// The pipe to Claude Code's input. Voice's own, not swift-subprocess's `.inputWriter`: that one (1.0.2) writes with a
/// plain write and keeps its descriptor to itself, so a Claude Code that has closed its input would end all of Voice
/// with SIGPIPE. Here the write fails with EPIPE instead. The signal is turned off on this pipe alone because ignoring
/// it process-wide would pass to programs started with Foundation's Process.
private final class InputPipe: @unchecked Sendable {
    /// The child's end. swift-subprocess closes it once the child is started, or could not be.
    let readEnd: FileDescriptor
    private let writeEnd: FileDescriptor
    /// A write blocks while the pipe is full, so it runs here and never on Swift's own threads; a child that is
    /// stopped frees it. `closed` is read and written on this queue only.
    private let queue = DispatchQueue(label: "voice.claude-code.input")
    private var closed = false

    init() throws {
        (readEnd, writeEnd) = try FileDescriptor.pipe()
        guard fcntl(writeEnd.rawValue, F_SETNOSIGPIPE, 1) == 0,
              // Held open by another child, the write end would keep Claude Code from ever seeing its input end.
              fcntl(writeEnd.rawValue, F_SETFD, FD_CLOEXEC) == 0, fcntl(readEnd.rawValue, F_SETFD, FD_CLOEXEC) == 0 else {
            let failure = Errno(rawValue: errno)
            try? readEnd.close()
            try? writeEnd.close()
            throw failure
        }
    }

    func write(_ text: String) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            queue.async {
                done.resume(with: Result {
                    guard !self.closed else { throw Errno.badFileDescriptor }
                    try self.writeEnd.writeAll(Array(text.utf8))
                })
            }
        }
    }

    func close() {
        queue.async {
            guard !self.closed else { return }
            self.closed = true
            try? self.writeEnd.close()
        }
    }
}
