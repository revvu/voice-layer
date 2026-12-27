@preconcurrency import AVFoundation
import Foundation
import Testing
@testable import VoiceAudio
import VoiceCore
import VoiceTestSupport

/// A FluidAudio voice's sound takes the Mac voices' one sentence path: a several-sentence reply plays in order and
/// always finishes, stop() ends it at once, and a reply whose model is not loaded speaks wholly in the fallback Mac
/// voice. The adapter is a fake that returns a tone: nothing downloads. Plays through the Mac's output, as
/// SpeechOutFinishTests' regression cases do.
@MainActor
@Suite(.serialized) struct SpeechOutFluidTests {
    /// A model that loads after `loadDelay` and turns each sentence into `seconds` of a quiet tone.
    final actor FakeAdapter: FluidAdapter {
        let loadDelay: Duration
        let seconds: Double
        private(set) var said: [String] = []
        init(loadDelay: Duration = .zero, seconds: Double = 0.4) { self.loadDelay = loadDelay; self.seconds = seconds }
        func load() async throws { try await Task.sleep(for: loadDelay) }
        func synthesize(_ text: String, voice: String) async throws -> [Float] {
            said.append(text)
            let n = Int(seconds * 24_000)
            return (0..<n).map { 0.05 * sin(Float($0) * 2 * .pi * 220 / 24_000) }
        }
        func unload() async {}
    }

    static let voice = FluidVoice.voices(of: .paradee)[0]

    func speaker(_ fake: FakeAdapter) -> (AudioEngine, SpeechOut) {
        let audio = AudioEngine()
        let speaker = SpeechOut(audio: audio, fluid: FluidModels(adapters: [.paradee: fake]))
        speaker.fluid.log = { _ in }
        speaker.reset()
        return (audio, speaker)
    }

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

    @Test func aSeveralSentenceReplyPlaysInOrderAndFinishes() async throws {
        let fake = FakeAdapter()
        let (audio, speaker) = speaker(fake)
        try await speaker.fluid.prepare(.paradee)
        try audio.start()
        defer { audio.stop() }
        let sentences = ["One.", "Two, a little longer.", "Three."]
        for s in sentences { speaker.say(s, voice: Self.voice.id) }
        #expect(try await finishes(speaker))
        #expect(speaker.spoken == sentences)
        #expect(speaker.replyVoice == Self.voice.id)
        #expect(speaker.unplayedBuffers.with { $0 } == 0)
        #expect(speaker.droppedBuffers.with { $0 } == 0)
        #expect(speaker.playedBuffers > 0)
        #expect(await fake.said.suffix(3) == sentences)
    }

    /// The finish rule on the shared path: an output that never started takes nothing, and the reply still ends.
    @Test func aReplyToAnOutputThatNeverStartedFinishes() async throws {
        let (audio, speaker) = speaker(FakeAdapter())
        try await speaker.fluid.prepare(.paradee)
        #expect(!audio.engine.isRunning)
        speaker.say("Nobody hears this.", voice: Self.voice.id)
        speaker.say("Nor this.", voice: Self.voice.id)
        #expect(try await finishes(speaker))
        #expect(speaker.spoken.isEmpty)
        #expect(speaker.unplayedBuffers.with { $0 } > 0)
    }

    @Test func stopEndsTheReplyAtOnce() async throws {
        let (audio, speaker) = speaker(FakeAdapter(seconds: 10))
        try await speaker.fluid.prepare(.paradee)
        try audio.start()
        defer { audio.stop() }
        var started = false
        speaker.onStart = { started = true }
        for s in ["A long first sentence.", "A second.", "A third."] { speaker.say(s, voice: Self.voice.id) }
        let end = Date().addingTimeInterval(hangGuard)
        while !started, Date() < end { try await Task.sleep(for: .milliseconds(5)) }
        #expect(started)
        speaker.stop()
        #expect(try await finishes(speaker, within: 10))  // 30 s of sound were waiting
        #expect(!speaker.spoken.contains("A third."))
    }

    @Test func aReplyWhoseModelIsNotLoadedSpeaksWhollyInTheFallbackVoice() async throws {
        let fake = FakeAdapter(loadDelay: .milliseconds(300))
        let (audio, speaker) = speaker(fake)
        let fallback = SpeechOut.defaultVoice()!.identifier
        try audio.start()
        defer { audio.stop() }
        #expect(!speaker.fluid.isLoaded(.paradee))
        speaker.say("This reply starts before the model is ready.", voice: Self.voice.id)
        #expect(speaker.replyVoice == fallback)
        // The model finishes loading in the background, mid-reply.
        let end = Date().addingTimeInterval(hangGuard)
        while !speaker.fluid.isLoaded(.paradee), Date() < end { try await Task.sleep(for: .milliseconds(10)) }
        #expect(speaker.fluid.isLoaded(.paradee))
        speaker.say("And it ends in the same voice.", voice: Self.voice.id)
        #expect(speaker.replyVoice == fallback)
        #expect(try await finishes(speaker))
        #expect(speaker.spoken.count == 2)
        // Only the load's own warm-up lines reached the model, never the reply's sentences.
        #expect(await fake.said.allSatisfy { $0 == FluidModels.warmLine })
        // The next reply, with the model loaded, speaks in its voice.
        speaker.reset()
        speaker.say("Now in its own voice.", voice: Self.voice.id)
        #expect(speaker.replyVoice == Self.voice.id)
        #expect(try await finishes(speaker))
    }

    /// A preview of a voice whose model is not loaded waits for the load, then plays in that voice.
    @Test func aPreviewWaitsForItsModelAndPlaysInItsVoice() async throws {
        let fake = FakeAdapter(loadDelay: .milliseconds(200))
        let (audio, speaker) = speaker(fake)
        defer { audio.stop() }
        var ended = false
        speaker.onPreviewEnd = { ended = true }
        speaker.preview(VoiceChoice.line(Self.voice.name), voice: Self.voice.id)
        let end = Date().addingTimeInterval(hangGuard)
        while !ended, Date() < end { try await Task.sleep(for: .milliseconds(10)) }
        #expect(ended)
        #expect(speaker.replyVoice == Self.voice.id)
        #expect(speaker.spoken == ["Hi, I'm Heart."])
    }
}
