@preconcurrency import AVFoundation
import Foundation
import VoiceCore
import VoiceLink

/// `voice say` on the speaker, shared by Voice and voice-check's file-fed server, so both route and refuse alike.
@MainActor
public final class AttachSpeech {
    let audio: AudioEngine
    let speaker: SpeechOut
    /// Every config file's app, read afresh for each say (HostApp.configs in Voice).
    public var configs: () -> [AppName.Config] = { HostApp.configs() }
    /// The voice of a place, by its config's identifier (nil: the plain conversation's), as PlaceVoices keeps it.
    public var voice: (String?) -> String? = { _ in nil }
    /// Who records now: the conversation, dictation and an app's take.
    public var holder: () -> MicOwner = { .nobody }

    public init(audio: AudioEngine, speaker: SpeechOut) {
        self.audio = audio
        self.speaker = speaker
    }

    /// What a say played: the place it took the voice of (nil: the plain conversation), the voice the speaker played
    /// it in, and the lines.
    public struct Said: Sendable {
        public let place: String?
        public let voice: String?
        public let spoken: [String]
    }

    /// Speaks the line in the voice of the app named `app` (its config's name, any case), else the plain
    /// conversation's, and returns once it has played. Refused while anything records, so its voice is never heard
    /// as a turn or a take; a line none of which played is refused too, not said.
    @discardableResult
    public func say(_ text: String, for app: String?) async throws -> Said {
        let h = holder()
        guard h == .nobody else { throw LinkError("\(h.holder) holds the microphone; say waits for it") }
        try audio.start()
        speaker.stopPreview()
        speaker.reset()
        let place = Self.place(of: app, in: configs())
        let voice = voice(place)
        speaker.say(text, voice: voice)
        await speaker.finish()
        guard !speaker.spoken.isEmpty else { throw LinkError("the line did not play: the audio output stopped") }
        return Said(place: place, voice: speaker.replyVoice, spoken: speaker.spoken)
    }

    /// The config identifier of the app named `name`, or nil for none.
    public static func place(of name: String?, in configs: [AppName.Config]) -> String? {
        name.flatMap { n in configs.first { $0.name.caseInsensitiveCompare(n) == .orderedSame }?.id }
    }

    /// The microphone's permission as the status line says it: allowed, denied, restricted or not_asked.
    public static func microphoneStatus() -> String {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return "allowed"
        case .denied: return "denied"
        case .restricted: return "restricted"
        default: return "not_asked"
        }
    }
}
