import Foundation
import Observation

// What this is for: each place speaks in its own voice, so he can tell by ear which app is talking. A place is an
// app with a config, or the plain conversation.
// Why custom: no library assigns distinct voices to an app's conversations; what is left after the Mac's own voice
// list and UserDefaults is one rule (fewest holders, at random) and one accessor around it. VoicePickTests' table
// freezes the rule with a seeded random source, and PlaceVoicesTests the accessor.

/// The rule: a uniform pick among the candidates the fewest places hold, so a free voice whenever one is free.
/// It knows nothing about apps or the plain conversation.
public enum VoicePick {
    /// `candidates` are voice identifiers in the picker's order; `holders` maps a voice to how many places hold it
    /// (a voice not in it is held by none). Nil when there are no candidates.
    public static func pick(candidates: [String], holders: [String: Int],
                            random: inout some RandomNumberGenerator) -> String? {
        guard let fewest = candidates.map({ holders[$0] ?? 0 }).min() else { return nil }
        return candidates.filter { (holders[$0] ?? 0) == fewest }.randomElement(using: &random)
    }
}

/// Each place's voice, kept per Mac in UserDefaults: apps in one dictionary, "appVoices", bundle identifier to voice
/// identifier; the plain conversation under "voice", the key his pick lived in before apps had voices, so that pick
/// carries over and counts as held. A place is named by its app's bundle identifier; nil is the plain conversation.
/// Nothing is written to an app's config file or its folder.
@MainActor
@Observable
public final class PlaceVoices {
    public static let appsKey = "appVoices"
    public static let plainKey = "voice"

    @ObservationIgnored private let defaults: UserDefaults
    /// The voices a pick chooses among, in the picker's order (SpeechOut.pickerRows in the app).
    @ObservationIgnored private let candidates: () -> [String]
    /// Whether a stored voice is still one to keep (in the app: a row of the picker's list).
    @ObservationIgnored private let resolves: (String) -> Bool
    /// The voice when there is nothing to pick from (SpeechOut.defaultVoice in the app).
    @ObservationIgnored private let fallback: () -> String?
    @ObservationIgnored private var random: AnyRandom
    /// One line per pick.
    @ObservationIgnored public var log: (String) -> Void = { NSLog("%@", $0) }
    /// Bumped by every write, so a view that read a voice is drawn again when one changes.
    private var writes = 0

    public init(defaults: UserDefaults, candidates: @escaping () -> [String], resolves: @escaping (String) -> Bool,
                fallback: @escaping () -> String? = { nil },
                random: any RandomNumberGenerator = SystemRandomNumberGenerator()) {
        self.defaults = defaults
        self.candidates = candidates
        self.resolves = resolves
        self.fallback = fallback
        self.random = AnyRandom(base: random)
    }

    /// The one rule for when a pick happens: the place's stored voice while it resolves; otherwise one is
    /// picked among the candidates the fewest places hold, stored, and returned. With nothing to pick from it is the
    /// fallback, and nothing is stored.
    public func voice(for place: String?) -> String? {
        if let stored = stored(place), resolves(stored) { return stored }
        var holders: [String: Int] = [:]
        for (holder, voice) in entries where holder != place { holders[voice, default: 0] += 1 }
        guard let pick = VoicePick.pick(candidates: candidates(), holders: holders, random: &random) else {
            return fallback()
        }
        store(pick, for: place)
        log("Voice: voice picked \(place ?? "plain") \(pick)")
        return pick
    }

    /// His pick in the picker: sets the place's voice, unless another place holds that voice (its row is grey).
    /// True when the voice is now the place's.
    @discardableResult
    public func choose(_ voice: String, for place: String?) -> Bool {
        guard !entries.contains(where: { $0.1 == voice && $0.0 != place }) else { return false }
        if stored(place) != voice { store(voice, for: place) }
        return true
    }

    /// The picker's quiet text beside a voice another place holds: voice identifier to that place's name, as
    /// `name` gives it (nil: the plain conversation). Voices shared for want of a free one name each holder.
    public func holderNames(besides place: String?, name: (String?) -> String) -> [String: String] {
        var out: [String: [String]] = [:]
        for (holder, voice) in entries where holder != place { out[voice, default: []].append(name(holder)) }
        return out.mapValues { $0.sorted().joined(separator: ", ") }
    }

    /// Every stored entry: the plain conversation's, then each app's.
    private var entries: [(String?, String)] {
        _ = writes
        let plain = defaults.string(forKey: Self.plainKey).map { [(String?.none, $0)] } ?? []
        return plain + apps.map { (Optional($0.key), $0.value) }
    }

    private var apps: [String: String] { defaults.dictionary(forKey: Self.appsKey) as? [String: String] ?? [:] }

    private func stored(_ place: String?) -> String? {
        _ = writes
        guard let place else { return defaults.string(forKey: Self.plainKey) }
        return apps[place]
    }

    private func store(_ voice: String, for place: String?) {
        if let place {
            var a = apps
            a[place] = voice
            defaults.set(a, forKey: Self.appsKey)
        } else {
            defaults.set(voice, forKey: Self.plainKey)
        }
        writes += 1
    }
}

/// The injected random source, as one concrete generator the rule can take.
private struct AnyRandom: RandomNumberGenerator {
    var base: any RandomNumberGenerator
    mutating func next() -> UInt64 { base.next() }
}

extension AppTurns {
    /// The place whose voice the picker shows and sets: the app the next turn talks to, by its bundle identifier;
    /// nil for the plain conversation, and always at levels 2 and 3.
    public var voicePlace: String? { nextTurnApp == nil ? nil : activeApp }
}

/// What plays a short line in a voice when he picks it: SpeechOut in the app.
@MainActor
public protocol VoicePreviewing: AnyObject {
    /// Plays the line in the voice, stopping a preview still playing.
    func preview(_ line: String, voice: String)
    /// Stops a preview still playing, if any.
    func stopPreview()
}

/// His pick in the picker's Voice section, and the preview that answers it: a pick while the conversation is at rest
/// sets the voice and says "Hi, I'm" and the voice's name in it; a pick while it listens for speech sets the voice
/// with no preview (the microphone would hear it); while a turn or a reply is under way the pick is refused, as
/// before. A refused pick (a voice another place holds) plays nothing; a new pick stops a preview still playing.
@MainActor
public final class VoiceChoice {
    private let voices: PlaceVoices
    private let speaker: VoicePreviewing
    private let name: (String) -> String?

    public init(voices: PlaceVoices, speaker: VoicePreviewing, name: @escaping (String) -> String?) {
        self.voices = voices
        self.speaker = speaker
        self.name = name
    }

    public static func line(_ name: String) -> String { "Hi, I'm \(name)." }

    /// True when the voice is now the place's.
    @discardableResult
    public func choose(_ id: String, for place: String?, phase: Phase) -> Bool {
        guard phase == .idle || phase == .waiting else { return false }
        guard voices.choose(id, for: place) else { return false }
        speaker.stopPreview()
        if phase == .idle, let name = name(id) { speaker.preview(Self.line(name), voice: id) }
        return true
    }
}

extension PlaceVoices {
    /// Every voice some place holds.
    public var held: Set<String> { Set(entries.map(\.1)) }
}
