import Foundation
import Subprocess
import System

/// What one run of the host app's tool gave: its exit status, what it printed (each stream kept to `limit`
/// characters), whether it was cut or timed out, and how long it took.
public struct CommandResult: Equatable, Sendable {
    /// The exit status, or nil when it ended on a signal or never started.
    public var status: Int32?
    public var stdout = ""
    public var stderr = ""
    public var stdoutCut = false
    public var stderrCut = false
    public var timedOut = false
    /// Why it could not start, if it did not.
    public var failure: String?
    public var seconds = 0.0

    /// It ran, ended by itself and exited 0.
    public var succeeded: Bool { status == 0 && !timedOut && failure == nil }

    /// The line a failed run's result leads with: the exit status alone did not stop Gemma 4 E4B saying it worked.
    public static let failedLine = "FAILED: the command did not succeed. Do not say it worked: tell him it failed "
        + "and why, from what it printed."

    /// What the model reads: on a failure the plain failed line first, then the exit status, stdout, then stderr.
    public var forModel: String {
        var lines: [String] = succeeded ? [] : [Self.failedLine]
        if let failure { lines.append("could not run: \(failure)") }
        if timedOut { lines.append("timed out after \(Int(CommandRunner.timeLimit)) s and was stopped") }
        lines.append("exit status: " + (status.map(String.init) ?? "none"))
        lines.append("stdout:" + (stdoutCut ? " (cut at \(CommandRunner.limit) characters)" : ""))
        lines.append(stdout)
        lines.append("stderr:" + (stderrCut ? " (cut at \(CommandRunner.limit) characters)" : ""))
        lines.append(stderr)
        return lines.joined(separator: "\n")
    }
}

/// Whether he has said yes, as a tool run by Voice sees it in VOICE_LAYER_CONFIRM: `ask` on every run, `yes` only on
/// the rerun of a held call after his plain yes. The rerun takes the HeldCall, whose initializer is private to
/// AppToolTurn's file, so only a call a tool held can ever run with yes. docs/voice-layer-apps.md, "Commands that
/// destroy something", is the agreement's one home.
public enum Confirm: Sendable, Equatable {
    case ask
    /// Indirect: stored inline, reading this case crashed the debug build (Swift 6.2.x, a segfault in HeldCall's
    /// enum-tag witness while copying a Confirm); boxed, it does not.
    indirect case confirmed(HeldCall)

    /// The variable's name, and its value on this run.
    public static let variable = "VOICE_LAYER_CONFIRM"
    public var value: String {
        if case .confirmed = self { return "yes" }
        return "ask"
    }
}

/// Runs the host app's one executable with an argument list: never through a shell, never a path the model gives,
/// in the config file's folder, with a time limit and a size limit on what it reads back.
/// Through Apple's swift-subprocess, which runs an executable with an argument list and no shell, sets the folder
/// and environment, streams both outputs concurrently (so a full pipe never blocks the tool) and tears it down.
public enum CommandRunner {
    public static let timeLimit = 10.0
    public static let limit = 4000
    /// How a process is stopped: asked to end, then killed after a second's grace.
    static let stopGrace = 1.0
    static var stopSequence: [TeardownStep] { [.gracefulShutDown(allowedDurationToNextStep: .seconds(stopGrace))] }
    /// Homebrew's and the system's folders, ahead of whatever PATH was: the app, started from the Finder, inherits
    /// a bare PATH, and a tool it runs still needs git and the like.
    static let pathPrefix = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

    /// `confirm` sets VOICE_LAYER_CONFIRM, here only: the model gives the arguments, never the environment.
    public static func run(_ command: String, _ args: [String], in folder: URL, confirm: Confirm = .ask,
                           timeLimit: Double = timeLimit, limit: Int = limit) async -> CommandResult {
        let start = Date()
        var result = CommandResult()
        let old = ProcessInfo.processInfo.environment["PATH"].map { ":" + $0 } ?? ""
        let env = Environment.inherit.updating(["PATH": pathPrefix + old, Environment.Key(rawValue: Confirm.variable)!: confirm.value])
        let timedOut = Guarded(false)
        let timer = Guarded<Task<Void, Never>?>(nil)
        do {
            let run = try await Subprocess.run(
                .path(FilePath(command)), arguments: Arguments(args), environment: env,
                workingDirectory: FilePath(folder.path), input: .none, output: .sequence, error: .sequence
            ) { execution in
                timer.with {
                    $0 = Task {
                        guard (try? await Task.sleep(for: .seconds(timeLimit))) != nil else { return }
                        timedOut.with { $0 = true }
                        await execution.teardown(using: stopSequence)
                    }
                }
                async let out = collect(execution.standardOutput, limit: limit)
                async let err = collect(execution.standardError, limit: limit)
                return try await (out, err)
            }
            timer.with { $0?.cancel() }
            (result.stdout, result.stdoutCut) = run.closureResult.0
            (result.stderr, result.stderrCut) = run.closureResult.1
            if case .exited(let code) = run.terminationStatus { result.status = code }
        } catch {
            timer.with { $0?.cancel() }
            result.failure = "\(error)"
        }
        result.timedOut = timedOut.with { $0 }
        result.seconds = Date().timeIntervalSince(start)
        return result
    }

    /// Reads a stream to its end, keeping its first `limit` characters (draining the rest, so the tool never blocks).
    static func collect(_ stream: SubprocessOutputSequence, limit: Int) async throws -> (String, Bool) {
        var kept = Data()
        var more = false
        // A character is at most four bytes of UTF-8.
        let cap = limit * 4
        for try await buffer in stream {
            buffer.withUnsafeBytes { raw in
                let room = cap - kept.count
                if room > 0 { kept.append(contentsOf: raw.prefix(room)) }
                if raw.count > max(room, 0) { more = true }
            }
        }
        let text = String(decoding: kept, as: UTF8.self)
        if text.count > limit { return (String(text.prefix(limit)), true) }
        return (text, more)
    }
}

/// A value shared between tasks, behind a lock.
final class Guarded<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T
    init(_ value: T) { self.value = value }
    func with<R>(_ body: (inout T) -> R) -> R { lock.withLock { body(&value) } }
}
