@preconcurrency import AVFoundation
import Foundation
import VoiceCore

/// The voice: one resident AVSpeechSynthesizer rendering each sentence with write(_:toBufferCallback:) and
/// scheduling its buffers on the engine's one player node.
/// scheduleBuffer plays them in the order scheduled, so no queue of our own is needed.
/// Each sentence names its voice (each app speaks in its own). The player is connected once, at launch, in one
/// fixed format, and every voice's buffers are converted into it; a voice is loaded once, ahead of its first reply.
/// A reply ends when every sentence has rendered and every buffer has completed, so the speaker never waits on sound
/// the output cannot play: a buffer is handed over only while the engine runs and the player plays, sound waiting on
/// an output that stopped is released (AudioEngine.releaseIfStopped), and text with nothing to say is never written,
/// since the synthesizer never answers for it. SpeechOutFinishTests freezes the rule.
@MainActor
public final class SpeechOut: Speaking {
    public var onStart: (() -> Void)?
    /// Every sentence handed to the voice, for voice-check.
    public var onSay: ((String) -> Void)?
    public private(set) var spoken: [String] = []
    /// For voice-check: buffers played, buffers the converter dropped, and buffers the output could not play
    /// (not handed over, or released by a stop) in this reply.
    public private(set) var playedBuffers = 0
    public let droppedBuffers = Locked(0)
    public let unplayedBuffers = Locked(0)
    public var rate: Float = AVSpeechUtteranceDefaultSpeechRate

    let audio: AudioEngine
    private let synth = AVSpeechSynthesizer()
    /// The speaker's own voice: a sentence that names none is spoken in it.
    public var voice: AVSpeechSynthesisVoice?
    /// The identifier of the voice this reply's last sentence was spoken in, for voice-check.
    public private(set) var replyVoice: String?
    private var resolved: [String: AVSpeechSynthesisVoice] = [:]
    private var loaded: Set<String> = []
    /// Bumped by stop() and reset(): callbacks from an older reply are ignored.
    private let generation = Locked(0)
    private var pendingWrites = 0
    private var pendingBuffers = 0
    private var started = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    /// FluidAudio's models, for the voices on FluidVoice's list.
    public let fluid: FluidModels
    /// Seconds from this reply's first sentence to its first buffer scheduled, for voice-check.
    public private(set) var firstBufferSeconds: Double?
    private var previewTask: Task<Void, Never>?
    /// Called when a preview has played to its end (not when it was stopped).
    public var onPreviewEnd: (() -> Void)?

    public init(audio: AudioEngine, fluid: FluidModels = FluidModels()) {
        self.audio = audio
        self.fluid = fluid
        audio.connectPlayer()
    }

    private func resolve(_ id: String) -> AVSpeechSynthesisVoice? {
        if let v = resolved[id] { return v }
        let v = AVSpeechSynthesisVoice(identifier: id)
        resolved[id] = v
        return v
    }

    /// The best installed Premium or Enhanced voice in the system language, else its default voice
    /// (Reading for Nerds' rule).
    public static func defaultVoice() -> AVSpeechSynthesisVoice? {
        let language = AVSpeechSynthesisVoice.currentLanguageCode()
        let downloaded = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == language && $0.quality != .default }
        return downloaded.max { $0.quality.rawValue < $1.quality.rawValue } ?? AVSpeechSynthesisVoice(language: language)
    }

    /// The Mac voices the picker offers: Ava (Premium) alone, when installed, the one Mac voice kept (Dec 7).
    /// Matched by name and quality, the way the picker has always labelled her "Ava (Premium)".
    public static func pickerVoices(installed: [MacVoice] = MacVoice.installed) -> [MacVoice] {
        installed.first { $0.name == "Ava" && $0.quality == .premium }.map { [$0] } ?? []
    }

    /// Loads a voice with a silent render, once (a cold voice can take seconds to start, a loaded one hundredths).
    /// It never touches the engine.
    public func warm(voice: AVSpeechSynthesisVoice?) async {
        if let voice, !loaded.insert(voice.identifier).inserted { return }
        let u = AVSpeechUtterance(string: ".")
        u.voice = voice
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            let once = Locked(false)
            synth.write(u) { buf in
                guard buf is AVAudioPCMBuffer else { return }
                if once.with({ let was = $0; $0 = true; return was }) { return }
                c.resume()
            }
        }
    }

    /// Loads the voice with this identifier, if it is installed. A FluidAudio voice's model starts loading in the
    /// background and this returns at once, so launch never waits on it.
    public func warm(_ id: String) async {
        if let fv = FluidVoice.voice(id) {
            fluid.prepareInBackground(fv.model)
        } else if let v = resolve(id) {
            await warm(voice: v)
        }
    }

    /// The picker's voice list, the one home of which voices Voice offers: the Mac's (pickerVoices), then
    /// FluidAudio's list, lightest model first, as id and label.
    public static func pickerRows(installed: [MacVoice] = MacVoice.installed) -> [(id: String, label: String)] {
        pickerVoices(installed: installed).map { ($0.id, $0.label) } + FluidVoice.all.map { ($0.id, $0.label) }
    }

    /// The name a preview says: the Mac voice's name, or the FluidAudio voice's.
    public static func name(_ id: String) -> String? {
        FluidVoice.voice(id)?.name ?? AVSpeechSynthesisVoice(identifier: id)?.name
    }

    /// Each place's voice, as the app keeps it: a stored voice stays while it is a row of the picker's list, and the
    /// automatic pick chooses among every row, open voices included, so each place can have a voice of its own.
    /// defaultVoice is the fallback for an empty list, which cannot happen while the list holds its open voices.
    public static func placeVoices(defaults: UserDefaults, installed: [MacVoice] = MacVoice.installed) -> PlaceVoices {
        let rows = pickerRows(installed: installed).map(\.id)
        return PlaceVoices(defaults: defaults, candidates: { rows }, resolves: { rows.contains($0) },
                           fallback: { defaultVoice()?.identifier })
    }

    public func reset() {
        generation.with { $0 += 1 }
        spoken = []
        started = false
        pendingWrites = 0
        pendingBuffers = 0
        playedBuffers = 0
        droppedBuffers.with { $0 = 0 }
        unplayedBuffers.with { $0 = 0 }
        replyVoice = nil
        endReply()
    }

    /// Forgets the reply's engines and lets a FluidAudio sentence in flight go (its sound is ignored by generation).
    private func endReply() {
        replyEngines = [:]
        fluidChain?.cancel()
        fluidChain = nil
        replyAsked = nil
        firstBufferSeconds = nil
    }

    /// Which engine a reply speaks a place's voice in, decided at the reply's first sentence in that voice.
    private enum Engine {
        case mac(AVSpeechSynthesisVoice?)
        case fluid(FluidVoice)
    }

    /// The engine for each voice this reply has used: a reply never switches engine midway, so its sentences keep
    /// their order on one queue. A FluidAudio voice whose model is not loaded speaks the whole reply in the
    /// fallback Mac voice (defaultVoice) while the model loads in the background.
    private var replyEngines: [String: Engine] = [:]
    /// The FluidAudio sentences of this reply, one after another: each waits on the one before.
    private var fluidChain: Task<Void, Never>?
    /// When this reply's first sentence was handed over, for the first-buffer log.
    private var replyAsked: Date?

    private func engine(for id: String?) -> Engine {
        let key = id ?? ""
        if let e = replyEngines[key] { return e }
        let e: Engine
        if let id, let fv = FluidVoice.voice(id) {
            if fluid.isLoaded(fv.model) {
                e = .fluid(fv)
            } else {
                fluid.prepareInBackground(fv.model)
                NSLog("Voice: \(fv.id) is not loaded yet; this reply speaks in the fallback voice")
                e = .mac(fallback)
            }
        } else {
            e = .mac(id.flatMap(resolve) ?? voice)
        }
        replyEngines[key] = e
        return e
    }

    /// The fallback Mac voice: the speaker's own, else the system's default.
    private lazy var fallback: AVSpeechSynthesisVoice? = voice ?? Self.defaultVoice()

    public func say(_ sentence: String, voice id: String?) {
        // The synthesizer never calls back for text with nothing to say, so it would never end its write.
        guard !sentence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        onSay?(sentence)
        let gen = generation.with { $0 }
        pendingWrites += 1
        if replyAsked == nil { replyAsked = Date() }
        let feed = sentencePath(gen: gen, sentence: sentence)
        switch engine(for: id) {
        case .mac(let v):
            let u = AVSpeechUtterance(string: sentence)
            u.voice = v
            u.rate = rate
            replyVoice = v?.identifier
            synth.write(u) { buf in
                if let pcm = buf as? AVAudioPCMBuffer { feed(pcm) }
            }
        case .fluid(let fv):
            replyVoice = fv.id
            let previous = fluidChain
            let fluid = fluid
            fluidChain = Task { @MainActor [weak self] in
                await previous?.value
                var sound: AVAudioPCMBuffer?
                if self?.generation.with({ $0 }) == gen {
                    do { sound = try await fluid.synthesize(sentence, voice: fv) } catch {
                        NSLog("Voice: \(fv.id) could not speak a sentence: \(error)")
                    }
                }
                let rate = fv.model.sampleRate
                for chunk in sound.map(Self.chunks) ?? [] { feed(chunk) }
                feed(FluidModels.buffer([], rate: rate))
            }
        }
    }

    /// FluidAudio's sentence, in pieces of a tenth of a second, as the Mac's synthesizer hands its sound over.
    nonisolated static func chunks(_ buf: AVAudioPCMBuffer) -> [AVAudioPCMBuffer] {
        let step = AVAudioFrameCount(buf.format.sampleRate / 10)
        var out: [AVAudioPCMBuffer] = []
        var at: AVAudioFrameCount = 0
        while at < buf.frameLength {
            let n = min(step, buf.frameLength - at)
            let piece = AVAudioPCMBuffer(pcmFormat: buf.format, frameCapacity: n)!
            piece.frameLength = n
            piece.floatChannelData![0].update(from: buf.floatChannelData![0] + Int(at), count: Int(n))
            out.append(piece)
            at += n
        }
        return out
    }

    /// The one path every sentence's sound takes, whichever engine made it: each buffer is converted into the
    /// player's format, counted, and scheduled; an empty buffer ends the sentence. The finish rule and the stop rule
    /// live here, once. It is called on the engine's own thread.
    private func sentencePath(gen: Int, sentence: String) -> @Sendable (AVAudioPCMBuffer) -> Void {
        let audio = audio
        let target = audio.playerFormat
        let first = Locked(true)
        let heard = Locked(false)
        let ended = Locked(false)
        // This sentence's converter into the player's format, made at its first buffer.
        let stream = Locked<Convert.Stream?>(nil)
        return { [weak self] pcm in
            guard let self, self.generation.with({ $0 }) == gen else { return }
            let last = pcm.frameLength == 0
            // The synthesizer marks the end with an empty buffer, and on macOS 26 sends that marker twice;
            // counting both would finish the next reply before it is heard.
            if last, ended.with({ let was = $0; $0 = true; return was }) { return }
            let converter = stream.with { s -> Convert.Stream? in
                if s == nil, !last, let target { s = Convert.Stream(from: pcm.format, to: target) }
                return s
            }
            // The end marker flushes what the converter still holds.
            if let b = converter?.convert(last ? nil : pcm) {
                if b.frameLength > 0 {
                    // The first buffer the output takes starts the sentence; one it cannot play is counted and let go.
                    let isFirst = first.with { $0 }
                    // Counted before the buffer is handed over, so its completion can never come first.
                    DispatchQueue.main.async { MainActor.assumeIsolated { self.scheduled(gen) } }
                    let taken = audio.schedule(b) { didPlay in
                        DispatchQueue.main.async {
                            MainActor.assumeIsolated { self.played(gen, sentence: sentence, heard: heard, didPlay: didPlay) }
                        }
                    }
                    if !taken {
                        self.unplayedBuffers.with { $0 += 1 }
                        DispatchQueue.main.async { MainActor.assumeIsolated { self.unscheduled(gen) } }
                    } else if isFirst {
                        first.with { $0 = false }
                        DispatchQueue.main.async { MainActor.assumeIsolated { self.sentenceScheduled(gen) } }
                    }
                }
            } else if !last || converter != nil {
                self.droppedBuffers.with { $0 += 1 }
            }
            if last { DispatchQueue.main.async { MainActor.assumeIsolated { self.wrote(gen) } } }
        }
    }

    private func scheduled(_ gen: Int) {
        guard gen == generation.with({ $0 }) else { return }
        pendingBuffers += 1
    }

    private func sentenceScheduled(_ gen: Int) {
        guard gen == generation.with({ $0 }), !started else { return }
        started = true
        if let asked = replyAsked {
            let seconds = Date().timeIntervalSince(asked)
            firstBufferSeconds = seconds
            NSLog("Voice: first buffer of the reply scheduled %.2f s after its first sentence (%@)", seconds,
                  replyVoice ?? "default voice")
        }
        onStart?()
    }

    /// A buffer the output did not take.
    private func unscheduled(_ gen: Int) {
        guard gen == generation.with({ $0 }) else { return }
        pendingBuffers -= 1
        drainIfDone()
    }

    /// `heard` is the sentence's own flag: it counts as spoken once a buffer of it has really played, which in a
    /// healthy reply is its first. A buffer a stop released did not play.
    private func played(_ gen: Int, sentence: String, heard: Locked<Bool>, didPlay: Bool) {
        guard gen == generation.with({ $0 }) else { return }
        pendingBuffers -= 1
        if didPlay {
            playedBuffers += 1
            if !heard.with({ let was = $0; $0 = true; return was }) { spoken.append(sentence) }
        } else {
            unplayedBuffers.with { $0 += 1 }
        }
        drainIfDone()
    }

    private func wrote(_ gen: Int) {
        guard gen == generation.with({ $0 }) else { return }
        pendingWrites -= 1
        drainIfDone()
    }

    private func drainIfDone() {
        guard pendingWrites <= 0, pendingBuffers <= 0 else { return }
        let w = waiters
        waiters = []
        w.forEach { $0.resume() }
    }

    public func finish() async {
        if pendingWrites <= 0 && pendingBuffers <= 0 { return }
        // Sound already handed to an output that has since stopped would never complete.
        audio.releaseIfStopped()
        if pendingWrites <= 0 && pendingBuffers <= 0 { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    // MARK: - The preview

    /// Plays one short line in the voice, as a reply of its own, once its model is ready: a FluidAudio voice whose
    /// model is not loaded waits for the load. A preview still playing is stopped first.
    public func preview(_ line: String, voice id: String) {
        stopPreview()
        previewTask = Task { [weak self] in
            if let fv = FluidVoice.voice(id) {
                do { try await self?.fluid.prepare(fv.model) } catch { return }
            }
            guard let self, !Task.isCancelled else { return }
            do { try audio.start() } catch {
                NSLog("Voice: the audio output did not start for a preview: \(error.localizedDescription)")
                return
            }
            reset()
            say(line, voice: id)
            await finish()
            guard !Task.isCancelled else { return }
            previewTask = nil
            onPreviewEnd?()
        }
    }

    /// Stops a preview still playing, if any.
    public func stopPreview() {
        guard let t = previewTask else { return }
        previewTask = nil
        t.cancel()
        stop()
    }

    public func stop() {
        generation.with { $0 += 1 }
        synth.stopSpeaking(at: .immediate)
        audio.player.stop()
        if audio.engine.isRunning { try? AudioEngine.avf { audio.player.play() } }
        pendingWrites = 0
        pendingBuffers = 0
        endReply()
        drainIfDone()
    }
}

extension SpeechOut: VoicePreviewing {}

/// A Mac voice as the picker sees it: its identifier, name and quality. A value, so tests can hand the picker a Mac
/// voice list of their own.
public struct MacVoice: Equatable, Sendable {
    public let id: String
    public let name: String
    public let quality: AVSpeechSynthesisVoiceQuality

    public init(id: String, name: String, quality: AVSpeechSynthesisVoiceQuality) {
        self.id = id
        self.name = name
        self.quality = quality
    }

    public init(_ v: AVSpeechSynthesisVoice) { self.init(id: v.identifier, name: v.name, quality: v.quality) }

    /// The voices installed on this Mac.
    public static var installed: [MacVoice] { AVSpeechSynthesisVoice.speechVoices().map(MacVoice.init) }

    /// "Ava (Premium)", "Zoe (Enhanced)", "Eddy".
    public var label: String {
        switch quality {
        case .premium: return "\(name) (Premium)"
        case .enhanced: return "\(name) (Enhanced)"
        default: return name
        }
    }
}
