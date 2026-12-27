@preconcurrency import AVFoundation
import Foundation
import Testing
@testable import VoiceAudio

/// When macOS says the audio setup changed (AVAudioEngineConfigurationChange), the engine restarts what was
/// running, as it was. The AVFoundation calls are proven by `voice-check --device-switch` and the laptop check;
/// this freezes the rule and its scheduling. Nothing here touches the input node, so it runs on a Mac that never
/// granted the microphone.
@Suite struct DeviceChangeTests {
    @Test func theDecisionForEveryInput() {
        for wasRunning in [false, true] {
            for micTapped in [false, true] {
                for wish in [false, true] {
                    for since in [nil, 0.0, 0.49, 0.5, 5.0] as [Double?] {
                        let step = AudioEngine.deviceChangeStep(wasRunning: wasRunning, micTapped: micTapped, wish: wish,
                                                                sinceLastRestart: since)
                        let expected: AudioEngine.DeviceChangeStep
                        if !wasRunning && !micTapped {
                            expected = .none
                        } else if let since, since < 0.5 {
                            expected = .skip
                        } else if micTapped {
                            expected = .restartMicrophone(voiceProcessing: wish)
                        } else {
                            expected = .restartOutput
                        }
                        #expect(step == expected, "running \(wasRunning), mic \(micTapped), wish \(wish), since \(String(describing: since))")
                    }
                }
            }
        }
        // Spelled out, the cases that matter most.
        #expect(AudioEngine.deviceChangeStep(wasRunning: false, micTapped: false, wish: true, sinceLastRestart: nil) == .none)
        #expect(AudioEngine.deviceChangeStep(wasRunning: true, micTapped: false, wish: false, sinceLastRestart: nil) == .restartOutput)
        #expect(AudioEngine.deviceChangeStep(wasRunning: true, micTapped: true, wish: true, sinceLastRestart: nil)
                == .restartMicrophone(voiceProcessing: true))
        #expect(AudioEngine.deviceChangeStep(wasRunning: true, micTapped: true, wish: false, sinceLastRestart: 0.1) == .skip)
    }

    /// Posts on main, where no scheduled restart can run until every notice has arrived, so `times` notices
    /// always count as notices that arrived together.
    @MainActor static func post(_ engine: AVAudioEngine, times: Int = 1) {
        for _ in 0..<times { NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: engine) }
    }

    /// Lets the main queue run what was scheduled on it: `post` scheduled it before returning, and the main queue
    /// runs blocks in order, so this hop runs after it.
    static func settle() async {
        await MainActor.run {}
    }

    @Test func itsOwnEnginesNotificationSchedulesOneRestartOnMain() async {
        let audio = AudioEngine()
        await Self.post(audio.engine)
        await Self.settle()
        let (changes, restarts, step) = await MainActor.run { (audio.deviceChanges, audio.restarts, audio.lastDeviceChange?.step) }
        #expect(changes == 1)
        // Nothing was running, so the restart touched nothing.
        #expect(step == AudioEngine.DeviceChangeStep.none)
        #expect(restarts == 0)
        #expect(!audio.engine.isRunning)
        #expect(!audio.player.isPlaying)
    }

    @Test func anotherEnginesNotificationIsIgnored() async {
        let audio = AudioEngine()
        let other = AVAudioEngine()
        await Self.post(other)
        await Self.settle()
        #expect(await MainActor.run { audio.deviceChanges } == 0)
    }

    @Test func notificationsPostedTogetherGiveOneRestart() async {
        let audio = AudioEngine()
        await Self.post(audio.engine, times: 3)
        await Self.settle()
        #expect(await MainActor.run { audio.deviceChanges } == 1)
    }
}
