import Testing
import VoiceAudio
import VoiceCore

/// `voice say --app NAME` speaks in that app's voice: the name finds its config, in any case, and a name no config
/// has, or none, is the plain conversation's voice.
@MainActor
struct AttachSpeechTests {
    @Test func aSayFindsItsAppsConfigByName() {
        let configs = [AppName.Config(id: "com.example.List", name: "Kestrel"), AppName.Config(id: "com.example.Notes", name: "Heron")]
        #expect(AttachSpeech.place(of: "Heron", in: configs) == "com.example.Notes")
        #expect(AttachSpeech.place(of: "kestrel", in: configs) == "com.example.List")
        #expect(AttachSpeech.place(of: "Osprey", in: configs) == nil)
        #expect(AttachSpeech.place(of: nil, in: configs) == nil)
    }
}
