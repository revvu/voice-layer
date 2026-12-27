import Foundation

/// The rules one turn's calls of the app's tools are held to, in one place: a call that names no tool of the app's,
/// or whose arguments are not a list of strings, is turned away unrun; at most `callLimit` calls run in a turn,
/// counting every tool together, and the next is told to answer; and a good call runs the named tool's program in
/// the app's working folder, with VOICE_LAYER_CONFIRM=ask. A tool that answers "held" (status `heldStatus`) changed
/// nothing and says what it would remove; the call is held until his plain yes, and only `confirm` reruns it, with
/// yes. The conversation loop and the tool server Claude Code talks to (voice-tools) both answer a call through
/// this, so every model is held to the same rules.
/// One per turn: a new turn starts a new count.
public actor AppToolTurn {
    /// The most tool calls in one turn; the next gets "limit reached".
    public static let callLimit = 3
    public static let limitReached = "limit reached: answer now"
    /// The exit status a tool answers "held" with, under ask. Any fixed number works: only tools written for Voice
    /// Layer return it on purpose, and one that exits 10 by accident gets one needless question and a rerun that
    /// fails visibly.
    public static let heldStatus: Int32 = 10
    /// The most characters of a held call's line.
    public static let lineLimit = 200
    /// What the model reads for a held call, before its line.
    public static let heldPrefix = "held until he says yes: "

    public let app: HostApp
    /// Runs a program with an argument list in a folder, with his yes or not: CommandRunner, or a stand-in in tests.
    public typealias Run = @Sendable (_ command: String, _ args: [String], _ folder: URL, _ confirm: Confirm) async -> CommandResult
    private let run: Run
    private var used = 0

    public init(_ app: HostApp, run: @escaping Run = { command, args, folder, confirm in
        await CommandRunner.run(command, args, in: folder, confirm: confirm)
    }) {
        self.app = app
        self.run = run
    }

    /// What the model reads back for a call, and the call's record (none when its arguments were turned away).
    /// A held call reads "held until he says yes: <line>", never the failed line, and its record holds the HeldCall.
    public func answer(_ call: ToolCall) async -> (text: String, record: ToolCallRecord?) {
        guard let (tool, args) = app.target(of: call) else { return (app.badArguments, nil) }
        var record = ToolCallRecord(tool: tool.name, args: args)
        if used >= Self.callLimit {
            record.outcome = .limited
            return (Self.limitReached, record)
        }
        used += 1
        let r = await run(tool.command, args, app.folder, .ask)
        record.result = r
        if Self.isHeld(r) {
            let held = HeldCall(tool: tool.name, command: tool.command, folder: app.folder, args: args,
                                line: Self.line(of: r, tool: tool.name, args: args))
            record.outcome = .held
            record.held = held
            return (Self.heldPrefix + held.line, record)
        }
        record.outcome = .ran
        return (r.forModel, record)
    }

    /// The rerun of a held call after his plain yes: the stored program, arguments and folder, with
    /// VOICE_LAYER_CONFIRM=yes, outside the turn's call count. Status 10 now is a failure, reported as failed.
    public func confirm(_ held: HeldCall) async -> (text: String, record: ToolCallRecord) {
        var record = ToolCallRecord(tool: held.tool, args: held.args)
        let r = await run(held.command, held.args, held.folder, .confirmed(held))
        record.outcome = .confirmed
        record.result = r
        return (r.forModel, record)
    }

    /// A held call read back from another place that answered it by these rules (the tool server's log, for
    /// Claude): held again here only when its tool is one of this app's, with that tool's program and the app's
    /// folder, never a path the log names.
    public nonisolated func held(from record: ToolCallRecord) -> HeldCall? {
        guard record.outcome == .held, let line = record.line,
              let tool = app.tools.first(where: { $0.name == record.tool }) else { return nil }
        return HeldCall(tool: tool.name, command: tool.command, folder: app.folder, args: record.args, line: line)
    }

    /// Held: it ran by itself to its end, under ask, and exited 10.
    static func isHeld(_ r: CommandResult) -> Bool {
        r.status == heldStatus && !r.timedOut && r.failure == nil
    }

    /// What a held call says it would remove: stdout's first non-empty line, trimmed to 200 characters; with none,
    /// the tool's name and its arguments. stderr is not read.
    static func line(of r: CommandResult, tool: String, args: [String]) -> String {
        let first = r.stdout.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
        return String((first ?? ([tool] + args).joined(separator: " ")).prefix(lineLimit))
    }
}

/// A call a tool held, as it will be rerun after his plain yes: the tool's name, its program, the app's folder, the
/// arguments and what it said it would remove. Its initializer is private to this file, so only a held answer (or a
/// held line of the tool server's log, checked against the app) makes one, and nothing else can run with yes.
public struct HeldCall: Sendable, Equatable {
    public let tool: String
    /// The program's absolute path, from the app's config.
    public let command: String
    public let folder: URL
    public let args: [String]
    public let line: String

    fileprivate init(tool: String, command: String, folder: URL, args: [String], line: String) {
        self.tool = tool
        self.command = command
        self.folder = folder
        self.args = args
        self.line = line
    }

    /// The same command: same tool, same arguments. A batch keeps one of each.
    public func isSame(as other: HeldCall) -> Bool { tool == other.tool && args == other.args }
}
