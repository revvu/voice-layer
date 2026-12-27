// What this is for: one spoken yes for a batch of destructive commands. A tool run by Voice sees
// VOICE_LAYER_CONFIRM=ask; a destructive command answers "held" (exit 10) and changes nothing; the turn's held calls
// make one batch; his very next turn reruns them all with yes on a plain yes, and runs none on anything else.
// Driven with a scripted model and the list sample (app/samples/list), which keeps the agreement.
import Foundation
import Testing
@testable import VoiceCore

let samplesFolder = repoRoot.appendingPathComponent("app/samples")

/// A sample's config as committed, with $SAMPLES (the list sample names its script by it) made the samples folder.
func sampleConfig(_ name: String) throws -> String {
    try String(contentsOf: samplesFolder.appendingPathComponent("\(name)/voice-layer.json"), encoding: .utf8)
        .replacingOccurrences(of: "$SAMPLES", with: samplesFolder.path)
}

/// The list sample installed as an app's config in a folder of its own, its working folder made and its list.txt
/// holding `items`; removed afterwards.
final class ListApp {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("voice-list-\(UUID().uuidString)")
    let config: URL
    let app: HostApp

    init(_ items: [String] = ["milk", "eggs", "bread", "gym"]) throws {
        config = root.appendingPathComponent("apps/com.example.List.json")
        try FileManager.default.createDirectory(at: HostApp.workFolder(of: config), withIntermediateDirectories: true)
        try sampleConfig("list").write(to: config, atomically: true, encoding: .utf8)
        app = try HostApp.load(config)
        list = items
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    var file: URL { app.folder.appendingPathComponent("list.txt") }
    var list: [String] {
        get { ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }
        set { try? (newValue.map { $0 + "\n" }.joined()).write(to: file, atomically: true, encoding: .utf8) }
    }
}

/// Every run of a tool: its arguments and the VOICE_LAYER_CONFIRM it was given.
final class ConfirmLog: @unchecked Sendable {
    var runs: [(args: [String], confirm: String)] = []
    var confirmed: [[String]] { runs.filter { $0.confirm == "yes" }.map(\.args) }
}

func listCall(_ args: [String], id: String = "call_1") -> ModelEvent {
    let json = String(data: try! JSONSerialization.data(withJSONObject: ["args": args]), encoding: .utf8)!
    return .toolCall(ToolCall(id: id, name: HostApp.toolName, arguments: json))
}

@MainActor
@Suite struct ConfirmBatchTests {
    /// A conversation whose tool runs are the real ones (CommandRunner), each logged with its confirm.
    func conversation(_ model: ScriptedModel, _ listener: FakeListener, log: ConfirmLog) -> Conversation {
        let c = Conversation(model: model, systemPrompt: "S", listener: listener, speaker: FakeSpeaker())
        c.runTool = { command, args, folder, confirm in
            log.runs.append((args, confirm.value))
            return await CommandRunner.run(command, args, in: folder, confirm: confirm)
        }
        return c
    }

    /// One click-to-talk turn in `app`'s instance: he says `text`, the reply plays, it rests.
    func turn(_ c: Conversation, _ listener: FakeListener, _ text: String, app: HostApp?) async -> TurnRecord? {
        listener.transcript = text
        var record: TurnRecord?
        c.onTurnEnd = { record = $0 }
        await c.talk(attaching: app)
        await c.press()
        await until { record != nil }
        await c.waitUntilIdle()
        return record
    }

    /// The first turn of most tests: he asks to remove three items, the model calls remove once per item, and asks.
    func holdThree(_ c: Conversation, _ listener: FakeListener, _ list: ListApp) async -> TurnRecord? {
        await turn(c, listener, "Remove milk, eggs and bread.", app: list.app)
    }

    static let threeRemoves: [[ModelEvent]] = [
        [listCall(["remove", "milk"], id: "a")], [listCall(["remove", "eggs"], id: "b")],
        [listCall(["remove", "bread"], id: "c")], [.text("Remove milk, eggs and bread?")],
    ]

    @Test func aDestructiveCallIsHeldAndChangesNothing() async throws {
        let list = try ListApp()
        let model = ScriptedModel([[listCall(["remove", "milk", "eggs", "bread"])], [.text("Remove milk, eggs and bread?")]])
        let listener = FakeListener("")
        let log = ConfirmLog()
        let c = conversation(model, listener, log: log)
        let r = await turn(c, listener, "Remove milk, eggs and bread.", app: list.app)
        #expect(list.list == ["milk", "eggs", "bread", "gym"])
        #expect(log.runs.map(\.confirm) == ["ask"])
        #expect(r?.toolCalls.map(\.outcome) == [.held])
        #expect(r?.toolCalls.first?.line == "remove milk, eggs, bread")
        // The model reads that it was held, never the failed line.
        #expect(model.requests[1].last == ChatMessage(.tool, "held until he says yes: remove milk, eggs, bread", toolCallID: "call_1"))
        #expect(c.instances.held?.calls.map(\.args) == [["remove", "milk", "eggs", "bread"]])
    }

    @Test func threeHeldCallsMakeOneBatchAndTheModelIsToldEachWasHeld() async throws {
        let list = try ListApp()
        let model = ScriptedModel(Self.threeRemoves)
        let listener = FakeListener("")
        let c = conversation(model, listener, log: ConfirmLog())
        let r = await holdThree(c, listener, list)
        #expect(r?.toolCalls.map(\.outcome) == [.held, .held, .held])
        #expect(c.instances.held?.calls.map(\.args) == [["remove", "milk"], ["remove", "eggs"], ["remove", "bread"]])
        #expect(c.instances.held?.instance === c.current)
        let told = model.requests[3].filter { $0.role == .tool }.map(\.content)
        #expect(told == ["held until he says yes: remove milk", "held until he says yes: remove eggs",
                         "held until he says yes: remove bread"])
        #expect(r?.reply == "Remove milk, eggs and bread?")
        #expect(list.list == ["milk", "eggs", "bread", "gym"])
    }

    @Test func identicalHeldCallsCollapse() async throws {
        let list = try ListApp()
        let model = ScriptedModel([[listCall(["remove", "milk"], id: "a")], [listCall(["remove", "milk"], id: "b")],
                                   [listCall(["remove", "eggs"], id: "c")], [.text("Remove milk and eggs?")]])
        let listener = FakeListener("")
        let log = ConfirmLog()
        let c = conversation(model, listener, log: log)
        _ = await holdThree(c, listener, list)
        #expect(c.instances.held?.calls.map(\.args) == [["remove", "milk"], ["remove", "eggs"]])
        _ = await turn(c, listener, "Yes.", app: list.app)
        #expect(log.confirmed == [["remove", "milk"], ["remove", "eggs"]])
        #expect(list.list == ["bread", "gym"])
    }

    @Test func aPlainYesRerunsAllThreeOnceAndTheListLosesThem() async throws {
        let list = try ListApp()
        let model = ScriptedModel(Self.threeRemoves + [[.text("Done, they're gone.")], [.text("Gym is left.")]])
        let listener = FakeListener("")
        let log = ConfirmLog()
        let c = conversation(model, listener, log: log)
        _ = await holdThree(c, listener, list)
        let r = await turn(c, listener, "Yes.", app: list.app)
        #expect(log.confirmed == [["remove", "milk"], ["remove", "eggs"], ["remove", "bread"]])
        #expect(list.list == ["gym"])
        #expect(r?.toolCalls.map(\.outcome) == [.confirmed, .confirmed, .confirmed])
        #expect(r?.toolCalls.allSatisfy { $0.result?.status == 0 } == true)
        // The model hears his words, then what each rerun printed, as his message: no tool message.
        let sent = try #require(model.requests[4].last)
        #expect(sent.role == .user)
        #expect(sent.content.hasPrefix("Yes.\n\nRan after his yes:\n\nexit status: 0\nstdout:\nremoved milk\n"))
        #expect(sent.content.contains("removed eggs") && sent.content.contains("removed bread"))
        #expect(c.instances.held == nil)
        // Once only: the next turn runs nothing again.
        _ = await turn(c, listener, "Yes.", app: list.app)
        #expect(log.confirmed.count == 3)
        #expect(model.requests[5].last == ChatMessage(.user, "Yes."))
    }

    @Test(arguments: ["No.", "Do not delete them.", "Okay, no, keep the gym.", "Sure, except the dentist.",
                      "Run the list again."])
    func anythingButAPlainYesRunsNone(_ said: String) async throws {
        let list = try ListApp()
        let model = ScriptedModel(Self.threeRemoves + [[.text("Okay, I kept them.")]])
        let listener = FakeListener("")
        let log = ConfirmLog()
        let c = conversation(model, listener, log: log)
        _ = await holdThree(c, listener, list)
        let r = await turn(c, listener, said, app: list.app)
        #expect(log.confirmed.isEmpty)
        #expect(list.list == ["milk", "eggs", "bread", "gym"])
        #expect(r?.toolCalls.isEmpty == true)
        #expect(model.requests[4].last == ChatMessage(.user, said + "\n\nNot run: he did not give a plain yes to the held commands."))
        #expect(c.instances.held == nil)
    }

    @Test func aTurnInAnotherAppDropsTheBatch() async throws {
        let list = try ListApp()
        let model = ScriptedModel(Self.threeRemoves + [[.text("Hi.")], [.text("Yes to what?")]])
        let listener = FakeListener("")
        let log = ConfirmLog()
        let c = conversation(model, listener, log: log)
        _ = await holdThree(c, listener, list)
        _ = await turn(c, listener, "Yes.", app: dateApp)
        // The other app hears nothing of it.
        #expect(model.requests[4].last == ChatMessage(.user, "Yes."))
        #expect(c.instances.held == nil)
        _ = await turn(c, listener, "Yes.", app: list.app)
        #expect(log.confirmed.isEmpty)
        #expect(list.list == ["milk", "eggs", "bread", "gym"])
    }

    @Test func aTurnInThePlainConversationDropsTheBatch() async throws {
        let list = try ListApp()
        let model = ScriptedModel(Self.threeRemoves + [[.text("Hi.")], [.text("Yes to what?")]])
        let listener = FakeListener("")
        let log = ConfirmLog()
        let c = conversation(model, listener, log: log)
        _ = await holdThree(c, listener, list)
        _ = await turn(c, listener, "Yes.", app: nil)
        _ = await turn(c, listener, "Yes.", app: list.app)
        #expect(log.confirmed.isEmpty)
        #expect(list.list == ["milk", "eggs", "bread", "gym"])
    }

    @Test func anEndedInstanceRunsNone() async throws {
        let list = try ListApp()
        let model = ScriptedModel(Self.threeRemoves + [[.text("Yes to what?")]])
        let listener = FakeListener("")
        let log = ConfirmLog()
        let c = conversation(model, listener, log: log)
        _ = await holdThree(c, listener, list)
        // A model change ends every instance.
        c.setModel(model)
        #expect(c.instances.held == nil)
        _ = await turn(c, listener, "Yes.", app: list.app)
        #expect(log.confirmed.isEmpty)
        #expect(list.list == ["milk", "eggs", "bread", "gym"])
    }

    @Test func anInstanceEndingAtItsAppsQuitDropsTheBatch() async throws {
        let list = try ListApp()
        let instances = AppInstances(makeModel: { _ in ScriptedModel([]) })
        instances.lookup = { _ in .app(list.app) }
        instances.log = { _ in }
        instances.reconcile(running: ["com.example.List"], reason: .launch)
        let i = try #require(instances.apps["com.example.List"])
        let run = AppToolTurn(list.app)
        let held = try #require(await run.answer(ToolCall(id: "a", name: HostApp.toolName, arguments: #"{"args":["remove","milk"]}"#)).record?.held)
        instances.hold(held, in: i)
        #expect(instances.held != nil)
        instances.reconcile(running: [], reason: .quit)
        #expect(instances.held == nil)
    }

    @Test func aYesTwoTurnsLaterRunsNone() async throws {
        let list = try ListApp()
        let model = ScriptedModel(Self.threeRemoves + [[.text("Milk, eggs, bread and gym.")], [.text("Yes to what?")]])
        let listener = FakeListener("")
        let log = ConfirmLog()
        let c = conversation(model, listener, log: log)
        _ = await holdThree(c, listener, list)
        _ = await turn(c, listener, "What's on my list?", app: list.app)
        _ = await turn(c, listener, "Yes.", app: list.app)
        #expect(log.confirmed.isEmpty)
        #expect(list.list == ["milk", "eggs", "bread", "gym"])
    }

    @Test func anOrdinaryAddRunsAtOnceWithNoQuestion() async throws {
        let list = try ListApp([])
        let model = ScriptedModel([[listCall(["add", "milk"])], [.text("Added milk.")]])
        let listener = FakeListener("")
        let log = ConfirmLog()
        let c = conversation(model, listener, log: log)
        let r = await turn(c, listener, "Add milk.", app: list.app)
        #expect(list.list == ["milk"])
        #expect(r?.toolCalls.map(\.outcome) == [.ran])
        #expect(log.runs.map(\.confirm) == ["ask"])
        #expect(model.requests[1].last?.content.hasPrefix("exit status: 0\nstdout:\nadded milk") == true)
        #expect(c.instances.held == nil)
    }

    @Test func interruptingTheReplyThatAsksKeepsTheBatchForTheNextTurn() async throws {
        let list = try ListApp()
        let model = ScriptedModel([[listCall(["remove", "milk"])], [.text("Remove milk? "), .text("Say yes to go ahead.")],
                                   [.text("Milk is gone.")]])
        let listener = FakeListener("Remove milk.")
        let speaker = FakeSpeaker()
        speaker.hold = true
        let log = ConfirmLog()
        let c = Conversation(model: model, systemPrompt: "S", listener: listener, speaker: speaker)
        c.runTool = { command, args, folder, confirm in
            log.runs.append((args, confirm.value))
            return await CommandRunner.run(command, args, in: folder, confirm: confirm)
        }
        await c.talk(attaching: list.app)
        await c.press()
        await until { !speaker.said.isEmpty }
        speaker.playOne()
        #expect(c.state == .speaking)
        c.stopReply()
        await c.waitUntilIdle()
        #expect(c.instances.held?.calls.count == 1)
        speaker.hold = false
        _ = await turn(c, listener, "Yes.", app: list.app)
        #expect(log.confirmed == [["remove", "milk"]])
        #expect(list.list == ["eggs", "bread", "gym"])
    }

    // MARK: Only a turn with words settles the batch

    static let listID = "com.example.List"

    /// The list app running and in front, with AppTurns as the window and the hotkey drive it, and a watcher for
    /// levels 2 and 3. Every instance shares `model`; every tool run is the real one, logged.
    func desk(_ model: ScriptedModel, _ list: ListApp, log: ConfirmLog,
              watcher: (any SpeechWatching)? = nil) -> (Conversation, AppTurns, FakeListener) {
        let instances = AppInstances { _ in model }
        instances.lookup = { $0 == Self.listID ? .app(list.app) : .none }
        instances.running = { [Self.listID] }
        instances.log = { _ in }
        let listener = FakeListener("")
        let c = Conversation(instances: instances, systemPrompt: "S", listener: listener, speaker: FakeSpeaker(),
                             watcher: watcher ?? FakeWatcher(""))
        c.tail = 0.05
        c.log = { _ in }
        c.runTool = { command, args, folder, confirm in
            log.runs.append((args, confirm.value))
            return await CommandRunner.run(command, args, in: folder, confirm: confirm)
        }
        let turns = AppTurns(conversation: c)
        turns.log = { _ in }
        turns.configs = { [.init(id: Self.listID, name: list.app.name), .init(id: "com.example.heron", name: "Heron")] }
        instances.reconcile(running: [Self.listID], reason: .voiceStart)
        turns.activated(Self.listID, .start)
        return (c, turns, listener)
    }

    /// One level 1 turn through the window's button: he says `text`, the reply plays, it rests.
    @discardableResult
    func talk(_ c: Conversation, _ turns: AppTurns, _ listener: FakeListener, _ text: String) async -> TurnRecord? {
        listener.transcript = text
        var record: TurnRecord?
        c.onTurnEnd = { record = $0 }
        await turns.press()
        await turns.press()
        await until { record != nil }
        await c.waitUntilIdle()
        return record
    }

    /// Level 2 listening, then he starts a sentence: its words are not written down yet.
    func startSentence(_ c: Conversation, _ turns: AppTurns, _ watcher: FakeWatcher, _ text: String) async {
        c.setLevel(.handsFree)
        await turns.press()  // the pause control, from paused: listen
        await until { c.phase == .waiting }
        watcher.transcript = text
        watcher.hear(.started)
        await until { c.phase == .hearing }
    }

    @Test func thePauseControlMidSentenceLeavesTheBatchWaiting() async throws {
        let list = try ListApp()
        let model = ScriptedModel(Self.threeRemoves + [[.text("They're gone.")]])
        let watcher = FakeWatcher("")
        let log = ConfirmLog()
        let (c, turns, listener) = desk(model, list, log: log, watcher: watcher)
        await talk(c, turns, listener, "Remove milk, eggs and bread.")
        await startSentence(c, turns, watcher, "Yes.")
        await turns.press()  // the pause control cuts the sentence
        await until { c.phase == .idle }
        #expect(c.level == .handsFree)
        #expect(c.instances.held?.calls.count == 3)
        #expect(log.confirmed.isEmpty)
    }

    @Test func theHotkeyMidSentenceThenAnEmptyTurnLeavesTheBatchWaiting() async throws {
        let list = try ListApp()
        let model = ScriptedModel(Self.threeRemoves)
        let watcher = FakeWatcher("")
        let log = ConfirmLog()
        let (c, turns, listener) = desk(model, list, log: log, watcher: watcher)
        await talk(c, turns, listener, "Remove milk, eggs and bread.")
        await startSentence(c, turns, watcher, "Yes.")
        listener.transcript = ""
        await turns.hotkey()  // cuts the sentence, level 1, starts a turn
        #expect(c.level == .clickToTalk && c.phase == .hearing)
        await turns.press()   // a level 1 turn in which nothing was heard
        await c.waitUntilIdle()
        #expect(c.instances.held?.calls.count == 3)
        #expect(log.confirmed.isEmpty)
    }

    @Test func theHotkeyMidSentenceThenAPlainYesRerunsTheHeldCalls() async throws {
        let list = try ListApp()
        let model = ScriptedModel(Self.threeRemoves + [[.text("They're gone.")]])
        let watcher = FakeWatcher("")
        let log = ConfirmLog()
        let (c, turns, listener) = desk(model, list, log: log, watcher: watcher)
        await talk(c, turns, listener, "Remove milk, eggs and bread.")
        await startSentence(c, turns, watcher, "Hang on.")
        listener.transcript = "Yes."
        var record: TurnRecord?
        c.onTurnEnd = { record = $0 }
        await turns.hotkey()
        await turns.press()
        await until { record != nil }
        await c.waitUntilIdle()
        #expect(log.confirmed == [["remove", "milk"], ["remove", "eggs"], ["remove", "bread"]])
        #expect(record?.toolCalls.map(\.outcome) == [.confirmed, .confirmed, .confirmed])
        #expect(list.list == ["gym"])
        #expect(c.instances.held == nil)
    }

    @Test func aDroppedSegmentLeavesTheBatchWaiting() async throws {
        let list = try ListApp()
        let model = ScriptedModel(Self.threeRemoves + [[.text("They're gone.")]])
        let watcher = FakeWatcher("")
        let log = ConfirmLog()
        let (c, turns, listener) = desk(model, list, log: log, watcher: watcher)
        turns.wakeMode = .name  // a segment that names no app is dropped
        await talk(c, turns, listener, "Remove milk, eggs and bread.")
        await startSentence(c, turns, watcher, "Hang on, I'm on the phone.")
        var lines: [String] = []
        c.log = { lines.append($0) }
        watcher.hear(.ended)
        await until { lines.contains { $0.hasPrefix("Voice: wake dropped") } }
        await until { c.phase == .waiting }
        #expect(c.instances.held?.calls.count == 3)
        await turns.hotkey()
        listener.transcript = "Yes."
        var record: TurnRecord?
        c.onTurnEnd = { record = $0 }
        await turns.press()
        await until { record != nil }
        await c.waitUntilIdle()
        #expect(log.confirmed == [["remove", "milk"], ["remove", "eggs"], ["remove", "bread"]])
    }

    @Test func aTurnAnsweredOnlyByASaidLineDropsTheBatch() async throws {
        let list = try ListApp()
        let model = ScriptedModel(Self.threeRemoves + [[.text("Yes to what?")]])
        let log = ConfirmLog()
        let (c, turns, listener) = desk(model, list, log: log)
        await talk(c, turns, listener, "Remove milk, eggs and bread.")
        let r = await talk(c, turns, listener, "Heron, yes.")
        #expect(r?.reply == "Heron isn't open.")
        #expect(c.instances.held == nil)
        await talk(c, turns, listener, "Yes.")
        #expect(log.confirmed.isEmpty)
        #expect(list.list == ["milk", "eggs", "bread", "gym"])
    }

    /// Edge: a call held late, by a turn he stopped while its tool was still running, joins the batch still waiting
    /// in the table when it is the same app's, so his next plain yes reruns both. A late hold in another app's
    /// instance replaces the batch (AppInstances.hold): one batch per Voice Layer.
    @Test func aLateHoldFromAStoppedTurnJoinsTheWaitingBatch() async throws {
        let list = try ListApp()
        let model = ScriptedModel([[listCall(["remove", "milk"], id: "a")], [listCall(["remove", "eggs"], id: "b")],
                                   [.text("Remove milk and eggs?")], [.text("They're gone.")]])
        let log = ConfirmLog()
        let (c, turns, listener) = desk(model, list, log: log)
        let gate = Gate()
        let real = c.runTool
        c.runTool = { command, args, folder, confirm in
            guard args == ["remove", "eggs"], confirm.value == "ask" else { return await real(command, args, folder, confirm) }
            await gate.wait()
            // Run detached, so the Stop's cancellation cannot reach it: this edge is a tool that answers "held" after
            // he pressed Stop.
            return await Task.detached { await real(command, args, folder, confirm) }.value
        }
        listener.transcript = "Remove milk and eggs."
        await turns.press()
        await turns.press()
        await until { c.instances.held?.calls.count == 1 && gate.waiting == 1 }
        await c.press()  // Stop while the eggs call runs
        await c.waitUntilIdle()
        // His next turn starts; the stopped turn's call is held only now, while he talks.
        listener.transcript = "Yes."
        var record: TurnRecord?
        c.onTurnEnd = { record = $0 }
        await turns.press()
        #expect(c.phase == .hearing)
        gate.open()
        await until { c.instances.held?.calls.count == 2 }
        #expect(c.instances.held?.calls.map(\.args) == [["remove", "milk"], ["remove", "eggs"]])
        await turns.press()
        await until { record != nil }
        await c.waitUntilIdle()
        #expect(log.confirmed == [["remove", "milk"], ["remove", "eggs"]])
        #expect(list.list == ["bread", "gym"])
        #expect(c.instances.held == nil)

        // Another app's late hold replaces the waiting batch rather than joining it.
        let other = try ListApp()
        let held = try #require(await AppToolTurn(list.app).answer(
            ToolCall(id: "c", name: HostApp.toolName, arguments: #"{"args":["remove","gym"]}"#)).record?.held)
        let mine = try #require(c.instances.apps[Self.listID])
        c.instances.hold(held, in: mine)
        let elsewhere = c.instances.instance(handed: other.app)
        c.instances.hold(held, in: elsewhere)
        #expect(c.instances.held?.instance === elsewhere && c.instances.held?.calls.count == 1)
    }

    /// Edge: at level 3 he talks while his previous turn is still being written down; that turn is kept in memory
    /// with no choice and no reply, which is no turn with words, so the batch waits for the turn that interrupted it.
    @Test func aTurnCutWhileItIsWrittenDownLeavesTheBatchForTheInterruptingTurn() async throws {
        let list = try ListApp()
        let model = ScriptedModel(Self.threeRemoves + [[.text("Hm?")]])
        let watcher = InterruptWatcher(["Yes.", "Never mind."])
        let log = ConfirmLog()
        let (c, turns, listener) = desk(model, list, log: log, watcher: watcher)
        await talk(c, turns, listener, "Remove milk, eggs and bread.")
        c.setLevel(.interrupt)
        await turns.press()
        await until { c.phase == .waiting }
        watcher.hear(.started)
        await until { c.phase == .hearing }
        watcher.hold = true
        watcher.hear(.ended)
        await until { c.phase == .thinking }
        watcher.hear(.started)  // the first sentence is still being written down
        await until { c.phase == .hearing }
        watcher.release()
        await until { !c.instances.plain.memory.exchanges.isEmpty }
        #expect(c.instances.plain.memory.exchanges == [.init(said: "Yes.", reply: nil)])
        #expect(c.instances.held?.calls.count == 3)
        // The interrupting turn has words, in the plain conversation: it settles the batch, which drops it.
        var record: TurnRecord?
        c.onTurnEnd = { record = $0 }
        watcher.hear(.ended)
        await until { record != nil }
        #expect(c.instances.held == nil)
        #expect(log.confirmed.isEmpty)
    }
}

/// Holds a tool run until the test opens it.
@MainActor
final class Gate {
    private var open_ = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    var waiting: Int { waiters.count }
    func wait() async {
        if open_ { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func open() {
        open_ = true
        let w = waiters; waiters = []; w.forEach { $0.resume() }
    }
}

/// The shared rule's side of the agreement: the variable, the held status, its line, and the rerun.
@Suite struct HeldCallRuleTests {
    /// A script that prints the VOICE_LAYER_CONFIRM it sees, and holds `remove` under ask.
    func confirmScript() throws -> (HostApp, URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("voice-confirm-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let script = folder.appendingPathComponent("confirm")
        try """
        #!/bin/sh
        echo "VOICE_LAYER_CONFIRM=${VOICE_LAYER_CONFIRM-unset}"
        [ "$1" = remove ] && [ "$VOICE_LAYER_CONFIRM" = ask ] && exit 10
        exit 0
        """.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let app = HostApp(name: "confirm", tools: [.init(name: "confirm", command: script.path, about: "prints it")], folder: folder)
        return (app, folder)
    }

    func toolCall(_ args: [String]) -> ToolCall {
        let json = String(data: try! JSONSerialization.data(withJSONObject: ["args": args]), encoding: .utf8)!
        return ToolCall(id: "c", name: HostApp.toolName, arguments: json)
    }

    @Test func aScriptSeesAskOnANormalCallAndYesOnlyOnAConfirmedRerun() async throws {
        let (app, folder) = try confirmScript()
        defer { try? FileManager.default.removeItem(at: folder) }
        let turn = AppToolTurn(app)
        let (_, show) = await turn.answer(toolCall(["show"]))
        #expect(show?.outcome == .ran)
        #expect(show?.result?.stdout == "VOICE_LAYER_CONFIRM=ask\n")
        let (text, remove) = await turn.answer(toolCall(["remove"]))
        #expect(remove?.outcome == .held)
        #expect(text == "held until he says yes: VOICE_LAYER_CONFIRM=ask")
        let held = try #require(remove?.held)
        let (_, rerun) = await turn.confirm(held)
        #expect(rerun.outcome == .confirmed)
        #expect(rerun.result?.stdout == "VOICE_LAYER_CONFIRM=yes\n")
        // CommandRunner on its own defaults to ask.
        let plain = await CommandRunner.run(app.tools[0].command, ["show"], in: folder)
        #expect(plain.stdout == "VOICE_LAYER_CONFIRM=ask\n")
    }

    @Test func status10UnderYesIsFailed() async throws {
        let list = try ListApp()
        let turn = AppToolTurn(list.app) { _, _, _, _ in CommandResult(status: 10, stdout: "remove milk\n") }
        let (text, record) = await turn.answer(toolCall(["remove", "milk"]))
        #expect(text == "held until he says yes: remove milk")
        let (again, rerun) = await turn.confirm(try #require(record?.held))
        #expect(again.hasPrefix(CommandResult.failedLine + "\nexit status: 10\n"))
        #expect(rerun.outcome == .confirmed && rerun.result?.succeeded == false)
    }

    @Test func status10WithEmptyStdoutGetsTheFallbackLine() async throws {
        let list = try ListApp()
        let turn = AppToolTurn(list.app) { _, _, _, _ in CommandResult(status: 10, stdout: " \n\n", stderr: "ignored") }
        let (text, record) = await turn.answer(toolCall(["remove", "milk", "eggs"]))
        #expect(text == "held until he says yes: list remove milk eggs")
        #expect(record?.line == "list remove milk eggs")
    }

    @Test func aHeldLineIsItsFirstNonEmptyLineTrimmedTo200Characters() async throws {
        let list = try ListApp()
        let long = String(repeating: "x", count: 300)
        let turn = AppToolTurn(list.app) { _, _, _, _ in CommandResult(status: 10, stdout: "\n  \(long)  \nsecond\n") }
        let (_, record) = await turn.answer(toolCall(["remove", "milk"]))
        #expect(record?.line == String(repeating: "x", count: 200))
    }

    @Test func aTimedOutOrFailedStartIsNotHeld() async throws {
        let list = try ListApp()
        for r in [CommandResult(status: 10, timedOut: true), CommandResult(status: 10, failure: "no")] {
            let turn = AppToolTurn(list.app) { _, _, _, _ in r }
            let (_, record) = await turn.answer(toolCall(["remove", "milk"]))
            #expect(record?.outcome == .ran && record?.held == nil)
        }
    }

    @Test func aLoggedHeldCallIsHeldAgainOnlyForAToolOfTheApp() throws {
        let list = try ListApp()
        let turn = AppToolTurn(list.app)
        let logged = ToolCallRecord(tool: "list", args: ["remove", "milk"], outcome: .held, line: "remove milk")
        let held = try #require(turn.held(from: logged))
        // The app's program and folder, never the log's.
        #expect(held.command == list.app.tools[0].command && held.folder == list.app.folder)
        #expect(held.args == ["remove", "milk"] && held.line == "remove milk")
        #expect(turn.held(from: ToolCallRecord(tool: "other", args: ["x"], outcome: .held, line: "x")) == nil)
        #expect(turn.held(from: ToolCallRecord(tool: "list", args: ["x"], outcome: .ran)) == nil)
    }
}

@Suite struct PlainYesTests {
    @Test(arguments: ["Yes.", "yes", "Yeah, do it.", "Yep!", "Sure.", "Okay.", "OK", "O.K.", "Go ahead.",
                      "Yes please.", "Yes, yes.", "Yeah, go ahead, do it.", "Please do it."])
    func aPlainYes(_ said: String) { #expect(Consent.isPlainYes(said)) }

    @Test(arguments: ["", "No.", "Do not delete them.", "Okay, no, keep the gym.", "Sure, except the dentist.",
                      "Run the list again.", "Yeah, but not the dentist.", "Yes to milk only.", "Go.", "Do.",
                      "Remove them.", "Yes?  No."])
    func notAPlainYes(_ said: String) { #expect(!Consent.isPlainYes(said)) }
}

/// With Claude: Claude Code's calls run in voice-tools by the same rule, its held calls are read back at the end of
/// Claude's turn, and the rerun after his yes is Voice's.
@Suite(.serialized) struct ClaudeConfirmTests {
    static let listSample = samplesFolder.appendingPathComponent("list/voice-layer.json")

    @Test func theToolServerHoldsARemoveLogsItAndLeavesTheListAsItWas() throws {
        let server = try ToolServer(sample: Self.listSample)
        let list = HostApp.workFolder(of: server.config).appendingPathComponent("list.txt")
        try "milk\neggs\nbread\n".write(to: list, atomically: true, encoding: .utf8)
        try server.startTurn(1)
        #expect(try server.call(["args": ["remove", "milk", "eggs", "bread"]]) == "held until he says yes: remove milk, eggs, bread")
        #expect(try String(contentsOf: list, encoding: .utf8) == "milk\neggs\nbread\n")
        #expect(try server.call(["args": ["show"]]) == "exit status: 0\nstdout:\nmilk\neggs\nbread\n\nstderr:\n")
        let log = server.log
        #expect(log.map { $0["outcome"] as? String } == ["held", "ran"])
        #expect(log[0]["line"] as? String == "remove milk, eggs, bread")
        #expect(log[0]["exit"] as? Int == 10)
        #expect(log[0]["args"] as? [String] == ["remove", "milk", "eggs", "bread"])
        #expect(log[0]["command"] as? String == samplesFolder.appendingPathComponent("list/voice-list").path)
        #expect(log[0]["folder"] as? String == HostApp.workFolder(of: server.config).path)
        #expect(log[1]["line"] == nil)
    }

    @Test func claudeCodeModelYieldsTheTurnsRecordsFromTheServersLog() async throws {
        let server = try ToolServer(sample: Self.listSample)
        try "milk\neggs\n".write(to: HostApp.workFolder(of: server.config).appendingPathComponent("list.txt"),
                                  atomically: true, encoding: .utf8)
        try server.startTurn(1)
        _ = try server.call(["args": ["remove", "milk"]])
        _ = try server.call(["args": ["show"]])
        // A line of another turn, which this turn's records leave out.
        try server.startTurn(7)
        _ = try server.call(["args": ["remove", "eggs"]])
        let logFile = server.session.appendingPathComponent("tools.jsonl")
        let app = try HostApp.load(server.config)
        let box = Sandbox()
        let model = ClaudeCodeModel(model: "claude-haiku-5-5", systemPrompt: app.systemPrompt("S"), config: server.config,
                                    claude: fakeClaude, sessionsRoot: box.root,
                                    toolServer: URL(fileURLWithPath: "/opt/voice/voice-tools"), keepFolders: true)
        var events: [ModelEvent] = []
        for try await e in model.reply(to: [ChatMessage(.system, app.systemPrompt("S")), ChatMessage(.user, "TOOLS:" + logFile.path)],
                                       tools: [app.tool]) {
            events.append(e)
        }
        let records = events.compactMap { e -> [ToolCallRecord]? in if case .toolRecords(let r) = e { return r }; return nil }
        #expect(records.count == 1)
        #expect(records.first == [ToolCallRecord(tool: "list", args: ["remove", "milk"], outcome: .held, line: "remove milk"),
                                  ToolCallRecord(tool: "list", args: ["show"], outcome: .ran)].enumerated().map { i, r in
            var r = r
            r.result = CommandResult(status: i == 0 ? 10 : 0)
            return r
        })
        // The records come last, after the words.
        if case .toolRecords = events.last {} else { Issue.record("the records were not the turn's last event") }
        // Claude is told what to do with a held command.
        let argv = box.log.launches.last?.fields["argv"] as? [String] ?? []
        let prompt = argv.firstIndex(of: "--system-prompt").map { argv[$0 + 1] } ?? ""
        #expect(prompt.contains(HostApp.heldSentence))
        #expect(HostApp.heldSentence == "When a command answers that it is held, do not run it again, and end the reply with one short question that covers every held command; never say it was done.")
    }

    @MainActor
    @Test func aConfirmedTurnRerunsInVoiceAndContinuesTheSameClaudeSession() async throws {
        let list = try ListApp(["milk", "eggs"])
        let box = Sandbox()
        let instances = AppInstances { app in
            ClaudeCodeModel(model: "claude-haiku-5-5", systemPrompt: app?.systemPrompt("S") ?? "S", config: app?.file,
                            claude: fakeClaude, sessionsRoot: box.root,
                            toolServer: URL(fileURLWithPath: "/opt/voice/voice-tools"), keepFolders: true)
        }
        let listener = FakeListener("")
        let c = Conversation(instances: instances, systemPrompt: "S", listener: listener, speaker: FakeSpeaker())
        let log = ConfirmLog()
        c.runTool = { command, args, folder, confirm in
            log.runs.append((args, confirm.value))
            return await CommandRunner.run(command, args, in: folder, confirm: confirm)
        }
        // What voice-tools logs when Claude's remove is held in its turn 1.
        let held = list.root.appendingPathComponent("held.jsonl")
        try (#"{"turn":"1","tool":"list","args":["remove","milk"],"outcome":"held","line":"remove milk","exit":10}"# + "\n")
            .write(to: held, atomically: true, encoding: .utf8)
        func turn(_ text: String) async -> TurnRecord? {
            listener.transcript = text
            var record: TurnRecord?
            c.onTurnEnd = { record = $0 }
            await c.talk(attaching: list.app)
            await c.press()
            await until({ record != nil })
            if record == nil { Issue.record("the turn \(text.prefix(20).debugDescription) ended with no record in 10 s") }
            await c.waitUntilIdle()
            return record
        }
        let first = await turn("TOOLS:" + held.path)
        #expect(first?.toolCalls.map(\.outcome) == [.held])
        #expect(c.instances.held?.calls.map(\.args) == [["remove", "milk"]])
        #expect(log.runs.isEmpty)
        let yes = await turn("Yes.")
        #expect(log.confirmed == [["remove", "milk"]])
        #expect(list.list == ["eggs"])
        #expect(yes?.toolCalls.map(\.outcome) == [.confirmed])
        _ = await turn("Thanks.")
        let fake = box.log
        // Every turn went to one session, in order: the app's (the plain conversation's, launched too, was sent
        // nothing). A failure prints the stand-in's log: which session each turn went to, and what was launched.
        let app = try #require(fake.inputs.first?.session, "\(fake.timeline)")
        #expect(fake.inputs.map(\.session) == [app, app, app], "\(fake.timeline)")
        let sessions = Set(fake.inputs.map(\.session))
        #expect(sessions.count == 1)
        let sent = fake.sent(to: app)
        // All three turns went to the one Claude Code beside the app: the confirmed turn's block is part of his
        // message, and memory keeps it, so the next turn still continues the session.
        try #require(sent.count == 3, "\(fake.timeline)")
        #expect(sent[1].hasPrefix("Yes.\n\nRan after his yes:\n\nexit status: 0\nstdout:\nremoved milk\n"))
        #expect(sent[2] == "Thanks.")
        #expect(fake.launches.count == 2, "\(fake.timeline)")
    }
}
