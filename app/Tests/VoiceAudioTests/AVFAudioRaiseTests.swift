@preconcurrency import AVFoundation
import ExceptionCatcher
import Foundation
import Testing
@testable import VoiceAudio

/// AVFAudio refuses a call by raising an Objective-C exception, which Swift cannot catch (AudioEngine.avf). The two
/// Dec 7 crashes on the laptop were that: on quit, the microphone's restart after a device change raised in
/// installTap and aborted the app; on the next launch, an exception had unwound through a main-actor job, so the
/// next MainActor.assumeIsolated read a dead executor record and crashed. Each test here makes AVFAudio refuse a
/// call the engine makes, the way it refused on the laptop; on the old code the first aborts the test process and
/// the second leaves its job unfinished. Nothing here touches the input node: the microphone's own tap cannot be
/// reached without the microphone permission, and goes through the same `avf` as the player's.
@MainActor
@Suite(.serialized) struct AVFAudioRaiseTests {
    /// One channel at 48 kHz, the player's format here; the refused buffer has two channels.
    static func buffer(channels: AVAudioChannelCount) -> AVAudioPCMBuffer {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: channels, interleaved: false)!
        let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480)!
        b.frameLength = 480
        return b
    }

    /// The crash on quit: a tap AVFAudio refuses comes back to the engine as an error, which it logs, instead of
    /// aborting the app. A tap already on the player's bus is a refusal reachable without the microphone
    /// ("required condition is false: nullptr == Tap()"), from the same installTap the microphone's restart calls.
    @Test func aRefusedTapIsAnErrorNotACrash() {
        let audio = AudioEngine()
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 1, interleaved: false)!
        audio.engine.connect(audio.player, to: audio.engine.mainMixerNode, format: format)
        audio.player.installTap(onBus: 0, bufferSize: 1024, format: format) { _, _ in }
        audio.connectPlayer()
        #expect(audio.playerFormat == nil)
    }

    /// The crash on launch: a main-actor job whose AVFAudio call is refused runs to its end. AppKit's event loop
    /// catches and logs an exception that reaches it; the run-loop pass here does the same, so on the old code the
    /// exception unwinds through the job (the state that crashed the laptop's next assumeIsolated) and the job never
    /// finishes. The refused call is a buffer in a format the player was not connected with.
    @Test func aRefusedCallInsideAMainActorJobLeavesTheJobWhole() async throws {
        let audio = AudioEngine()
        audio.connectPlayer()
        try audio.start()
        defer { audio.stop() }
        let finished = Locked(false), taken = Locked<Bool?>(nil), swallowed = Locked(false)
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) {
                // Made inside the pass, so its job runs in the nested run loop, under the catch.
                Task { @MainActor in
                    taken.with { $0 = audio.schedule(Self.buffer(channels: 2)) { _ in } }
                    finished.with { $0 = true }
                }
                do { try ExceptionCatcher.catch { _ = CFRunLoopRunInMode(.defaultMode, 0.3, false) } } catch {
                    swallowed.with { $0 = true }
                }
                done.resume()
            }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }
        #expect(!swallowed.with { $0 })
        #expect(finished.with { $0 })
        #expect(taken.with { $0 } == false)
        // The main actor's checks still hold after it.
        MainActor.assumeIsolated { #expect(Thread.isMainThread) }
    }
}
