import Foundation
import Testing
@testable import VoiceCore

/// The shared call rule, on its own: what the conversation loop and the tool server both answer a call with.
@Suite struct AppToolTurnTests {
    func toolCall(_ arguments: String, name: String = HostApp.toolName) -> ToolCall {
        ToolCall(id: "c", name: name, arguments: arguments)
    }

    @Test(arguments: [#"{"args": "today"}"#, #"{"args": [1, 2]}"#, "not json"])
    func badArgumentsAreTurnedAwayUnrun(_ arguments: String) async {
        let log = RunLog()
        let turn = AppToolTurn(dateApp) { _, args, _, _ in log.runs.append(args); return CommandResult(status: 0) }
        let (text, record) = await turn.answer(toolCall(arguments))
        #expect(text == "not run: call run_app with {\"args\": [strings]}")
        #expect(record == nil)
        #expect(log.runs.isEmpty)
    }

    @Test func anotherToolsNameIsTurnedAway() async {
        let turn = AppToolTurn(dateApp) { _, _, _, _ in CommandResult(status: 0) }
        let (text, record) = await turn.answer(toolCall(#"{"args": ["+%A"]}"#, name: "Bash"))
        #expect(text == "not run: call run_app with {\"args\": [strings]}")
        #expect(record == nil)
    }

    @Test func theFourthCallInATurnIsToldToAnswerAndRunsNothing() async {
        let log = RunLog()
        let turn = AppToolTurn(dateApp) { _, args, _, _ in log.runs.append(args); return CommandResult(status: 0, stdout: "x") }
        for n in 1...3 {
            let (_, record) = await turn.answer(toolCall(#"{"args": ["\#(n)"]}"#))
            #expect(record?.outcome == .ran)
        }
        let (text, record) = await turn.answer(toolCall(#"{"args": ["4"]}"#))
        #expect(text == "limit reached: answer now")
        #expect(record?.outcome == .limited)
        #expect(log.runs == [["1"], ["2"], ["3"]])
    }

    @Test func aGoodCallRunsTheCommandInTheConfigsFolder() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("voice-turn-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let pwd = HostApp(name: "pwd", tools: [.init(name: "pwd", command: "/bin/pwd", about: "prints the folder")], folder: folder)
        let (text, record) = await AppToolTurn(pwd).answer(toolCall(#"{"args": ["-P"]}"#))
        // pwd -P prints the real path (/private/var/…), so the folder's own name is what is compared.
        #expect(record?.args == ["-P"])
        #expect(record?.result?.stdout.hasSuffix("/" + folder.lastPathComponent + "\n") == true)
        #expect(text == "exit status: 0\nstdout:\n" + (record?.result?.stdout ?? "") + "\nstderr:\n")
    }

    /// Every record names its tool; the pwd run above is the one real run.
    @Test func aOneToolCallWithNoToolRunsThatToolAndIsRecordedUnderItsName() async {
        let log = CommandLog()
        let turn = AppToolTurn(dateApp) { command, args, _, _ in log.runs.append([command] + args); return CommandResult(status: 0) }
        let (_, record) = await turn.answer(toolCall(#"{"args": ["+%A"]}"#))
        #expect(record?.tool == "date")
        #expect(log.runs == [["/bin/date", "+%A"]])
    }
}

/// Several tools: the call names one, and the rules hold across them all.
@Suite struct SeveralToolsTurnTests {
    static let clock = try! HostApp.load(repoRoot.appendingPathComponent("app/samples/clock/voice-layer.json"))
    static let bad = "not run: call run_app with {\"tool\": one of date, cal, \"args\": [strings]}"

    func toolCall(_ arguments: String) -> ToolCall { ToolCall(id: "c", name: HostApp.toolName, arguments: arguments) }

    @Test func theNamedToolsProgramRuns() async {
        let log = CommandLog()
        let turn = AppToolTurn(Self.clock) { command, args, _, _ in log.runs.append([command] + args); return CommandResult(status: 0) }
        let (_, record) = await turn.answer(toolCall(#"{"tool": "cal", "args": ["-y"]}"#))
        #expect(log.runs == [["/usr/bin/cal", "-y"]])
        #expect(record?.tool == "cal" && record?.args == ["-y"] && record?.outcome == .ran)
    }

    @Test(arguments: [#"{"args": ["+%A"]}"#, #"{"tool": "ls", "args": ["-l"]}"#, #"{"tool": "date", "args": "+%A"}"#, ""])
    func aCallNamingNoToolOfTheAppsRunsNothing(_ arguments: String) async {
        let log = CommandLog()
        let turn = AppToolTurn(Self.clock) { command, args, _, _ in log.runs.append([command] + args); return CommandResult(status: 0) }
        let (text, record) = await turn.answer(toolCall(arguments))
        #expect(text == Self.bad)
        #expect(record == nil)
        #expect(log.runs.isEmpty)
    }

    @Test func theFourthCallIsLimitedWhicheverToolsTheFirstThreeUsed() async {
        let log = CommandLog()
        let turn = AppToolTurn(Self.clock) { command, args, _, _ in log.runs.append([command] + args); return CommandResult(status: 0) }
        var records: [ToolCallRecord] = []
        for t in ["date", "cal", "date"] {
            if let r = await turn.answer(toolCall(#"{"tool": "\#(t)", "args": []}"#)).record { records.append(r) }
        }
        let (text, fourth) = await turn.answer(toolCall(#"{"tool": "cal", "args": []}"#))
        #expect(text == "limit reached: answer now")
        #expect(fourth?.outcome == .limited && fourth?.tool == "cal")
        #expect(records.map(\.tool) == ["date", "cal", "date"])
        #expect(log.runs == [["/bin/date"], ["/usr/bin/cal"], ["/bin/date"]])
    }

    @Test func aRealCallRunsCal() async throws {
        // The working folder an instance would make, here a temporary one.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("voice-clock-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = HostApp(name: Self.clock.name, tools: Self.clock.tools, folder: folder)
        let (text, record) = await AppToolTurn(clock).answer(toolCall(#"{"tool": "cal", "args": []}"#))
        #expect(record?.tool == "cal" && record?.result?.status == 0)
        let month = DateFormatter()
        month.locale = Locale(identifier: "en_US_POSIX")
        month.dateFormat = "LLLL"
        #expect(text.contains(month.string(from: Date())))
    }
}

/// Every run's program and arguments, running nothing.
final class CommandLog: @unchecked Sendable {
    var runs: [[String]] = []
}
