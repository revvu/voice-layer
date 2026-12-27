@preconcurrency import AVFoundation
import Foundation
import Testing
@testable import VoiceAudio
import VoiceTestSupport

/// A reply always finishes: the speaker never waits on sound the output cannot play. Each rule case stops this
/// process's own engine the way macOS does (the engine stops, the player keeps reporting playing), skips its start,
/// or says text with nothing to say; on the old code each one waits forever, so every wait here gives up after a time
/// and fails instead of hanging the suite. The regression cases play through the Mac's output and must sound as
/// before: every sentence spoken, in order. Nothing here touches the input node or changes the output device.
@MainActor
@Suite(.serialized) struct SpeechOutFinishTests {
    static let long = "This sentence is long enough to keep the voice busy for a few seconds after it starts to play."
    static let after = "And this one is said after the output stopped."

    func speaker() async -> (AudioEngine, SpeechOut) {
        let audio = AudioEngine()
        let speaker = SpeechOut(audio: audio)
        speaker.voice = SpeechOut.defaultVoice()
        await speaker.warm(voice: speaker.voice)
        speaker.reset()
        return (audio, speaker)
    }

    /// Whether finish() returned within `seconds`. If it did not, the speaker is stopped, which frees its waiter.
    func finishes(_ speaker: SpeechOut, within seconds: Double = hangGuard) async throws -> Bool {
        let done = Locked(false)
        let waiter = Task { @MainActor in await speaker.finish(); done.with { $0 = true } }
        let end = Date().addingTimeInterval(seconds)
        while !done.with({ $0 }), Date() < end { try await Task.sleep(for: .milliseconds(10)) }
        let finished = done.with { $0 }
        if !finished { speaker.stop() }
        await waiter.value
        return finished
    }

    func until(_ cond: () -> Bool, timeout: Double = hangGuard) async {
        let end = Date().addingTimeInterval(timeout)
        while !cond() && Date() < end { try? await Task.sleep(for: .milliseconds(5)) }
    }

    // MARK: - The rule

    /// (a) macOS stopped the engine before the sentence was said.
    @Test func anEngineStoppedBeforeTheSentence() async throws {
        let (audio, speaker) = await speaker()
        try audio.start()
        audio.engine.stop()
        #expect(audio.player.isPlaying)  // the state the system leaves: neither condition of a completion fires
        speaker.say(Self.long, voice: nil)
        #expect(try await finishes(speaker))
        #expect(speaker.spoken.isEmpty)
        #expect(speaker.playedBuffers == 0)
        #expect(speaker.unplayedBuffers.with { $0 } > 0)
    }

    /// (b) macOS stopped the engine once the voice had started, with the reply still going.
    @Test func anEngineStoppedMidReply() async throws {
        let (audio, speaker) = await speaker()
        try audio.start()
        var started = false
        speaker.onStart = { started = true }
        speaker.say(Self.long, voice: nil)
        await until { started }
        #expect(started)
        audio.engine.stop()
        speaker.say(Self.after, voice: nil)
        #expect(try await finishes(speaker))
        // Only what really played counts: the sentence said after the stop never did.
        #expect(!speaker.spoken.contains(Self.after))
        #expect(speaker.spoken.allSatisfy { $0 == Self.long })
    }

    /// (c) The output never started (a start that failed or was skipped): the player is not playing.
    @Test func anOutputThatNeverStarted() async throws {
        let (audio, speaker) = await speaker()
        #expect(!audio.engine.isRunning && !audio.player.isPlaying)
        speaker.say(Self.long, voice: nil)
        #expect(try await finishes(speaker))
        #expect(speaker.spoken.isEmpty)
    }

    /// (d) Text with nothing to say: the synthesizer never answers for it, so it is never handed over.
    @Test func textWithNothingToSay() async throws {
        let (audio, speaker) = await speaker()
        try audio.start()
        defer { audio.stop() }
        var said: [String] = []
        speaker.onSay = { said.append($0) }
        speaker.say("", voice: nil)
        speaker.say(" \n ", voice: nil)
        #expect(try await finishes(speaker))
        #expect(said.isEmpty)
        #expect(speaker.spoken.isEmpty)
    }

    /// (e) Path 1: a second switch within half a second of a restart is skipped (#27's rule, kept), so the engine
    /// macOS stopped stays stopped with the player still reporting playing, and the next sentence goes to it.
    /// (Sound already waiting when the engine stops is released by the stop itself: the old code hung on what came after.)
    @Test func aSkippedRestartLeavesNoSentenceWaiting() async throws {
        let (audio, speaker) = await speaker()
        try audio.start()
        audio.engine.stop()  // as macOS stops it on the second switch
        audio.lastRestart = Date()  // the first switch's restart just ran
        audio.handleDeviceChange(notified: Date())
        #expect(audio.lastDeviceChange?.step == .skip)
        speaker.say(Self.long, voice: nil)
        #expect(try await finishes(speaker))
        #expect(speaker.spoken.isEmpty)
        #expect(speaker.unplayedBuffers.with { $0 } > 0)
    }

    // MARK: - A healthy reply sounds as before

    @Test func listsMarkdownAndEmptyLinesPlayInFull() async throws {
        let (audio, speaker) = await speaker()
        try audio.start()
        defer { audio.stop() }
        let sentences = [
            "Here are three things:\n- apples\n- pears\n* plums",
            "**Bold**, `code` and a [link](https://example.com).",
            "One line.\n\n\nAnother after empty lines.",
        ]
        for s in sentences { speaker.say(s, voice: nil) }
        #expect(try await finishes(speaker))
        #expect(speaker.spoken == sentences)
        #expect(speaker.unplayedBuffers.with { $0 } == 0)
    }
}
