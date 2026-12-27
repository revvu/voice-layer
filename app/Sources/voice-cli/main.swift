import Foundation
import VoiceLink

// voice: an app's command for Voice Layer, over Voice.app's socket (docs/voice-layer-apps.md, "Attach an app").
//   voice listen --app NAME [--levels] [--live [--boost FILE]]
//                                        start, stop, toggle and quit on stdin; Voice's JSON lines on stdout
//   voice say [--app NAME] TEXT…         speaks a line, returns once it has played
//   voice status                         whether Voice runs and the microphone is allowed
// A failure is a line on stderr and a non-zero status: 1 for a refusal Voice sent or a connection that ended early,
// 2 for a usage mistake (followed by the usage), 3 when Voice is not running. status prints its line on stdout and
// exits 4 when the microphone is not allowed. During a listen, Voice's error lines (a start refused) go to stdout
// with the rest and the listen goes on.

let usage = """
    usage: voice listen --app NAME [--levels] [--live [--boost FILE]]
           voice say [--app NAME] TEXT...
           voice status
    """

func fail(_ line: String, _ status: Int32) -> Never {
    FileHandle.standardError.write(Data((line + "\n").utf8))
    exit(status)
}

/// The commands stdin's thread sent, in order, read on the main one once Voice closes the listen.
final class Sent: @unchecked Sendable {
    private let lock = NSLock()
    private var ops: [VoiceLink.Op] = []
    func add(_ op: VoiceLink.Op) { lock.withLock { ops.append(op) } }
    var all: [VoiceLink.Op] { lock.withLock { ops } }
}

func out(_ line: String) {
    FileHandle.standardOutput.write(Data((line + "\n").utf8))
}

func connect() -> LinkConnection {
    let path = VoiceLink.socketPath()
    do { return try LinkConnection.connect(path: path) } catch {
        let reason = (error as? LinkError)?.reason ?? "\(error)"
        fail("voice: \(reason)", reason == VoiceLink.notRunning(path: path) ? 3 : 1)
    }
}

/// The value after `flag`, removing both from `args`; nil when the flag is absent.
func option(_ flag: String, _ args: inout [String]) -> String? {
    guard let i = args.firstIndex(of: flag) else { return nil }
    guard i + 1 < args.count else { fail("voice: \(flag) needs a value\n\(usage)", 2) }
    let v = args[i + 1]
    args.removeSubrange(i...(i + 1))
    return v
}

/// Waits for the one answer of a status or say request: the first line whose event is `want` succeeds, an error
/// line fails with its message, and a connection that ends first fails.
func answer(_ conn: LinkConnection, want: String) async -> [String: Any] {
    for await line in conn.lines() {
        guard let obj = VoiceLink.object(line), let event = obj["event"] as? String else { continue }
        if event == want { return obj }
        if event == "error" { fail("voice: \(obj["message"] as? String ?? "Voice refused the request")", 1) }
    }
    failEnd(conn, "Voice closed the connection without an answer")
}

/// The stream from Voice ended early: a line too long to read, or Voice closing the connection.
func failEnd(_ conn: LinkConnection, _ closed: String) -> Never {
    if case .tooLong(let limit) = conn.end { fail("voice: a line from Voice passed \(limit) bytes; the connection was cut", 1) }
    fail("voice: \(closed)", 1)
}

/// A listen: Voice's lines go to stdout as they come; stdin's commands go to Voice. The end of stdin is quit, so
/// an app that closes the pipe still gets its last final line. The process ends when Voice closes the connection:
/// with status 0 when Voice answered ready and every command sent, through quit, else with status 1 and the reason.
func listen(_ request: VoiceLink.Request) async -> Never {
    let conn = connect()
    conn.send(request.line)
    let commands: [String: VoiceLink.Op] = ["start": .start, "stop": .stop, "toggle": .toggle, "quit": .quit]
    let sent = Sent()
    // Recorded before it goes, so every command Voice could have answered is in `sent`.
    func send(_ op: VoiceLink.Op) {
        sent.add(op)
        conn.send(VoiceLink.Request(op).line)
    }
    let reader = Thread {
        while let line = readLine() {
            let word = line.trimmingCharacters(in: .whitespaces)
            if word.isEmpty { continue }
            guard let op = commands[word] else {
                out(VoiceLink.Event.error("\(word) is not a command (start, stop, toggle or quit)"))
                continue
            }
            send(op)
            if op == .quit { return }
        }
        send(.quit)
    }
    reader.start()
    var answers: [Answer] = []
    for await line in conn.lines() {
        out(line)
        if let answer = Answer(line) { answers.append(answer) }
    }
    // A cut line is a lost answer even when the answers before it account for every command.
    let lost = Answer.lost(answers, sent: sent.all)
    if lost != nil || conn.end != .closed { failEnd(conn, lost ?? "Voice closed the connection") }
    exit(0)
}

/// A line of Voice's that answers a command: ready for the listen, a take's start, its end (a final line, or an
/// error line when speech to text failed), or an error refusing a start.
enum Answer: Equatable {
    case ready, start, final, error(String)

    init?(_ line: String) {
        guard let obj = VoiceLink.object(line) else { return nil }
        switch obj["event"] as? String {
        case "ready": self = .ready
        case "start": self = .start
        case "error": self = .error(obj["message"] as? String ?? "Voice refused the request")
        case nil where obj["final"] as? Bool == true: self = .final
        default: return nil
        }
    }

    /// Why the listen ended short, or nil when Voice answered ready and each command in `sent`, ending with quit.
    /// Voice reads a listen's commands one at a time and answers each before the next: start ends an open take
    /// (its final or error line), then answers start or an error; stop and quit end an open take; toggle does
    /// either. Levels, end of speech and words on the way answer nothing.
    static func lost(_ answers: [Answer], sent: [VoiceLink.Op]) -> String? {
        var rest = answers[...]
        guard let first = rest.popFirst() else { return "Voice closed the connection before the listen was ready" }
        guard first == .ready else {
            if case .error(let message) = first { return message }
            return "Voice answered before the listen was ready"
        }
        var open = false
        func ends() -> String? {
            guard open else { return nil }
            open = false
            switch rest.popFirst() {
            case .final?, .error?: return nil
            default: return "Voice closed the connection before the take's final line"
            }
        }
        func starts(_ op: VoiceLink.Op) -> String? {
            switch rest.popFirst() {
            case .start?: open = true; return nil
            case .error?: return nil
            default: return "Voice closed the connection before answering \(op.rawValue)"
            }
        }
        for op in sent {
            let lost: String?
            switch op {
            case .start: lost = ends() ?? starts(op)
            case .stop: lost = ends()
            case .toggle: lost = open ? ends() : starts(op)
            case .quit: return ends()
            case .listen, .say, .status: lost = nil
            }
            if let lost { return lost }
        }
        return open ? "Voice closed the connection before the take's final line" : "Voice closed the listen"
    }
}

setvbuf(stdout, nil, _IOLBF, 0)
var args = Array(CommandLine.arguments.dropFirst())
guard let command = args.first else { fail(usage, 2) }
args.removeFirst()

switch command {
case "listen":
    let levels = args.contains("--levels")
    let live = args.contains("--live")
    args.removeAll { $0 == "--levels" || $0 == "--live" }
    guard let app = option("--app", &args), !app.trimmingCharacters(in: .whitespaces).isEmpty else {
        fail("voice: listen needs --app NAME, the name Voice shows while it listens\n\(usage)", 2)
    }
    var boost: [String] = []
    if let file = option("--boost", &args) {
        guard live else { fail("voice: --boost needs --live\n\(usage)", 2) }
        guard let data = FileManager.default.contents(atPath: file) else { fail("voice: --boost: cannot read \(file)", 2) }
        guard let text = String(data: data, encoding: .utf8) else { fail("voice: --boost: \(file) is not UTF-8 text", 2) }
        boost = VoiceLink.boostList(text)
        guard !boost.isEmpty else { fail("voice: --boost: \(file) holds no words, one per line", 2) }
    }
    guard args.isEmpty else { fail("voice: listen takes no \(args[0])\n\(usage)", 2) }
    let request = VoiceLink.Request(.listen, app: app, levels: levels, live: live, boost: boost)
    // Voice ends a connection whose line passes its limit, so a word list too long to send is refused here.
    guard request.line.utf8.count < LinkConnection.requestLimit else {
        fail("voice: --boost: the word list (\(boost.count) lines) is too long; keep the request under \(LinkConnection.requestLimit / 1024) KB", 2)
    }
    await listen(request)
case "say":
    let app = option("--app", &args)
    let text = args.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { fail("voice: say needs the text to speak\n\(usage)", 2) }
    let conn = connect()
    conn.send(VoiceLink.Request(.say, app: app, text: text).line)
    _ = await answer(conn, want: "said")
    exit(0)
case "status":
    guard args.isEmpty else { fail("voice: status takes no \(args[0])\n\(usage)", 2) }
    let conn = connect()
    conn.send(VoiceLink.Request(.status).line)
    let s = await answer(conn, want: "status")
    let mic: String
    switch s["microphone"] as? String {
    case "allowed": mic = "the microphone is allowed"
    case "denied": mic = "the microphone is denied: allow Voice in System Settings, Privacy & Security, Microphone"
    case "restricted": mic = "the microphone is restricted on this Mac"
    default: mic = "the microphone is not asked yet: Voice asks at the first take"
    }
    let busy = (s["listening"] as? String).map { "; listening for \($0)" } ?? ""
    out("Voice is running; \(mic)\(busy).")
    exit(s["microphone"] as? String == "allowed" ? 0 : 4)
case "help", "-h", "--help":
    out(usage)
    exit(0)
default:
    fail("voice: \(command) is not a command\n\(usage)", 2)
}
