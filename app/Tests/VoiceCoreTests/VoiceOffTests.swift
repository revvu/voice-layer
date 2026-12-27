import Foundation
import Testing
@testable import VoiceCore
@testable import VoiceUI

/// An app whose config turns its voice off (version 3, "voice": false): the goal of the attach part says false shows
/// the reply as text only, and V27 draws it in the pill and the window, there 8 seconds after the turn or until the
/// next tap.
@MainActor
@Suite struct VoiceOffTests {
    static let quietApp = HostApp(name: "Kestrel", tools: dateApp.tools, folder: URL(fileURLWithPath: "/tmp"), speaks: false)

    func turn(_ c: Conversation, _ app: HostApp) async -> TurnRecord? {
        var record: TurnRecord?
        c.onTurnEnd = { record = $0 }
        await c.talk(attaching: app)
        await c.press()
        await until { record != nil }
        await c.waitUntilIdle()
        return record
    }

    @Test func aVoiceOffReplyIsShownAndNothingIsSpoken() async throws {
        let speaker = FakeSpeaker()
        let c = Conversation(model: FakeModel(["Added milk, eggs and bread. ", "Your list has seven things on it now."]),
                             systemPrompt: "S", listener: FakeListener("Add milk, eggs and bread."), speaker: speaker)
        var states: [TurnState] = []
        c.onState = { states.append($0) }
        let r = try #require(await turn(c, Self.quietApp))
        #expect(speaker.said.isEmpty)
        #expect(c.shownReply == .init(app: "Kestrel", text: "Added milk, eggs and bread. Your list has seven things on it now."))
        #expect(r.reply == "Added milk, eggs and bread. Your list has seven things on it now.")
        // The first shown sentence moves the turn to speaking as a voice's first sound does, and times it.
        #expect(states == [.listening, .thinking, .speaking, .idle])
        #expect(r.times.firstAudio != nil)
        #expect(c.memory.exchanges.last?.reply == r.reply)
    }

    @Test func theShownReplyGoesAfterItsTimeOrAtTheNextTurn() async throws {
        let c = Conversation(model: FakeModel(["Done."]), systemPrompt: "S", listener: FakeListener("Add milk."),
                             speaker: FakeSpeaker())
        #expect(c.shownFor == 8)
        c.shownFor = 0.05
        let first = await turn(c, Self.quietApp)
        #expect(first?.reply == "Done.")
        await until { c.shownReply == nil }
        #expect(c.shownReply == nil)

        c.shownFor = 60
        _ = await turn(c, Self.quietApp)
        #expect(c.shownReply?.text == "Done.")
        await c.talk(attaching: Self.quietApp)
        #expect(c.shownReply == nil)
        await c.press()
        await c.waitUntilIdle()
    }

    /// A version 2 file, and version 3 with voice true, speak as before and show nothing.
    @Test func aSpeakingAppSpeaksAndShowsNothing() async throws {
        for app in [dateApp, HostApp(name: "Kestrel", tools: dateApp.tools, folder: URL(fileURLWithPath: "/tmp"), speaks: true)] {
            let speaker = FakeSpeaker()
            let c = Conversation(model: FakeModel(["Done."]), systemPrompt: "S", listener: FakeListener("Add milk."), speaker: speaker)
            _ = await turn(c, app)
            #expect(speaker.said == ["Done."])
            #expect(c.shownReply == nil)
        }
    }

    @Test func stopKeepsWhatWasShown() async throws {
        let c = Conversation(model: FakeModel(["One. ", "Two. ", "Three."], delay: .milliseconds(30), holdOpen: true),
                             systemPrompt: "S", listener: FakeListener("Count."), speaker: FakeSpeaker())
        var record: TurnRecord?
        c.onTurnEnd = { record = $0 }
        await c.talk(attaching: Self.quietApp)
        await c.press()
        await until { c.shownReply?.text == "One. Two." }
        c.stopReply()
        await until { record != nil }
        #expect(record?.stopped == true)
        #expect(record?.reply == "One. Two. …")
    }

    // MARK: - What the pill and the window show (V27)

    @Test func thePillShowsAShownReplyOnlyWhereItWouldOtherwiseBeHidden() {
        let reply = Conversation.ShownReply(app: "Kestrel", text: "Done.")
        #expect(PillContent(conversation: .speaking, dictation: .idle, notice: false, reply: reply) == .reply(app: "Kestrel", text: "Done."))
        #expect(PillContent(conversation: .idle, dictation: .idle, notice: false, reply: reply) == .reply(app: "Kestrel", text: "Done."))
        #expect(PillContent(conversation: .listening, dictation: .idle, notice: false, reply: reply) == .turn(.listening))
        #expect(PillContent(conversation: .idle, dictation: .recording, notice: false, reply: reply) == .dictation(.listening))
    }

    @Test func aReplysPanelHoldsTheLargestReplyPillUnderTheMenuBar() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let visible = CGRect(x: 0, y: 0, width: 1512, height: 944)
        let f = ListeningPill.panelFrame(screen: screen, visible: visible, safeTop: 38, thickness: 24,
                                         content: .reply(app: "Kestrel", text: "Done."))
        // 480 wide and 1 + 8 + 16 + 2 + 3 × 18 + 8 + 1 = 90 tall, with the 24 margin round it; its top 8 under the bar.
        #expect(f == CGRect(x: 492, y: 944 - 8 - 90 - 24, width: 528, height: 138))
    }
}
