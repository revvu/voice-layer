import Foundation
import Testing
@testable import VoiceCore

/// A conversation Voice emptied (a model change, or an app's config change) says so aloud: its next reply opens with
/// one line, never remembered. A fresh start by his own rule (an app's launch, Voice's start) says nothing.
/// Driven through AppInstancesTests' rig, as the app drives it.
@MainActor
@Suite struct FreshStartTests {
    typealias Rig = AppInstancesTests.Rig
    static let modelLine = InstanceReason.modelChange.freshLine(app: nil)!
    static let dateLine = InstanceReason.configChange.freshLine(app: "date")!

    func said(_ m: ScriptedModel) -> [String] { (m.requests.last ?? []).dropFirst().map(\.content) }

    @Test func theLinesReadAsPrepWroteThem() {
        #expect(Self.modelLine == "Fresh start: the model changed.")
        #expect(Self.dateLine == "Fresh start: date's config changed.")
        for r in [InstanceReason.launch, .quit, .voiceStart, .firstTurn] { #expect(r.freshLine(app: "date") == nil) }
    }

    @Test func aModelChangeOpensEachEmptiedConversationsNextReplyWithTheLineOnce() async {
        let r = Rig()
        r.running = ["a", "b"]
        r.instances.reconcile(running: r.running, reason: .voiceStart)
        await r.turn(in: "a", "My cat is called Pip.")
        await r.turn(in: nil, "Hello.")
        r.instances.restart(makeModel: { _ in ScriptedModel([]) })
        // Nothing is said at the change itself.
        #expect(r.speaker.said == ["Reply to: Hello."])

        let a = await r.turn(in: "a", "What is my cat called?")
        #expect(r.speaker.said == [Self.modelLine, "Reply to: What is my cat called?"])
        #expect(said(a) == ["What is my cat called?"])
        #expect(r.instance("a")?.memory.exchanges == [Memory.Exchange(said: "What is my cat called?", reply: "Reply to: What is my cat called?")])

        let plain = await r.turn(in: nil, "Hi again.")
        #expect(r.speaker.said == [Self.modelLine, "Reply to: Hi again."])
        #expect(said(plain) == ["Hi again."])
        #expect(r.instances.plain.memory.exchanges.map(\.reply) == ["Reply to: Hi again."])

        // A second reply after the line has none.
        let again = await r.turn(in: "a", "And the dog?")
        #expect(r.speaker.said == ["Reply to: And the dog?"])
        #expect(said(again) == ["What is my cat called?", "Reply to: What is my cat called?", "And the dog?"])
    }

    @Test func aModelChangeGivesAConversationThatHeldNothingNoLine() async {
        let r = Rig()
        r.running = ["a", "b"]
        r.instances.reconcile(running: r.running, reason: .voiceStart)
        await r.turn(in: "a", "One.")
        r.instances.restart(makeModel: { _ in ScriptedModel([]) })
        await r.turn(in: "b", "Two.")
        #expect(r.speaker.said == ["Reply to: Two."])
        await r.turn(in: nil, "Three.")
        #expect(r.speaker.said == ["Reply to: Three."])
    }

    @Test func aConfigChangeOpensOnlyThatAppsNextReplyWithItsLine() async {
        let r = Rig()
        r.running = ["a", "b"]
        r.instances.reconcile(running: r.running, reason: .voiceStart)
        await r.turn(in: "a", "My cat is called Pip.")
        await r.turn(in: "b", "What day is it?")
        r.files["a"] = .app(HostApp(name: "date", tools: [.init(name: "date", command: "/bin/date", about: "A new about.")], folder: URL(fileURLWithPath: "/tmp")))
        let a = await r.turn(in: "a", "What is my cat called?")
        #expect(r.speaker.said == [Self.dateLine, "Reply to: What is my cat called?"])
        #expect(said(a) == ["What is my cat called?"])
        #expect(r.instance("a")?.memory.exchanges.map(\.reply) == ["Reply to: What is my cat called?"])
        await r.turn(in: "b", "And tomorrow?")
        #expect(r.speaker.said == ["Reply to: And tomorrow?"])
        await r.turn(in: nil, "Hello.")
        #expect(r.speaker.said == ["Reply to: Hello."])
    }

    @Test func anAppThatQuitsAndLaunchesAgainStartsFreshWithNoLine() async {
        let r = Rig()
        r.running = ["a"]
        r.instances.launched("a")
        await r.turn(in: "a", "My cat is called Pip.")
        r.running = []
        r.instances.reconcile(running: r.running, reason: .quit)
        r.running = ["a"]
        r.instances.launched("a")
        await r.turn(in: "a", "What is my cat called?")
        #expect(r.speaker.said == ["Reply to: What is my cat called?"])
    }

    /// The line is spoken while the model thinks, so it fills the wait: it is said before any reply text arrives.
    /// Stopped after the line and one sentence, the remembered reply is that sentence alone.
    @Test func aReplyStoppedAfterTheLineRemembersOnlyItsOwnSentences() async {
        let r = Rig()
        r.running = ["a"]
        r.instances.launched("a")
        await r.turn(in: "a", "My cat is called Pip.")
        r.instances.restart(makeModel: { _ in ScriptedModel([]) })
        r.speaker.hold = true
        r.front = "a"
        r.listener.transcript = "Tell me a story."
        await r.turns.hotkey()
        let model = r.instance("a")!.model as! ScriptedModel
        model.passes = [[.text("Once upon a time. There was a cat.")]]
        await r.turns.hotkey()
        await until { r.speaker.said.count == 3 }
        #expect(r.speaker.said == [Self.modelLine, "Once upon a time.", "There was a cat."])
        r.speaker.playOne()
        r.speaker.playOne()
        #expect(r.speaker.spoken == [Self.modelLine, "Once upon a time."])
        r.conversation.stopReply()
        #expect(r.instance("a")?.memory.exchanges == [Memory.Exchange(said: "Tell me a story.", reply: "Once upon a time. …")])
    }

    @Test func aReplyStoppedWhileOnlyTheLinePlayedRemembersNoReply() async {
        let r = Rig()
        await r.turn(in: nil, "Hello.")
        r.instances.restart(makeModel: { _ in ScriptedModel([]) })
        r.speaker.hold = true
        r.front = nil
        r.listener.transcript = "Tell me a story."
        await r.turns.hotkey()
        (r.instances.plain.model as! ScriptedModel).passes = [[.text("Once upon a time.")]]
        await r.turns.hotkey()
        await until { r.speaker.said.count == 2 }
        r.speaker.playOne()
        #expect(r.speaker.spoken == [Self.modelLine])
        r.conversation.stopReply()
        #expect(r.instances.plain.memory.exchanges == [Memory.Exchange(said: "Tell me a story.", reply: nil)])
    }

    /// Level 3: he talks over a reply that opened with the line; what is remembered of it leaves the line out.
    @Test func aReplyInterruptedAfterTheLineRemembersOnlyItsOwnSentences() async {
        let r = Rig()
        await r.turn(in: nil, "Hello.")
        r.instances.restart(makeModel: { _ in ScriptedModel([]) })
        r.conversation.setLevel(.interrupt)
        (r.instances.plain.model as! ScriptedModel).passes = [[.text("Once upon a time. There was a cat.")], [.text("Fine.")]]
        r.speaker.hold = true
        await r.turns.press()
        r.watcher.transcript = "Tell me a story."
        r.watcher.hear(.started)
        await until { r.conversation.phase == .hearing }
        r.watcher.hear(.ended)
        await until { r.speaker.said.count == 3 }
        r.speaker.playOne()
        r.speaker.playOne()
        r.watcher.transcript = "Stop."
        r.watcher.hear(.started)
        await until { r.conversation.phase == .hearing }
        #expect(r.instances.plain.memory.exchanges == [Memory.Exchange(said: "Tell me a story.", reply: "Once upon a time. …")])
    }
}
