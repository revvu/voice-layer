@preconcurrency import AVFoundation
import Foundation
import Testing
@testable import VoiceAudio
import VoiceCore
import VoiceTestSupport

/// The picker's voice list and the voice store built on it: Ava (Premium) when installed, then the kept open voices;
/// a stored voice off the list is picked again, and the automatic pick may hand out an open voice.
@MainActor
@Suite(.serialized) struct FluidVoicesTests {
    static let ava = MacVoice(id: "com.apple.voice.premium.en-US.Ava", name: "Ava", quality: .premium)
    static let eddy = MacVoice(id: "com.apple.eloquence.en-US.Eddy", name: "Eddy", quality: .default)
    /// A Mac voice list of the tests' own: the server has Eddy but not Ava.
    static let installed = [eddy, MacVoice(id: "com.apple.voice.compact.en-US.Ava", name: "Ava", quality: .default), ava]

    @Test func theVoiceRowsAreAvaPremiumThenTheSixKeptOpenVoices() {
        let rows = SpeechOut.pickerRows(installed: Self.installed)
        #expect(rows.map(\.id) == [
            Self.ava.id,
            "fluidaudio.paradee.af_heart", "fluidaudio.paradee.am_puck",
            "fluidaudio.supertonic.F1", "fluidaudio.supertonic.M1", "fluidaudio.supertonic.M3",
            "fluidaudio.chatterbox-nano.default",
        ])
        #expect(rows.map(\.label) == [
            "Ava (Premium)",
            "Paradee · Heart (American, female)", "Paradee · Puck (American, male)",
            "Supertonic-3 · Female 1 (female)", "Supertonic-3 · Male 1 (male)", "Supertonic-3 · Male 3 (male)",
            "Chatterbox Nano · Chatterbox (its one voice)",
        ])
        // Without Ava (Premium) installed, only the open voices.
        #expect(SpeechOut.pickerRows(installed: [Self.eddy]).map(\.id) == FluidVoice.all.map(\.id))
    }

    @Test func theOpenVoicesAreGroupedByModelLightestFirst() {
        var counts: [(FluidModel, Int)] = []
        for v in FluidVoice.all {
            if counts.last?.0 == v.model { counts[counts.count - 1].1 += 1 } else { counts.append((v.model, 1)) }
        }
        #expect(counts.map(\.0) == [.paradee, .supertonic, .chatterboxNano])
        #expect(counts.map(\.1) == [2, 3, 1])
    }

    /// The adapter table: every listed voice maps to its model's adapter; ids are unique, carry the prefix, and never
    /// look like a Mac voice's identifier.
    @Test func everyListedVoiceHasAnAdapterAndAUniquePrefixedID() {
        let ids = FluidVoice.all.map(\.id)
        #expect(Set(ids).count == ids.count)
        for v in FluidVoice.all {
            #expect(v.id.hasPrefix(FluidVoice.prefix))
            #expect(!v.id.hasPrefix("com.apple."))
            #expect(FluidVoice.voice(v.id) == v)
            #expect(AVSpeechSynthesisVoice(identifier: v.id) == nil)
        }
        let kinds: [FluidModel: Any.Type] = [
            .paradee: ParadeeAdapter.self, .supertonic: SupertonicAdapter.self, .chatterboxNano: ChatterboxNanoAdapter.self,
        ]
        #expect(Set(FluidVoice.all.map(\.model)) == Set(FluidModel.allCases))
        for model in FluidModel.allCases {
            #expect(type(of: model.adapter()) == kinds[model]!, "\(model)")
        }
        #expect(FluidVoice.voice("fluidaudio.paradee.dropped") == nil)
    }

    @Test func aNewPlacesAutomaticPickCanBeAnOpenVoiceAndTwoNewPlacesGetDifferentVoices() {
        let d = ScratchDefaults()
        d.set(Self.ava.id, forKey: PlaceVoices.plainKey)
        let voices = SpeechOut.placeVoices(defaults: d, installed: Self.installed)
        let a = voices.voice(for: "app.a")!, b = voices.voice(for: "app.b")!
        // Ava is the plain conversation's, so both new places get open voices, and different ones.
        #expect(FluidVoice.voice(a) != nil)
        #expect(FluidVoice.voice(b) != nil)
        #expect(a != b)
        #expect(voices.voice(for: nil) == Self.ava.id)
    }

    @Test func aPickedOpenVoiceStaysPickedAcrossANewStore() {
        let d = ScratchDefaults()
        let voices = SpeechOut.placeVoices(defaults: d, installed: Self.installed)
        let puck = "fluidaudio.paradee.am_puck", m3 = "fluidaudio.supertonic.M3"
        #expect(voices.choose(puck, for: nil))
        #expect(voices.choose(m3, for: "app.0"))
        let again = SpeechOut.placeVoices(defaults: d, installed: Self.installed)
        #expect(again.voice(for: nil) == puck)
        #expect(again.voice(for: "app.0") == m3)
        #expect(again.held == [puck, m3])
    }

    /// A stored voice that left the list (a removed open voice, or a Mac voice other than Ava) is picked again from
    /// the kept rows, and stored.
    @Test func aPlaceStoringARemovedVoiceGetsAKeptVoiceStored() {
        let d = ScratchDefaults()
        d.set(Self.eddy.id, forKey: PlaceVoices.plainKey)
        d.set(["app.k": "fluidaudio.dropped-model.af_heart", "app.f": "fluidaudio.paradee.dropped"], forKey: PlaceVoices.appsKey)
        let voices = SpeechOut.placeVoices(defaults: d, installed: Self.installed)
        let kept = Set(SpeechOut.pickerRows(installed: Self.installed).map(\.id))
        for place in [nil, "app.k", "app.f"] as [String?] {
            let v = voices.voice(for: place)!
            #expect(kept.contains(v), "\(place ?? "plain")")
        }
        #expect(kept.contains(d.string(forKey: PlaceVoices.plainKey)!))
        let apps = d.dictionary(forKey: PlaceVoices.appsKey) as! [String: String]
        #expect(kept.contains(apps["app.k"]!) && kept.contains(apps["app.f"]!))
    }
}
