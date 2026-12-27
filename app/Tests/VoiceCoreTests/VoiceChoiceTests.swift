import Foundation
import Testing
@testable import VoiceCore
import VoiceTestSupport

/// His pick in the Voice section and its preview: an idle pick says "Hi, I'm" and the voice's name in that voice;
/// a refused pick, or a pick while a reply is pending, plays nothing; a new pick stops a preview still playing.
@MainActor
@Suite(.serialized) struct VoiceChoiceTests {
    final class FakePreview: VoicePreviewing {
        var events: [String] = []
        func preview(_ line: String, voice: String) { events.append("preview \(voice): \(line)") }
        func stopPreview() { events.append("stop") }
    }

    static let mac = "com.apple.voice.premium.en-US.Ava"
    static let fluid = "fluidaudio.paradee.am_puck"
    static let names = [mac: "Ava", fluid: "Puck", "com.apple.voice.compact.en-US.Samantha": "Samantha"]

    func make() -> (PlaceVoices, FakePreview, VoiceChoice) {
        let d = ScratchDefaults()
        d.set(["com.example.Brindle": "com.apple.voice.compact.en-US.Samantha"], forKey: PlaceVoices.appsKey)
        let voices = PlaceVoices(defaults: d, candidates: { [Self.mac] }, resolves: { Self.names[$0] != nil })
        let preview = FakePreview()
        return (voices, preview, VoiceChoice(voices: voices, speaker: preview, name: { Self.names[$0] }))
    }

    @Test func anIdlePickOfAFluidAudioVoiceOrAMacVoicePreviewsItOnce() {
        let (voices, preview, choice) = make()
        #expect(choice.choose(Self.fluid, for: nil, phase: .idle))
        #expect(voices.voice(for: nil) == Self.fluid)
        #expect(preview.events == ["stop", "preview \(Self.fluid): Hi, I'm Puck."])
        preview.events = []
        #expect(choice.choose(Self.mac, for: "com.example.App", phase: .idle))
        #expect(voices.voice(for: "com.example.App") == Self.mac)
        #expect(preview.events == ["stop", "preview \(Self.mac): Hi, I'm Ava."])
    }

    @Test func aRefusedPickPlaysNothing() {
        let (voices, preview, choice) = make()
        // Brindle holds Samantha: her row is grey for the plain conversation.
        #expect(!choice.choose("com.apple.voice.compact.en-US.Samantha", for: nil, phase: .idle))
        #expect(preview.events.isEmpty)
        #expect(voices.voice(for: "com.example.Brindle") == "com.apple.voice.compact.en-US.Samantha")
    }

    @Test func aPickWhileAReplyIsPendingPlaysNothing() {
        let (voices, preview, choice) = make()
        // Listening for speech: the voice is set, with no preview the microphone would hear.
        #expect(choice.choose(Self.fluid, for: nil, phase: .waiting))
        #expect(voices.voice(for: nil) == Self.fluid)
        #expect(!preview.events.contains { $0.hasPrefix("preview") })
        // A turn or a reply under way: the pick is refused, as before.
        for phase in [Phase.hearing, .deciding, .thinking, .speaking] {
            preview.events = []
            #expect(!choice.choose(Self.mac, for: nil, phase: phase))
            #expect(preview.events.isEmpty)
        }
        #expect(voices.voice(for: nil) == Self.fluid)
    }

    @Test func aNewPickStopsAPreviewInFlight() {
        let (_, preview, choice) = make()
        choice.choose(Self.fluid, for: nil, phase: .idle)
        choice.choose(Self.mac, for: nil, phase: .idle)
        #expect(preview.events == ["stop", "preview \(Self.fluid): Hi, I'm Puck.",
                                   "stop", "preview \(Self.mac): Hi, I'm Ava."])
    }
}
