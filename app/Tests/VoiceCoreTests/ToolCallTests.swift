import Foundation
import Testing
@testable import VoiceCore

/// A model that answers each request with the next scripted pass, and records what it was sent.
final class ScriptedModel: LanguageModel, @unchecked Sendable {
    var passes: [[ModelEvent]]
    var requests: [[ChatMessage]] = []
    var tools: [[String]] = []
    init(_ passes: [[ModelEvent]]) { self.passes = passes }

    func reply(to messages: [ChatMessage], tools: [ToolSpec]) -> AsyncThrowingStream<ModelEvent, Error> {
        requests.append(messages)
        self.tools.append(tools.map(\.name))
        let pass = passes.isEmpty ? [.text("Done.")] : passes.removeFirst()
        return AsyncThrowingStream { c in
            for e in pass { c.yield(e) }
            c.finish()
        }
    }
}

/// Counts the runs of the app's tool, running nothing.
final class RunLog: @unchecked Sendable {
    var runs: [[String]] = []
    var output = "Wednesday"
}

func call(_ args: [String], id: String = "call_1") -> ModelEvent {
    let json = String(data: try! JSONSerialization.data(withJSONObject: ["args": args]), encoding: .utf8)!
    return .toolCall(ToolCall(id: id, name: HostApp.toolName, arguments: json))
}

let dateApp = HostApp(name: "date", tools: [.init(name: "date", command: "/bin/date", about: "date +%A prints only the weekday.")],
                      folder: URL(fileURLWithPath: "/tmp"))

@MainActor
@Suite struct ToolCallTests {
    func conversation(_ model: ScriptedModel, _ listener: FakeListener, log: RunLog) -> Conversation {
        let c = Conversation(model: model, systemPrompt: "S", listener: listener, speaker: FakeSpeaker())
        c.runTool = { _, args, _, _ in
            log.runs.append(args)
            return CommandResult(status: 0, stdout: log.output)
        }
        return c
    }

    /// One click-to-talk turn, handed `app`: he says `text`, the reply plays, it rests.
    func turn(_ c: Conversation, _ listener: FakeListener, _ text: String, app: HostApp? = dateApp) async -> TurnRecord? {
        listener.transcript = text
        var record: TurnRecord?
        c.onTurnEnd = { record = $0 }
        await c.talk(attaching: app)
        await c.press()
        await until { record != nil }
        await c.waitUntilIdle()
        return record
    }

    @Test func aCallRunsInTheSameTurnWithNoQuestion() async {
        let model = ScriptedModel([[call(["+%A"])], [.text("It's Wednesday.")]])
        let listener = FakeListener("")
        let speaker = FakeSpeaker()
        let log = RunLog()
        let c = Conversation(model: model, systemPrompt: "S", listener: listener, speaker: speaker)
        c.runTool = { _, args, _, _ in
            log.runs.append(args)
            return CommandResult(status: 0, stdout: log.output)
        }
        let r = await turn(c, listener, "What day of the week is it today?")
        #expect(log.runs == [["+%A"]])
        #expect(r?.reply == "It's Wednesday.")
        #expect(r?.toolCalls.count == 1 && r?.toolCalls.first?.outcome == .ran)
        #expect(!speaker.said.contains { $0.contains("Run") })
        // The output went back to the model in the same turn: his question, its call, then the output.
        let req = model.requests[1]
        #expect(req.last?.role == .tool && req.last?.toolCallID == "call_1" && req.last?.content.contains("Wednesday") == true)
        #expect(req[req.count - 2].toolCalls.first?.id == "call_1")
        #expect(req[req.count - 3] == ChatMessage(.user, "What day of the week is it today?"))
        #expect(model.tools == [["run_app"], ["run_app"]])
    }

    @Test func aFourthCallInOneTurnGetsTheLimitAndNothingRuns() async {
        let model = ScriptedModel([[call(["1"], id: "a")], [call(["2"], id: "b")], [call(["3"], id: "c")],
                                   [call(["4"], id: "d")], [.text("Here is what I found.")]])
        let listener = FakeListener("")
        let log = RunLog()
        let c = conversation(model, listener, log: log)
        let r = await turn(c, listener, "Check four things.")
        #expect(log.runs == [["1"], ["2"], ["3"]])
        let fifth = model.requests[4]
        #expect(fifth.last == ChatMessage(.tool, "limit reached: answer now", toolCallID: "d"))
        #expect(model.tools[4].isEmpty)
        #expect(r?.toolCalls.map(\.outcome) == [.ran, .ran, .ran, .limited])
        #expect(r?.reply == "Here is what I found.")
    }

    @Test func aOneStringCallReachesTheToolSplit() async {
        let model = ScriptedModel([[call(["list --date 2026-12-03"])], [.text("Lunch at noon.")]])
        let listener = FakeListener("")
        let log = RunLog()
        let c = conversation(model, listener, log: log)
        let r = await turn(c, listener, "What's on tomorrow?", app: dateApp)
        #expect(log.runs == [["list", "--date", "2026-12-03"]])
        #expect(r?.toolCalls.first?.args == ["list", "--date", "2026-12-03"])
    }

    static let failures: [CommandResult] = [
        CommandResult(status: 1, stdout: #"{"ok":false,"error":"date must be YYYY-MM-DD, got tomorrow"}"#),
        CommandResult(status: nil, timedOut: true),
        CommandResult(status: nil, failure: "no such file"),
    ]

    @Test(arguments: failures)
    func aFailedRunReachesTheModelLeadingWithThePlainFailedLine(_ result: CommandResult) async {
        let model = ScriptedModel([[call(["add"])], [.text("That failed.")]])
        let listener = FakeListener("")
        let c = conversation(model, listener, log: RunLog())
        c.runTool = { _, _, _, _ in result }
        _ = await turn(c, listener, "Add deep work.", app: dateApp)
        let tool = model.requests[1].last
        #expect(tool?.role == .tool)
        #expect(tool?.content.hasPrefix("FAILED: the command did not succeed. Do not say it worked: tell him it failed and why, from what it printed.\n") == true)
    }

    @Test func aSuccessfulRunReachesTheModelAsBefore() async {
        let model = ScriptedModel([[call(["+%A"])], [.text("It's Wednesday.")]])
        let listener = FakeListener("")
        let c = conversation(model, listener, log: RunLog())
        _ = await turn(c, listener, "What day is it?", app: dateApp)
        #expect(model.requests[1].last == ChatMessage(.tool, "exit status: 0\nstdout:\nWednesday\nstderr:\n", toolCallID: "call_1"))
    }

    @Test func noAttachedAppOffersNoTools() async {
        let model = ScriptedModel([[.text("Hi.")]])
        let listener = FakeListener("")
        let c = Conversation(model: model, systemPrompt: "S", listener: listener, speaker: FakeSpeaker())
        _ = await turn(c, listener, "Hello.", app: nil)
        #expect(model.tools == [[]])
        #expect(model.requests[0].first == ChatMessage(.system, "S"))
    }

    @Test func anAttachedAppAddsOneSentenceToTheSystemPrompt() async {
        let model = ScriptedModel([[.text("Hi.")]])
        let listener = FakeListener("")
        let c = conversation(model, listener, log: RunLog())
        _ = await turn(c, listener, "Hello.")
        #expect(model.requests[0].first == ChatMessage(.system, "S\n\nYou can run date's command-line tool with run_app; use it when the answer needs the app, then answer in one to three spoken sentences from what it printed. " + HostApp.heldSentence))
    }

    @Test func memoryAfterAToolTurnHoldsWhatHeSaidAndTheSpokenReplyOnly() async {
        let model = ScriptedModel([[call(["+%A"])], [.text("It's Wednesday.")]])
        let listener = FakeListener("")
        let c = conversation(model, listener, log: RunLog())
        _ = await turn(c, listener, "What day is it?")
        #expect(c.memory.exchanges == [.init(said: "What day is it?", reply: "It's Wednesday.")])
    }
}
