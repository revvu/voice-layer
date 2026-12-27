@preconcurrency import AVFoundation
import Testing
@testable import VoiceAudio

/// The microphone's tap takes the hardware's live sample rate (AudioEngine.tapFormat). The bug: with AirPods Pro as
/// the default input, voice listen failed with "Failed to create tap due to format mismatch, <AVAudioFormat 1 ch,
/// 48000 Hz, Float32>". The input node reported 48 kHz while the headset microphone ran at 24 kHz. The formats here
/// are the ones from that log. Nothing here touches the input node, so it runs on a Mac that never granted the
/// microphone.
@Suite struct TapFormatTests {
    static func mono(_ rate: Double) -> AVAudioFormat {
        AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)!
    }

    @Test func airPodsHeadsetMicrophoneTapsAt24kHz() {
        let tap = AudioEngine.tapFormat(node: Self.mono(48000), hardware: Self.mono(24000))
        #expect(tap.sampleRate == 24000)
        #expect(tap.channelCount == 1)
        #expect(tap.commonFormat == .pcmFormatFloat32)
    }

    @Test func matchingRatesKeepTheNodesFormat() {
        let node = Self.mono(48000)
        #expect(AudioEngine.tapFormat(node: node, hardware: Self.mono(48000)) == node)
    }

    /// With echo cancellation on, the hardware can have more channels than the node hands out; the tap keeps the
    /// node's channels.
    @Test func echoCancellationKeepsTheNodesChannels() {
        let hardware = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24000, channels: 2, interleaved: false)!
        let tap = AudioEngine.tapFormat(node: Self.mono(48000), hardware: hardware)
        #expect(tap.sampleRate == 24000)
        #expect(tap.channelCount == 1)
    }
}
