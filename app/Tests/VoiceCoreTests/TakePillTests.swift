import Testing
@testable import VoiceCore
@testable import VoiceUI
import VoiceLayerKit

/// What Voice shows during an app's take: the pill with its waveform and the app's name (board V25), nothing when
/// the app draws its own waveform (board V26), and the icon's listening and thinking shapes as for dictation.
/// The waveform of the speech shows while it is spoken, and an app may draw it in its own theme instead.
struct TakePillTests {
    @Test func aTakeShowsItsWaveformThenTheThinkingShapeWithTheAppsName() {
        let recording = MenuBarShown(take: .recording, takeApp: "Kestrel")
        #expect(recording.pill == .take(.listening, app: "Kestrel"))
        #expect(recording.pill.shape == nil)
        #expect(recording.icon == .listening)
        let writing = MenuBarShown(take: .writing, takeApp: "Kestrel")
        #expect(writing.pill == .take(.thinking, app: "Kestrel"))
        #expect(writing.pill.shape == .thinking)
        #expect(writing.icon == .thinking)
    }

    @Test func anAppThatDrawsItsWaveformGetsNoPillButTheIconStillShows() {
        let shown = MenuBarShown(take: .recording, takeApp: "Kestrel", appDrawsWaveform: true)
        #expect(shown.pill == .hidden)
        #expect(shown.icon == .listening)
    }

    /// Dictation wins the pill, and a take wins over a voice-off reply still showing.
    @Test func dictationWinsThenTheTakeThenAReply() {
        #expect(MenuBarShown(dictation: .recording, take: .recording, takeApp: "Kestrel").pill == .dictation(.listening))
        let reply = Conversation.ShownReply(app: "Heron", text: "Added milk.")
        #expect(MenuBarShown(take: .recording, takeApp: "Kestrel", reply: reply).pill == .take(.listening, app: "Kestrel"))
        #expect(MenuBarShown(reply: reply).pill == .reply(app: "Heron", text: "Added milk."))
    }

    /// Hands-free waits for its wake word with the listening pill showing; a voice-off reply that arrives then
    /// shows over it, and once a turn listens again the turn's pill is back.
    @Test func aQuietReplyShowsWhileHandsFreeWaitsForItsWakeWord() {
        let reply = Conversation.ShownReply(app: "Heron", text: "Added milk.")
        #expect(MenuBarShown(conversation: .listening, reply: reply, waiting: true).pill == .reply(app: "Heron", text: "Added milk."))
        #expect(MenuBarShown(conversation: .listening, reply: reply).pill == .turn(.listening))
    }

    /// Bars run 15% of the height at silence to 80% at full, newest on the right; levels not yet heard are silence
    /// on the left, and levels outside 0 to 1 are held to it.
    @Test func eachBarIsAsTallAsItsLevel() {
        #expect(VoiceWaveform.heights([], bars: 3) == [0.15, 0.15, 0.15])
        #expect(VoiceWaveform.heights([1.0], bars: 3) == [0.15, 0.15, 0.8])
        #expect(VoiceWaveform.heights([0.2, 0.4, 1.0, 0.0], bars: 3) == [0.15 + 0.65 * 0.4, 0.8, 0.15])
        #expect(VoiceWaveform.heights([-1, 2], bars: 2) == [0.15, 0.8])
        #expect(VoiceWaveform.heights([0.5], bars: 0) == [0.15 + 0.65 * 0.5])
        #expect(VoiceWaveform.heights([0.5], bars: -4) == [0.15 + 0.65 * 0.5])
    }
}
