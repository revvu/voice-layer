import Foundation
import Testing
@testable import VoiceCore

/// The prototype wake mode (UserDefaults wakeMode = name): at level 2 a segment is a turn only if it opens with the
/// name of an app with a config; any other segment is dropped on the Mac, unseen, unremembered, and no model is asked.
@MainActor
@Suite struct WakeNameTests {
    static let kestrel = HostApp(name: "Kestrel", tools: [.init(name: "list", command: "/bin/echo", about: "list show prints it.")],
                                 folder: URL(fileURLWithPath: "/tmp"))
    static let heron = HostApp(name: "Heron", tools: [.init(name: "date", command: "/bin/date", about: "date prints the date.")],
                               folder: URL(fileURLWithPath: "/tmp"))

    @MainActor final class Rig {
        var running: Set<String> = ["com.example.kestrel", "finder"]
        let files: [String: HostApp] = ["com.example.kestrel": WakeNameTests.kestrel, "com.example.heron": WakeNameTests.heron]
        var lines: [String] = []
        var records: [TurnRecord] = []
        var states: [TurnState] = []
        let speaker = FakeSpeaker()
        let listener = FakeListener("")
        let watcher = FakeWatcher("")
        let instances: AppInstances
        let conversation: Conversation
        let turns: AppTurns

        init(mode: AppTurns.WakeMode? = .name, level: Level = .handsFree) async {
            instances = AppInstances { _ in ScriptedModel([]) }
            conversation = Conversation(instances: instances, systemPrompt: "S", listener: listener, speaker: speaker, watcher: watcher)
            conversation.tail = 0.05
            turns = AppTurns(conversation: conversation)
            instances.lookup = { [unowned self] id in files[id].map { .app($0) } ?? .none }
            instances.running = { [unowned self] in running }
            instances.log = { _ in }
            turns.configs = { [unowned self] in files.sorted { $0.key < $1.key }.map { .init(id: $0.key, name: $0.value.name) } }
            turns.log = { [unowned self] in lines.append($0) }
            conversation.log = { [unowned self] in lines.append($0) }
            turns.wakeMode = mode
            instances.reconcile(running: running, reason: .voiceStart)
            turns.activated("finder", .start)
            conversation.onTurnEnd = { [unowned self] in records.append($0) }
            conversation.setLevel(level)
            if level != .clickToTalk { await conversation.press() }  // the pause control, from paused: listen
            conversation.onState = { [unowned self] in states.append($0) }
        }

        func model(_ id: String?) -> ScriptedModel {
            (id.flatMap { instances.apps[$0] } ?? instances.plain).model as! ScriptedModel
        }

        /// Every model's requests, across every instance.
        var modelCalls: Int { ([instances.plain] + instances.apps.values).map { ($0.model as! ScriptedModel).requests.count }.reduce(0, +) }

        /// One hands-free segment: speech starts, he says `text`, speech ends.
        func segment(_ text: String) async {
            watcher.transcript = text
            watcher.hear(.started)
            await until { self.conversation.phase == .hearing }
            watcher.hear(.ended)
        }

        var wakeLines: [String] { lines.filter { $0.hasPrefix("Voice: wake ") } }
    }

    @Test func aSegmentOpeningWithAnAppsNameIsATurnInThatApp() async {
        let r = await Rig()
        r.model("com.example.kestrel").passes = [[.text("Added.")]]
        await r.segment("Kestrel, add milk and eggs.")
        await until { r.records.count == 1 }
        await r.conversation.waitUntilWaiting()
        #expect(r.records.first?.said == "Kestrel, add milk and eggs.")
        #expect(r.records.first?.reply == "Added.")
        #expect(r.model("com.example.kestrel").requests.count == 1)
        #expect(r.model("com.example.kestrel").tools == [["run_app"]])
        #expect(r.model(nil).requests.isEmpty)
        #expect(r.conversation.current === r.instances.apps["com.example.kestrel"])
        #expect(r.conversation.memory.exchanges.map(\.said) == ["Kestrel, add milk and eggs."])
        #expect(r.turns.activeApp == "com.example.kestrel")
        #expect(r.lines.contains("Voice: active app com.example.kestrel (name)"))
        #expect(r.states == [.thinking, .speaking, .listening])
        #expect(r.wakeLines.count == 1)
        #expect(r.wakeLines.first?.hasPrefix("Voice: wake named com.example.kestrel ") == true)
    }

    @Test func aSegmentWithNoNameIsDroppedWithoutATrace() async {
        let r = await Rig()
        await r.segment("So I was telling Sam about the zeppelin trip.")
        await until { !r.wakeLines.isEmpty }
        await until { r.conversation.phase == .waiting }
        try? await Task.sleep(for: .milliseconds(100))
        #expect(r.conversation.phase == .waiting)
        #expect(r.modelCalls == 0)
        #expect(r.records.isEmpty)
        #expect(r.instances.plain.memory.exchanges.isEmpty)
        #expect(r.instances.apps.values.allSatisfy { $0.memory.exchanges.isEmpty })
        #expect(r.speaker.said.isEmpty)
        #expect(r.states.isEmpty)  // the shown state never left listening
        #expect(r.watcher.rearmed == 1)  // speech he began while it decided is heard afresh, with no tail
        #expect(r.wakeLines.count == 1 && r.wakeLines[0].hasPrefix("Voice: wake dropped "))
        #expect(!r.lines.joined().contains("zeppelin"))  // the words are never logged
        // Listening goes on: the next named segment is a turn.
        r.model("com.example.kestrel").passes = [[.text("Done.")]]
        await r.segment("Kestrel, show the list.")
        await until { r.records.count == 1 }
        #expect(r.records.first?.reply == "Done.")
    }

    @Test func theNameMidSentenceIsNoWake() async {
        let r = await Rig()
        await r.segment("I told Kestrel's team we would be late.")
        await until { !r.wakeLines.isEmpty }
        await until { r.conversation.phase == .waiting }
        #expect(r.wakeLines.first?.hasPrefix("Voice: wake dropped ") == true)
        #expect(r.modelCalls == 0 && r.records.isEmpty && r.states.isEmpty)
    }

    @Test func aNamedAppThatIsNotOpenIsSaidSo() async {
        let r = await Rig()
        await r.segment("Heron, what's the date?")
        await until { r.records.count == 1 }
        await r.conversation.waitUntilWaiting()
        #expect(r.speaker.said == ["Heron isn't open."])
        #expect(r.modelCalls == 0)
        #expect(r.turns.activeApp == "finder")
        #expect(r.wakeLines.first?.hasPrefix("Voice: wake not open ") == true)
    }

    @Test func thePauseControlWhileDecidingDropsTheSegment() async {
        let r = await Rig()
        r.watcher.hold = true
        await r.segment("Kestrel, add milk.")
        await until { r.conversation.phase == .deciding }
        #expect(r.conversation.state == .listening)
        await r.conversation.press()  // pause
        #expect(r.conversation.phase == .idle)
        r.watcher.release()  // only now are the segment's words in
        try? await Task.sleep(for: .milliseconds(200))
        #expect(r.conversation.phase == .idle && r.modelCalls == 0 && r.records.isEmpty)
    }

    @Test func withTheModeOffEverySegmentIsATurnInThePlainConversation() async {
        let r = await Rig(mode: nil)
        await r.segment("So I was telling Sam about the trip.")
        await until { r.records.count == 1 }
        #expect(r.model(nil).requests.count == 1)
        #expect(r.wakeLines.isEmpty)
        #expect(r.states.first == .thinking)
    }

    @Test func levelThreeIgnoresTheMode() async {
        let r = await Rig(level: .interrupt)
        await r.segment("So I was telling Sam about the trip.")
        await until { r.records.count == 1 }
        #expect(r.model(nil).requests.count == 1)
        #expect(r.wakeLines.isEmpty)
    }

    @Test func levelOneIgnoresTheMode() async {
        let r = await Rig(level: .clickToTalk)
        r.listener.transcript = "So I was telling Sam about the trip."
        await r.turns.press()
        await r.turns.press()
        await r.conversation.waitUntilIdle()
        #expect(r.records.count == 1)
        #expect(r.model(nil).requests.count == 1)
        #expect(r.wakeLines.isEmpty)
    }
}
