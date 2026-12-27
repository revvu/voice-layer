@preconcurrency import AVFoundation
import Foundation
import VoiceCore

/// The last second of input, so speech to text for a turn can start where his speech started, not where the
/// detector noticed it (up to about 0.4 s later, after the minimum speech of 0.3 s), and his first word survives.
/// No library covers it: AVAudioEngine keeps no history, and the speech-to-text engines start from their first
/// buffer; a ring of the tap's own buffers with their place on the input clock is all it needs.
/// Frozen by PreRollTests (keeps the last half second) and HandsFreeTests (a turn's transcript keeps its first word).
public struct PreRoll {
    public let seconds: Double
    /// Each buffer with its first sample's index on the input clock.
    public private(set) var buffers: [(start: Int, buffer: AVAudioPCMBuffer)] = []

    public init(seconds: Double = InputTap.defaultPreRoll) { self.seconds = seconds }

    public mutating func append(_ b: AVAudioPCMBuffer, start: Int) {
        buffers.append((start, b))
        let keep = Int(seconds * b.format.sampleRate)
        let end = start + Int(b.frameLength)
        while let first = buffers.first, first.start + Int(first.buffer.frameLength) <= end - keep {
            buffers.removeFirst()
        }
    }

    /// The buffers that hold any sample at or after `sample`.
    public func from(_ sample: Int) -> [AVAudioPCMBuffer] {
        buffers.filter { $0.start + Int($0.buffer.frameLength) > sample }.map(\.buffer)
    }

    public mutating func removeAll() { buffers.removeAll() }
}

/// The audio-thread side of hands-free listening: every frame from the sink goes to the pre-roll and, during a turn,
/// to speech to text, on the pushing thread; the detector (Silero and the turn rule) hears it on its own serial queue,
/// so a Smart Turn call (about 20 ms) never holds up the thread that delivers audio. Events are reported on that queue.
public final class InputTap: @unchecked Sendable {
    private let lock = NSLock()
    /// The speech that starts a turn (and, at level 3, interrupts); takes effect at the next reset().
    public var minSpeech = EndOfSpeech.minSpeech
    private var preRoll: PreRoll
    private var rate = 0.0
    private var clock = 0
    private var lastStart = 0
    private var capture: Holder?
    /// Bumped by reset() and a change of sample rate: frames queued under an older generation are dropped.
    private var generation = 0
    public var onEvent: ((SpeechEvent) -> Void)?
    /// Each Smart Turn answer (probability, seconds taken), on the detector's queue, for voice-check's log.
    public var onAsk: ((Float, Double) -> Void)?

    private let work = DispatchQueue(label: "voice.turn-detector")
    /// Touched only on `work`.
    private var detector: SileroTurnDetector?
    private var detectorGeneration = -1

    /// A second: the detector decides about 0.4 s after speech starts, and an interruption stops the reply before
    /// the turn's capture begins, so half a second left no margin.
    public static let defaultPreRoll = 1.0

    public init(preRoll: Double = InputTap.defaultPreRoll) {
        self.preRoll = PreRoll(seconds: preRoll)
    }

    /// Loads the turn models (once per process); throws, naming the missing file, before listening starts.
    public func load() throws { _ = try TurnModels.shared() }

    public func push(_ buffer: AVAudioPCMBuffer) {
        guard let copy = copyBuffer(buffer), let ch = copy.floatChannelData?[0] else { return }
        lock.lock()
        if rate != copy.format.sampleRate {
            rate = copy.format.sampleRate
            generation += 1
            clock = 0
            preRoll.removeAll()
        }
        preRoll.append(copy, start: clock)
        clock += Int(copy.frameLength)
        let target = capture
        let gen = generation, rate = self.rate, minSpeech = self.minSpeech
        lock.unlock()
        target?.push(copy)
        let samples = Array(UnsafeBufferPointer(start: ch, count: Int(copy.frameLength)))
        work.async { [self] in
            if detectorGeneration != gen {
                guard let models = try? TurnModels.shared() else { return }
                let d = SileroTurnDetector(sampleRate: rate, minSpeech: minSpeech, models: models)
                d.onAsk = { [weak self] p, s in self?.onAsk?(p, s) }
                detector = d
                detectorGeneration = gen
            }
            let events = detector!.feed(samples)
            lock.lock()
            guard gen == generation else { lock.unlock(); return }
            for e in events where e.kind == .started { lastStart = Int(e.at * rate) }
            lock.unlock()
            for e in events { onEvent?(e) }
        }
    }

    /// Waits until the detector has heard every frame pushed so far (tests push faster than real time).
    func waitForDetector() { work.sync {} }

    /// Starts a turn's capture from the last detected start of speech: the pre-roll from there, then every new frame.
    func beginCapture() -> Holder {
        lock.lock(); defer { lock.unlock() }
        let h = Holder()
        for b in preRoll.from(lastStart) { h.push(b) }
        capture = h
        return h
    }

    func endCapture() {
        lock.lock(); capture = nil; lock.unlock()
    }

    /// Forgets any speech in progress, after the frames already pushed.
    public func rearm() {
        work.async { [self] in detector?.reset() }
    }

    /// A fresh clock and detector, for a new watch.
    public func reset() {
        lock.lock()
        generation += 1
        rate = 0
        clock = 0
        lastStart = 0
        capture = nil
        preRoll.removeAll()
        lock.unlock()
    }
}

/// Hands-free listening over the frame sink (levels 2 and 3): the microphone in the app, file frames in voice-check.
@MainActor
public final class HandsFreeListener: SpeechWatching {
    let audio: AudioEngine
    public var stt: any SpeechToText
    public let tap: InputTap
    /// Starts the frames; true asks for echo cancellation (level 3).
    let startFrames: (Bool) throws -> AVAudioFormat
    let stopFrames: () -> Void
    public var onSpeech: ((SpeechEvent.Kind) -> Void)?
    /// Level 3's trigger, in seconds of speech.
    public var interruptMinSpeech = EndOfSpeech.interruptMinSpeech
    /// Every detector event with its audio-clock times, for voice-check.
    public var onEvent: ((SpeechEvent) -> Void)?
    private var format: AVAudioFormat?
    private var session: (any STTSession)?
    private var starting: Task<Void, Error>?
    private var watching = false

    public init(audio: AudioEngine, stt: any SpeechToText, tap: InputTap,
                startFrames: @escaping (Bool) throws -> AVAudioFormat, stopFrames: @escaping () -> Void) {
        self.audio = audio
        self.stt = stt
        self.tap = tap
        self.startFrames = startFrames
        self.stopFrames = stopFrames
        tap.onEvent = { [weak self] e in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.watching else { return }
                    self.onEvent?(e)
                    self.onSpeech?(e.kind)
                }
            }
        }
    }

    public func startWatching() throws { try startWatching(duringReplies: false) }

    public func startWatching(duringReplies: Bool) throws {
        guard !watching else { return }
        try tap.load()
        tap.minSpeech = duringReplies ? interruptMinSpeech : EndOfSpeech.minSpeech
        tap.reset()
        let tap = self.tap
        audio.sink.setConsumer { tap.push($0) }
        do {
            format = try startFrames(duringReplies)
        } catch {
            audio.sink.setConsumer(nil)
            throw error
        }
        watching = true
    }

    public func stopWatching() {
        guard watching else { return }
        watching = false
        cancel()
        audio.sink.setConsumer(nil)
        stopFrames()
    }

    public func rearm() { tap.rearm() }

    /// His turn starts: speech to text from the pre-roll at the detected start of speech, then live frames.
    public func begin() async throws {
        let hold = tap.beginCapture()
        guard let format else { throw ModelError("not listening") }
        let stt = self.stt
        let t = Task { @MainActor in
            let s = try await stt.session(format: format)
            self.session = s
            hold.attach(s)
        }
        starting = t
        try await t.value
    }

    public func end() async throws -> String {
        tap.endCapture()
        try? await starting?.value
        starting = nil
        guard let s = session else { return "" }
        session = nil
        return try await s.finish()
    }

    public func cancel() {
        tap.endCapture()
        starting?.cancel()
        starting = nil
        session?.cancel()
        session = nil
    }
}
