import Foundation
import Testing
@testable import VoiceCore
import VoiceTestSupport

/// Each place's voice: picked once, kept, distinct while a free one exists, and changed only by his pick.
@MainActor
@Suite(.serialized) struct PlaceVoicesTests {
    nonisolated static let installed = ["v1", "v2", "v3", "v4", "v5"]

    @MainActor final class Store {
        let defaults: UserDefaults
        var installed = Set(PlaceVoicesTests.installed)
        var lines: [String] = []
        let voices: PlaceVoices

        init(plain: String? = "v2", seed: UInt64 = 1, candidates: [String] = PlaceVoicesTests.installed) {
            defaults = ScratchDefaults()
            defaults.set(plain, forKey: PlaceVoices.plainKey)
            let box = Box()
            voices = PlaceVoices(defaults: defaults, candidates: { candidates }, resolves: { box.resolves($0) },
                                 fallback: { "fallback" }, random: SeededRandom(seed))
            box.resolves = { [unowned self] in installed.contains($0) }
            voices.log = { [unowned self] in lines.append($0) }
        }

        final class Box { var resolves: (String) -> Bool = { _ in true } }

        var apps: [String: String] { defaults.dictionary(forKey: PlaceVoices.appsKey) as? [String: String] ?? [:] }
        var plain: String? { defaults.string(forKey: PlaceVoices.plainKey) }
    }

    @Test(arguments: [1, 2, 3, 4, 5] as [UInt64])
    func threeAppsGetThreeDistinctVoicesNoneOfThemPlainsAndKeepThem(_ seed: UInt64) {
        let s = Store(seed: seed)
        let first = ["a", "b", "c"].map { s.voices.voice(for: $0) }
        #expect(Set(first).count == 3)
        #expect(!first.contains("v2"))
        #expect(first.allSatisfy { $0.map(Self.installed.contains) == true })
        // Asking again returns the same voices, and plain's is still his.
        #expect(["a", "b", "c"].map { s.voices.voice(for: $0) } == first)
        #expect(s.voices.voice(for: nil) == "v2")
        #expect(s.plain == "v2")
        #expect(s.apps == ["a": first[0]!, "b": first[1]!, "c": first[2]!])
        #expect(s.lines.count == 3)
        #expect(s.lines.first == "Voice: voice picked a \(first[0]!)")
    }

    @Test func aStoredVoiceThatIsNoLongerInstalledIsPickedAgain() {
        let s = Store()
        s.defaults.set(["a": "gone", "b": "v1"], forKey: PlaceVoices.appsKey)
        let a = s.voices.voice(for: "a")
        #expect(a != nil && a != "gone" && a != "v1" && a != "v2")
        #expect(s.apps["a"] == a)
        #expect(s.voices.voice(for: "b") == "v1")
        #expect(s.lines.count == 1)
    }

    @Test func plainsVoiceIsNeverPickedAgainWhileItIsInstalledAndIsPickedLikeAnyPlaceWhenItIsNot() {
        let s = Store()
        for _ in 0..<5 { #expect(s.voices.voice(for: nil) == "v2") }
        #expect(s.lines.isEmpty)
        // Unset (a fresh install): plain is picked like any place, clear of the apps' voices.
        let fresh = Store(plain: nil)
        let a = fresh.voices.voice(for: "a")
        let plain = fresh.voices.voice(for: nil)
        #expect(plain != nil && plain != a)
        #expect(fresh.plain == plain)
        // No longer installed: picked again.
        fresh.installed.remove(plain!)
        let again = fresh.voices.voice(for: nil)
        #expect(again != plain && again != a)
    }

    @Test func withNoFreeVoiceThePickIsAmongTheLeastHeldAndWithNoCandidatesItIsTheFallbackAndNothingIsStored() {
        let s = Store(plain: "v1", candidates: ["v1", "v2"])
        #expect(s.voices.voice(for: "a") == "v2")
        s.defaults.set(["a": "v2", "b": "v2"], forKey: PlaceVoices.appsKey)
        #expect(s.voices.voice(for: "c") == "v1")
        let none = Store(plain: nil, candidates: [])
        #expect(none.voices.voice(for: "a") == "fallback")
        #expect(none.voices.voice(for: nil) == "fallback")
        #expect(none.apps.isEmpty && none.plain == nil)
    }

    // MARK: - His pick in the picker

    /// The picker's action, as the app wires it: the place the next turn talks to, and a held voice refused.
    @MainActor final class Rig {
        let app = ActiveAppTests.Rig()
        let store = Store()
        init() {
            app.instances.voice = { [store] in store.voices.voice(for: $0) }
        }
        @discardableResult func choose(_ voice: String) -> Bool { store.voices.choose(voice, for: app.turns.voicePlace) }
    }

    @Test func aFreeVoiceChosenWithAnAppActiveChangesOnlyThatAppsEntry() {
        let r = Rig()
        r.store.defaults.set(["clock": "v1", "calendar": "v3"], forKey: PlaceVoices.appsKey)
        r.app.turns.activated("clock")
        #expect(r.app.turns.voicePlace == "clock")
        #expect(r.choose("v4"))
        #expect(r.store.apps == ["clock": "v4", "calendar": "v3"])
        #expect(r.store.plain == "v2")
        // The voice it left is free again: the other app can take it.
        r.app.turns.activated("calendar")
        #expect(r.choose("v1"))
        #expect(r.store.apps == ["clock": "v4", "calendar": "v1"])
    }

    @Test func withNoAppActiveOrAtLevelTwoAPickChangesOnlyPlainsVoice() {
        let r = Rig()
        r.store.defaults.set(["clock": "v1", "calendar": "v3"], forKey: PlaceVoices.appsKey)
        // An app with no config is in front: the plain conversation.
        r.app.turns.activated("finder")
        #expect(r.app.turns.voicePlace == nil)
        #expect(r.choose("v4"))
        #expect(r.store.plain == "v4")
        #expect(r.store.apps == ["clock": "v1", "calendar": "v3"])
        // Level 2 talks to no app, whatever is in front.
        r.app.turns.activated("clock")
        r.app.conversation.setLevel(.handsFree)
        #expect(r.app.turns.voicePlace == nil)
        #expect(r.choose("v5"))
        #expect(r.store.plain == "v5")
        #expect(r.store.apps == ["clock": "v1", "calendar": "v3"])
    }

    @Test func aVoiceAnotherPlaceHoldsIsRefusedAndNothingChanges() {
        let r = Rig()
        r.store.defaults.set(["clock": "v1", "calendar": "v3"], forKey: PlaceVoices.appsKey)
        r.app.turns.activated("clock")
        #expect(!r.choose("v3"))  // calendar's
        #expect(!r.choose("v2"))  // plain's
        #expect(r.store.apps == ["clock": "v1", "calendar": "v3"])
        #expect(r.store.plain == "v2")
        r.app.turns.activated("finder")
        #expect(!r.choose("v1"))  // clock's, from the plain conversation
        #expect(r.store.plain == "v2")
        #expect(r.store.voices.holderNames(besides: "clock") { $0 ?? "Plain conversation" }
                == ["v3": "calendar", "v2": "Plain conversation"])
    }

    @Test(arguments: [11, 12, 13] as [UInt64])
    func afterAnySequenceOfPicksNoTwoPlacesHoldTheSameVoice(_ seed: UInt64) {
        let r = Rig()
        var random = SeededRandom(seed)
        let fronts = ["clock", "calendar", "finder"]
        for _ in 0..<200 {
            r.app.turns.activated(fronts.randomElement(using: &random)!)
            // The place's own voice is picked as the app does, at its first use.
            _ = r.store.voices.voice(for: r.app.turns.voicePlace)
            r.choose(Self.installed.randomElement(using: &random)!)
            let held = [r.store.plain!] + r.store.apps.values
            #expect(Set(held).count == held.count)
        }
    }

    // MARK: - Spoken

    @Test func eachReplyIsSpokenInItsPlacesVoiceAndAVoiceIsLoadedWhenItsInstanceStarts() async {
        let app = ActiveAppTests.Rig()
        let store = Store()
        var loaded: [String] = []
        app.instances.voice = { store.voices.voice(for: $0) }
        app.instances.loadVoice = { loaded.append($0) }
        app.running.insert("late")
        app.files["late"] = HostApp(name: "Late", tools: [], folder: URL(fileURLWithPath: "/tmp"))
        app.instances.launched("late")
        let late = store.apps["late"]
        #expect(late != nil && loaded == [late!])

        app.model("clock").passes = [[.text("It is noon.")]]
        app.turns.activated("clock")
        await app.talk("what time is it")
        let clock = store.apps["clock"]
        #expect(clock != nil && clock != "v2" && clock != late)
        #expect(app.speaker.voices == [clock])

        app.model(nil).passes = [[.text("Hello.")]]
        app.turns.activated("finder")
        await app.talk("hello")
        #expect(app.speaker.voices == ["v2"])
    }
}
