// What this is for: the headless Voice Layer (voice-serve) a client reaches with text: a turn sent for a named app,
// its reply fetched one sentence at a time. Driven with stand-in models and the list sample; no network.
import Foundation
import Testing
@testable import VoiceCore

/// An apps folder holding the list sample under each of `ids`, removed afterwards; with `voice` false the sample is
/// made a version 3 config with its voice off.
final class ServeApps {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("voice-serve-\(UUID().uuidString)")
    var folder: URL { root.appendingPathComponent("apps") }

    init(_ ids: [String], voice: Bool = true) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var text = try sampleConfig("list")
        if !voice {
            precondition(text.contains("\"version\": 2,"))
            text = text.replacingOccurrences(of: "\"version\": 2,", with: "\"version\": 3,\n  \"voice\": false,")
        }
        for id in ids {
            let config = folder.appendingPathComponent("\(id).json")
            try text.write(to: config, atomically: true, encoding: .utf8)
            try FileManager.default.createDirectory(at: HostApp.workFolder(of: config), withIntermediateDirectories: true)
        }
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    func list(_ id: String) -> [String] {
        let file = HostApp.workFolder(of: folder.appendingPathComponent("\(id).json")).appendingPathComponent("list.txt")
        return ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    func setList(_ id: String, _ items: [String]) throws {
        let file = HostApp.workFolder(of: folder.appendingPathComponent("\(id).json")).appendingPathComponent("list.txt")
        try items.map { $0 + "\n" }.joined().write(to: file, atomically: true, encoding: .utf8)
    }
}

/// A model that streams its pieces only as the test releases them, so a test can see a sentence fetched while the
/// reply is still being written.
final class GatedModel: LanguageModel, @unchecked Sendable {
    let pieces: [String]
    private var released = 0
    private var waiter: CheckedContinuation<Void, Never>?
    private let lock = NSLock()
    init(_ pieces: [String]) { self.pieces = pieces }

    func release() {
        lock.lock()
        released += 1
        let w = waiter
        waiter = nil
        lock.unlock()
        w?.resume()
    }

    private func wait(for n: Int) async {
        await withCheckedContinuation { c in
            lock.lock()
            if released >= n { lock.unlock(); c.resume() } else { waiter = c; lock.unlock() }
        }
    }

    func reply(to messages: [ChatMessage], tools: [ToolSpec]) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { c in
            Task {
                for (i, p) in self.pieces.enumerated() {
                    await self.wait(for: i + 1)
                    c.yield(.text(p))
                }
                c.finish()
            }
        }
    }
}

@MainActor
@Suite struct HeadlessVoiceTests {
    static let list = "com.example.List"
    static let notes = "com.example.Notes"

    func voice(_ apps: ServeApps, bound: Duration = .seconds(60), _ model: @escaping (String) -> any LanguageModel) -> HeadlessVoice {
        let v = HeadlessVoice(appsFolder: apps.folder, systemPrompt: "S", bound: bound) { app in
            model(app?.file?.deletingPathExtension().lastPathComponent ?? "plain")
        }
        v.log = { _ in }
        v.start()
        return v
    }

    /// Every sentence of a turn, then whether it ended.
    func all(_ v: HeadlessVoice, _ turn: String) async -> [String] {
        var out: [String] = []
        while case .sentence(let s) = await v.sentence(turn: turn, out.count) { out.append(s) }
        return out
    }

    @Test func sentenceZeroIsAnsweredBeforeTheReplyIsFinished() async throws {
        let apps = try ServeApps([Self.list])
        let model = GatedModel(["One. ", "Two. ", "Three."])
        let v = voice(apps) { _ in model }
        let turn = await v.send(app: Self.list, words: "Count.")
        model.release()
        model.release()  // "Two. " begins: "One." is complete
        #expect(await v.sentence(turn: turn, 0) == .sentence("One."))
        #expect(v.conversation.state != .idle)  // the stand-in has not finished
        model.release()
        #expect(await v.sentence(turn: turn, 1) == .sentence("Two."))
    }

    @Test func sentencesComeInOrderThenTheEnd() async throws {
        let apps = try ServeApps([Self.list])
        let v = voice(apps) { _ in FakeModel(["One. ", "Two. ", "Three."], delay: .milliseconds(5)) }
        let turn = await v.send(app: Self.list, words: "Count.")
        #expect(await all(v, turn) == ["One.", "Two.", "Three."])
        #expect(await v.sentence(turn: turn, 3) == .end)
        #expect(await v.sentence(turn: turn, 7) == .end)
        #expect(HeadlessVoice.Answer.end.json == #"{"end":true}"#)
        #expect(HeadlessVoice.Answer.sentence("Hi.").json == #"{"sentence":"Hi."}"#)
    }

    /// voice-serve hands its sentences to a client that speaks or shows them itself, so an app whose config turns
    /// Voice's voice off still gets every sentence.
    @Test func anAppWithItsVoiceOffStillGetsItsSentences() async throws {
        let apps = try ServeApps([Self.list], voice: false)
        #expect(try HostApp.load(apps.folder.appendingPathComponent("\(Self.list).json")).speaks == false)
        let v = voice(apps) { _ in FakeModel(["One. ", "Two."], delay: .milliseconds(5)) }
        let turn = await v.send(app: Self.list, words: "Count.")
        #expect(await all(v, turn) == ["One.", "Two."])
    }

    @Test func twoAppsKeepSeparateMemories() async throws {
        let apps = try ServeApps([Self.list, Self.notes])
        let v = voice(apps) { id in FakeModel(["Hello from \(id)."]) }
        let listInstance = try #require(v.instances.apps[Self.list])
        let first = await v.send(app: Self.list, words: "I'm Sam.")
        _ = await all(v, first)
        let second = await v.send(app: Self.notes, words: "I'm Ana.")
        _ = await all(v, second)
        // The Notes turn did not end the List conversation.
        #expect(v.instances.apps[Self.list] === listInstance)
        #expect(!listInstance.ended)
        #expect(listInstance.memory.exchanges == [.init(said: "I'm Sam.", reply: "Hello from com.example.List.")])
        #expect(v.instances.apps[Self.notes]?.memory.exchanges == [.init(said: "I'm Ana.", reply: "Hello from com.example.Notes.")])
    }

    @Test func anAppWithNoFileGetsTheOneRefusalSentence() async throws {
        let apps = try ServeApps([Self.list])
        let v = voice(apps) { _ in FakeModel(["Should not be asked."]) }
        let turn = await v.send(app: "com.example.Brindle", words: "What's on today?")
        #expect(await all(v, turn) == ["No Voice Layer file for com.example.Brindle on the server."])
        #expect(await v.sentence(turn: turn, 1) == .end)
        #expect(v.instances.plain.memory.exchanges.isEmpty)
    }

    @Test func aTurnSentWhileOneRunsGetsTheBusySentence() async throws {
        let apps = try ServeApps([Self.list])
        let model = GatedModel(["One. ", "Two."])
        let v = voice(apps) { _ in model }
        let first = await v.send(app: Self.list, words: "Count.")
        let second = await v.send(app: Self.list, words: "And again.")
        #expect(await all(v, second) == ["Still answering the last one."])
        model.release()
        model.release()
        // The running turn is kept and finishes.
        #expect(await all(v, first) == ["One.", "Two."])
    }

    @Test func aTurnWithNoSentenceForTheBoundEndsWithTheFailureLine() async throws {
        let apps = try ServeApps([Self.list])
        // Its first reply stays open with no words until it is cancelled; the next one ends at once, with none.
        let silent = FakeModel([], holdOpen: true)
        let v = voice(apps, bound: .milliseconds(300)) { _ in silent }
        let turn = await v.send(app: Self.list, words: "Hello?")
        #expect(await all(v, turn) == ["That didn't work."])
        #expect(await v.sentence(turn: turn, 1) == .end)
        // The slot is free: the next turn runs, not the busy line.
        await v.conversation.waitUntilIdle()
        v.bound = .seconds(60)  // so it ends by its own empty reply, never by the bound
        let next = await v.send(app: Self.list, words: "Hello?")
        #expect(await v.sentence(turn: next, 0) == .end)
        #expect(silent.cancelled)
    }

    @Test func anUnknownTurnAnswers404() async throws {
        let apps = try ServeApps([Self.list])
        let v = voice(apps) { _ in FakeModel(["Hi."]) }
        #expect(await v.sentence(turn: "nope", 0) == .unknown)
        #expect(HeadlessVoice.Answer.unknown.status == 404)
        // A turn replaced by the next one is unknown too.
        let first = await v.send(app: Self.list, words: "One.")
        _ = await all(v, first)
        _ = await v.send(app: Self.list, words: "Two.")
        #expect(await v.sentence(turn: first, 0) == .unknown)
    }

    @Test func aToolNotInTheAppsFileIsTurnedAwayUnrun() async throws {
        let apps = try ServeApps([Self.list])
        let json = #"{"tool": "rm", "args": ["-rf", "/tmp/x"]}"#
        let model = ScriptedModel([[.toolCall(ToolCall(id: "a", name: HostApp.toolName, arguments: json))],
                                   [.text("I can't do that.")]])
        let v = voice(apps) { _ in model }
        let log = RunLog()
        v.conversation.runTool = { _, args, _, _ in log.runs.append(args); return CommandResult(status: 0) }
        let turn = await v.send(app: Self.list, words: "Delete everything.")
        #expect(await all(v, turn) == ["I can't do that."])
        #expect(log.runs.isEmpty)
        #expect(model.requests[1].last?.content.hasPrefix("not run:") == true)
    }

    @Test func aHeldCallRunsOnAFollowingYes() async throws {
        let apps = try ServeApps([Self.list])
        try apps.setList(Self.list, ["milk", "eggs", "gym"])
        let model = ScriptedModel([[listCall(["remove", "milk", "eggs"])], [.text("Remove milk and eggs?")],
                                   [.text("Done.")]])
        let v = voice(apps) { _ in model }
        let ask = await v.send(app: Self.list, words: "Remove milk and eggs.")
        #expect(await all(v, ask) == ["Remove milk and eggs?"])
        #expect(apps.list(Self.list) == ["milk", "eggs", "gym"])
        let yes = await v.send(app: Self.list, words: "Yes.")
        #expect(await all(v, yes) == ["Done."])
        #expect(apps.list(Self.list) == ["gym"])
    }
}
