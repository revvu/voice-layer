import Foundation
import Testing
@testable import VoiceCore
@testable import VoiceUI

/// Dictation (V18, V19): the key's states, the one-microphone rule, and what the pill and the icon show.
@MainActor
struct DictationTests {
    // MARK: - The microphone rule

    @Test func oneTakeHoldsTheMicrophone() {
        #expect(MicOwner(conversation: .idle, dictation: .idle) == .nobody)
        for s in [TurnState.listening, .thinking, .speaking] {
            #expect(MicOwner(conversation: s, dictation: .idle) == .conversation)
        }
        for d in [DictationState.recording, .writing] {
            #expect(MicOwner(conversation: .idle, dictation: d) == .dictation)
        }
        // Dictation starts only while nobody holds it.
        #expect(MicOwner.nobody.allows(.dictation))
        #expect(!MicOwner.conversation.allows(.dictation))
        #expect(!MicOwner.dictation.allows(.dictation))
        // The conversation's controls work unless dictation holds it: its own Stop and pause still work.
        #expect(MicOwner.nobody.allows(.conversation))
        #expect(MicOwner.conversation.allows(.conversation))
        #expect(!MicOwner.dictation.allows(.conversation))
    }

    // MARK: - The transitions

    @Test func aTapAtRestStartsOnlyWhileTheConversationIsAtRest() {
        let start = DictationState.idle.tapped(mic: MicOwner(conversation: .idle, dictation: .idle))
        #expect(start.next == .recording)
        #expect(start.effect == .start)
        for s in [TurnState.listening, .thinking, .speaking] {
            let refused = DictationState.idle.tapped(mic: MicOwner(conversation: s, dictation: .idle))
            #expect(refused.next == .idle)
            #expect(refused.effect == .ignore)
        }
    }

    @Test func aTapWhileRecordingWritesAndATapWhileWritingDoesNothing() {
        let end = DictationState.recording.tapped(mic: .dictation)
        #expect(end.next == .writing)
        #expect(end.effect == .finish)
        let again = DictationState.writing.tapped(mic: .dictation)
        #expect(again.next == .writing)
        #expect(again.effect == .ignore)
    }

    @Test func theConversationsKeyIsIgnoredWhileDictating() {
        for d in [DictationState.recording, .writing] {
            #expect(!MicOwner(conversation: .idle, dictation: d).allows(.conversation))
        }
        #expect(MicOwner(conversation: .idle, dictation: .idle).allows(.conversation))
    }

    // MARK: - The controller

    final class FakeListener: Listening {
        var begins = 0, ends = 0, cancels = 0
        var said = "Hello there."
        var failBegin = false
        func begin() async throws {
            begins += 1
            if failBegin { throw ModelError("no microphone") }
        }
        func end() async throws -> String { ends += 1; return said }
        func cancel() { cancels += 1 }
    }

    func make(_ listener: FakeListener, conversation: TurnState = .idle, delivery: Dictation.Delivery = .typed)
        -> (Dictation, () -> [String]) {
        let d = Dictation(listener: listener)
        var written: [String] = []
        d.conversationState = { conversation }
        d.deliver = { written.append($0); return delivery }
        d.log = { _ in }
        return (d, { written })
    }

    @Test func tapSpeakTapTypesTheWords() async {
        let listener = FakeListener()
        listener.said = "  Hello there. \n"
        let (d, written) = make(listener)
        await d.tap()
        #expect(d.state == .recording)
        #expect(listener.begins == 1)
        await d.tap()
        #expect(d.state == .idle)
        #expect(listener.ends == 1)
        #expect(written() == ["Hello there."])
        #expect(!d.notice)
    }

    @Test func aTapDoesNothingWhileTheConversationHoldsTheMicrophone() async {
        for s in [TurnState.listening, .thinking, .speaking] {
            let listener = FakeListener()
            let (d, written) = make(listener, conversation: s)
            await d.tap()
            #expect(d.state == .idle)
            #expect(listener.begins == 0)
            #expect(written().isEmpty)
        }
    }

    @Test func aTakeWithNoWordsTypesNothing() async {
        let listener = FakeListener()
        listener.said = "  "
        let (d, written) = make(listener, delivery: .copied)
        await d.tap()
        await d.tap()
        #expect(d.state == .idle)
        #expect(written().isEmpty)
        #expect(!d.notice)
    }

    @Test func aTakeThatCannotStartComesBackToRest() async {
        let listener = FakeListener()
        listener.failBegin = true
        let (d, _) = make(listener)
        await d.tap()
        #expect(d.state == .idle)
        #expect(listener.cancels == 1)
    }

    @Test func withoutMicrophonePermissionNothingStarts() async {
        let listener = FakeListener()
        let (d, _) = make(listener)
        d.mayListen = { false }
        await d.tap()
        #expect(d.state == .idle)
        #expect(listener.begins == 0)
    }

    @Test func copiedWordsShowTheMessageForItsTimeThenItHides() async throws {
        let listener = FakeListener()
        let (d, written) = make(listener, delivery: .copied)
        #expect(d.noticeSeconds == 3)
        d.noticeSeconds = 0.05
        await d.tap()
        await d.tap()
        #expect(written() == ["Hello there."])
        #expect(d.state == .idle)
        #expect(d.notice)
        await until { !d.notice }
        #expect(!d.notice)
    }

    @Test func aNewDictationTakesTheMessageDown() async {
        let listener = FakeListener()
        let (d, _) = make(listener, delivery: .copied)
        d.noticeSeconds = 60
        await d.tap()
        await d.tap()
        #expect(d.notice)
        await d.tap()
        #expect(d.state == .recording)
        #expect(!d.notice)
    }

    // MARK: - The pill and the icon (V18, V19)

    @Test func thePillShowsDictationPerState() {
        #expect(PillContent(conversation: .idle, dictation: .recording, notice: false) == .dictation(.listening))
        #expect(PillContent(conversation: .idle, dictation: .writing, notice: false) == .dictation(.thinking))
        #expect(PillContent(conversation: .idle, dictation: .idle, notice: true)
                == .message("Copied · allow typing in Settings"))
        #expect(PillContent(conversation: .idle, dictation: .idle, notice: false) == .hidden)
        // A new take replaces the message.
        #expect(PillContent(conversation: .idle, dictation: .recording, notice: true) == .dictation(.listening))
    }

    @Test func theConversationsPillRuleIsUnchangedWhileDictationIsAtRest() {
        for s in TurnState.allCases {
            let expected: PillContent = pillShown(s) ? .turn(s) : .hidden
            #expect(PillContent(conversation: s, dictation: .idle, notice: false) == expected)
            #expect(menuBarState(conversation: s, dictation: .idle) == s)
        }
        // A conversation turn started since the words were copied: its pill, not the message.
        #expect(PillContent(conversation: .listening, dictation: .idle, notice: true) == .turn(.listening))
    }

    @Test func theIconReusesV9sShapes() {
        #expect(menuBarState(conversation: .idle, dictation: .recording) == .listening)
        #expect(menuBarState(conversation: .idle, dictation: .writing) == .thinking)
        // At rest once the words are typed or copied, so at rest while the message shows.
        #expect(MenuBarShown(notice: true).icon == .idle)
        #expect(MenuBarShown(notice: true).pill == .message(ListeningPill.copiedMessage))
        #expect(MenuBarShown(dictation: .recording) == MenuBarShown(conversation: .idle, dictation: .recording, notice: false))
        #expect(MenuBarShown().pill == .hidden)
    }

    @Test func thePillDrawsTheFixedWording() {
        #expect(ListeningPill.dictationName == "Dictation")
        #expect(ListeningPill.copiedMessage == "Copied · allow typing in Settings")
        #expect(ListeningPill.copiedMessage.count == 33)
        let recording = ListeningPill(content: .dictation(.listening), level: 0.6, appName: "Brindle")
        #expect(recording.appName == "Dictation")
        #expect(recording.state == .listening)
        #expect(recording.message == nil)
        let writing = ListeningPill(content: .dictation(.thinking), level: 0, appName: nil)
        #expect(writing.appName == "Dictation")
        #expect(writing.state == .thinking)
        let message = ListeningPill(content: .message(ListeningPill.copiedMessage), level: 0, appName: "Brindle")
        #expect(message.message == "Copied · allow typing in Settings")
        #expect(message.appName == nil)
        // The name's own right padding, 14, and the 1 of border, on each side.
        #expect(ListeningPill.messagePadding == 15)
        // A conversation turn still names the active app.
        let turn = ListeningPill(content: .turn(.thinking), level: 0, appName: "Calendar")
        #expect(turn.appName == "Calendar")
        #expect(turn.state == .thinking)
        #expect(turn.message == nil)
    }
}
