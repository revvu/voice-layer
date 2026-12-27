@preconcurrency import AVFoundation
import ExceptionCatcher
import Foundation

/// Where microphone frames go. The input tap pushes into it; levels 2 and 3 read the same sink,
/// and voice-check pushes file frames into it instead of the microphone.
public final class FrameSink: @unchecked Sendable {
    private let lock = NSLock()
    private var consumer: ((AVAudioPCMBuffer) -> Void)?

    public init() {}

    public func setConsumer(_ c: ((AVAudioPCMBuffer) -> Void)?) {
        lock.lock(); consumer = c; lock.unlock()
    }

    public func push(_ buffer: AVAudioPCMBuffer) {
        lock.lock(); let c = consumer; lock.unlock()
        c?(buffer)
    }
}

/// The app's one AVAudioEngine, for input and output: the microphone's tap feeds the frame sink, and the
/// voice plays through a player node on the same engine, so level 3 can cancel its echo without rebuilding.
public final class AudioEngine: @unchecked Sendable {
    public let engine = AVAudioEngine()
    public let player = AVAudioPlayerNode()
    public let sink = FrameSink()
    /// The microphone's level, 0 to 1, on the main queue.
    public var onInputLevel: ((Double) -> Void)?
    /// The voice's level, 0 to 1, on the main queue.
    public var onOutputLevel: ((Double) -> Void)?
    public private(set) var playerFormat: AVAudioFormat?
    /// Level 3's echo cancellation: off, on, or failed to turn on (then the microphone runs raw, and level 3 needs
    /// headphones on that Mac).
    public private(set) var voiceProcessing: VoiceProcessing = .off
    /// The host time, in seconds, just after the voice's last audible sample was rendered (voice-check's stop latency).
    public let lastVoiceSample = Locked<Double?>(nil)
    private var micTapped = false
    /// The echo-cancellation wish last passed to startMicrophone, which a restart asks for again.
    private var micWish = false
    /// Whether start() ran since the last stop(): macOS stops the engine itself on a device change, so
    /// engine.isRunning cannot say whether it was meant to run.
    private var meantToRun = false
    private let restartScheduled = Locked(false)
    /// When the last restart ran; internal so SpeechOutFinishTests can stand in for one that just ran.
    var lastRestart: Date?
    private var observer: NSObjectProtocol?
    /// Device changes handled, on the main queue (one per scheduled restart, however many notifications it coalesced).
    public private(set) var deviceChanges = 0
    /// Restarts run after a device change.
    public private(set) var restarts = 0
    /// The last device change: when its notification came, when its restart finished, and the step taken.
    public private(set) var lastDeviceChange: (notified: Date, done: Date, step: DeviceChangeStep)?

    public enum VoiceProcessing: Equatable, Sendable {
        case off, on
        case failed(String)
    }

    public init() {
        engine.attach(player)
        // Apple's contract (AVAudioEngineConfigurationChange): when the input or output hardware's channel count or
        // sample rate changes, the engine stops itself and posts this. The handler only schedules the restart.
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine,
                                                          queue: nil) { [weak self] _ in
            self?.scheduleDeviceChange(at: Date())
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    // MARK: - AVFAudio's failures are Swift errors

    /// Makes one AVFAudio call that can refuse by raising, and throws the refusal as a Swift error.
    ///
    /// The rule: an Objective-C exception never unwinds through Swift. AVFAudio reports a broken precondition (a
    /// tap on a bus that has one, a tap format the input hardware no longer has, a buffer in a format the player
    /// was not connected with) by raising one. Swift cannot catch it: uncaught, it aborts the app (the Dec 7 crash
    /// on quit, in the microphone's restart after a device change); caught further up by AppKit's event loop, it
    /// has unwound through Swift's concurrency runtime and left the main thread's executor state pointing at a dead
    /// stack frame, so the next main-actor check, such as MainActor.assumeIsolated, crashes far from the cause (the
    /// Dec 7 crash on launch; swiftlang/swift#89197). So every call in this engine that AVFAudio can refuse goes
    /// through here, and the callers' own error handling decides what a refusal means.
    ///
    /// No library makes AVFAudio throw; ExceptionCatcher (MIT) is the Objective-C @try this needs, caught right at
    /// the call. Keep `call` to the AVFAudio call alone: a Swift `defer` or lock inside it would be skipped by the
    /// unwind. AVFAudioRaiseTests freezes it.
    @discardableResult
    static func avf<T>(_ call: () throws -> T) throws -> T {
        try ExceptionCatcher.catch(callback: call)
    }

    /// Connects the player once, before the engine first starts, in one fixed format: float samples, one channel
    /// (every Mac voice renders one), at the output's sample rate. The speaker converts every voice into it, so a
    /// change of voice never rewires the engine, which would stop the microphone running on it.
    public func connectPlayer() {
        guard playerFormat == nil else { return }
        let rate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate > 0 ? rate : 48000, channels: 1,
                                   interleaved: false)!
        do {
            try Self.avf { engine.connect(player, to: engine.mainMixerNode, format: format) }
            try Self.avf {
                player.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buf, when in
                    if let end = Self.lastAudibleEnd(buf, when) { self?.lastVoiceSample.with { $0 = end } }
                    let level = Self.level(buf)
                    DispatchQueue.main.async { self?.onOutputLevel?(level) }
                }
            }
            playerFormat = format
        } catch {
            NSLog("Voice: the voice's output could not be connected: \(error.localizedDescription)")
        }
    }

    /// A fresh engine start always starts the player fresh: after macOS stopped the engine, the player still reports
    /// playing and would otherwise never play again.
    public func start() throws {
        output.lock(); defer { output.unlock() }
        meantToRun = true
        if !engine.isRunning {
            stopPlayer()
            try Self.avf {
                engine.prepare()
                try engine.start()
            }
        }
        if !player.isPlaying { try Self.avf { player.play() } }
    }

    /// Stopping the player fires its scheduled buffers' completions, so a reply waiting on them never hangs.
    public func stop() {
        output.lock(); defer { output.unlock() }
        meantToRun = false
        stopMicrophone()
        stopPlayer()
        engine.stop()
    }

    // MARK: - The output's one rule: never wait on sound it cannot play

    /// Held while the output starts, stops or takes a buffer, so a buffer is never handed to a player that a stop on
    /// another thread is about to leave stopped (a buffer on a stopped player never completes).
    private let output = NSRecursiveLock()
    /// Bumped each time this engine stops its player: a buffer whose completion fires after a bump was released, not played.
    private let playerStops = Locked(0)

    /// Whether sound handed over now would play: the engine runs and the player plays. isPlaying alone is not enough,
    /// since the player keeps reporting playing after macOS stopped the engine.
    public var canPlay: Bool { engine.isRunning && player.isPlaying }

    private func stopPlayer() {
        playerStops.with { $0 += 1 }
        player.stop()
    }

    /// Schedules a buffer only if the output can play it, and returns whether it did. `completion` runs once, on the
    /// player's thread, with true if the buffer played and false if a stop released it.
    /// When the output cannot play, sound already waiting is released first (see `releaseIfStopped`).
    func schedule(_ buffer: AVAudioPCMBuffer, completion: @escaping @Sendable (_ played: Bool) -> Void) -> Bool {
        output.lock(); defer { output.unlock() }
        guard canPlay else {
            releaseIfStopped()
            return false
        }
        let at = playerStops.with { $0 }
        do {
            try Self.avf {
                player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [playerStops] _ in
                    completion(playerStops.with { $0 } == at)
                }
            }
        } catch {
            NSLog("Voice: a buffer of the voice was refused: \(error.localizedDescription)")
            return false
        }
        return true
    }

    /// When the engine is not running but the player still holds sound (macOS stopped the engine, or a restart was
    /// skipped or failed), stops the player, so every waiting buffer's completion fires as unplayed. Apple's contract
    /// (AVAudioPlayerNode.h): a buffer's completion is called once it is consumed "or the player is stopped"; an
    /// engine that stopped itself stops neither. A running engine is never touched, so a healthy reply plays on.
    public func releaseIfStopped() {
        output.lock(); defer { output.unlock() }
        guard !engine.isRunning, player.isPlaying else { return }
        NSLog("Voice: the audio output is not running; sound waiting on it is released unplayed")
        stopPlayer()
    }

    // MARK: - Device changes

    /// What a change of the Mac's microphone or speakers calls for.
    public enum DeviceChangeStep: Equatable, Sendable {
        /// Nothing was running: the next start() starts fresh.
        case none
        /// The voice was running without the microphone: stop, then start().
        case restartOutput
        /// The microphone was tapped: stop, then startMicrophone with the same echo-cancellation wish.
        case restartMicrophone(voiceProcessing: Bool)
        /// A restart ran less than `minInterval` ago (the restart's own notification): skipped and logged.
        case skip
    }

    public static let minRestartInterval = 0.5

    /// The one rule, kept pure: DeviceChangeTests covers every input.
    public static func deviceChangeStep(wasRunning: Bool, micTapped: Bool, wish: Bool,
                                        sinceLastRestart: Double?) -> DeviceChangeStep {
        guard wasRunning || micTapped else { return .none }
        if let since = sinceLastRestart, since < minRestartInterval { return .skip }
        return micTapped ? .restartMicrophone(voiceProcessing: wish) : .restartOutput
    }

    /// Notifications that arrive before the scheduled restart runs give one restart.
    func scheduleDeviceChange(at notified: Date) {
        let already = restartScheduled.with { s -> Bool in let was = s; s = true; return was }
        if already { return }
        DispatchQueue.main.async { [weak self] in self?.handleDeviceChange(notified: notified) }
    }

    /// When macOS says the audio setup changed, restart what was running, listening included, as it was.
    ///
    /// No library covers this: Apple's documented contract is that the engine stops and the app restarts it.
    /// AudioKit (MIT) wraps the same AVAudioEngine and would still need it; SimplyCoreAudio is archived.
    /// DeviceChangeTests freezes the rule and its scheduling; `voice-check --device-switch` proves it on real
    /// speakers through this engine and SpeechOut.
    func handleDeviceChange(notified: Date) {
        // The speaker's buffers wait for the restart rather than land between its stop and its start.
        output.lock(); defer { output.unlock() }
        restartScheduled.with { $0 = false }
        deviceChanges += 1
        let mic = micTapped, wish = micWish
        let step = Self.deviceChangeStep(wasRunning: meantToRun, micTapped: mic, wish: wish,
                                         sinceLastRestart: lastRestart.map { Date().timeIntervalSince($0) })
        let t0 = Date()
        var error: Error?
        switch step {
        case .none:
            break
        case .skip:
            NSLog("Voice: audio devices changed; restart skipped, one ran under \(Self.minRestartInterval) s ago")
        case .restartOutput, .restartMicrophone:
            stop()
            do {
                if case .restartMicrophone(let w) = step { _ = try startMicrophone(voiceProcessing: w) } else { try start() }
            } catch let e {
                // A device with no channels, or one that vanished: leave the engine stopped; the next turn's start()
                // tries again.
                error = e
                stop()
            }
            restarts += 1
            lastRestart = Date()
            // The input node is read only when the microphone was tapped: on a Mac that never granted the
            // microphone, touching it waits on the permission prompt.
            let input = mic ? "\(engine.inputNode.outputFormat(forBus: 0))" : "untouched"
            NSLog("Voice: audio devices changed; restarted \(mic ? "the microphone and voice" : "the voice") in "
                  + String(format: "%.3f s", Date().timeIntervalSince(t0))
                  + "; input \(input); output \(engine.outputNode.outputFormat(forBus: 0))"
                  + (error.map { "; failed: \($0.localizedDescription)" } ?? ""))
        }
        // Whatever the step, sound must not wait on an engine that is not running (a skipped or failed restart).
        releaseIfStopped()
        lastDeviceChange = (notified, Date(), step)
    }

    /// Starts the microphone into the sink and returns its format. Touches the input node, which asks for
    /// the microphone permission the first time, so voice-check never calls it.
    /// `voiceProcessing` (level 3) turns on macOS's echo cancellation first: the voice plays through the player on
    /// this same engine, so the canceller knows what it is playing and removes it from what the microphone hears.
    /// Where it fails to turn on, the microphone runs raw.
    public func startMicrophone(voiceProcessing wanted: Bool = false) throws -> AVAudioFormat {
        micWish = wanted
        let input = engine.inputNode
        if input.isVoiceProcessingEnabled != wanted {
            stopMicrophone()
            if engine.isRunning { engine.stop() }
            do {
                try Self.avf { try input.setVoiceProcessingEnabled(wanted) }
                // Leave other apps' sound as loud as voice processing allows.
                input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
                voiceProcessing = wanted ? .on : .off
            } catch {
                voiceProcessing = wanted ? .failed(error.localizedDescription) : .off
                NSLog("Voice: echo cancellation \(wanted ? "did not turn on" : "did not turn off"): \(error.localizedDescription)")
            }
        }
        var format = Self.tapFormat(node: input.outputFormat(forBus: 0), hardware: input.inputFormat(forBus: 0))
        if !micTapped {
            do {
                try tapMicrophone(format)
            } catch {
                // The hardware changed its rate between the read and the tap, as a Bluetooth headset does when it
                // switches to its headset microphone. Resetting the engine makes the input node read the device
                // again, and the tap is tried once more at what the node reads now.
                NSLog("Voice: the microphone's tap at \(format) was refused (\(error.localizedDescription)); "
                      + "resetting the engine and trying again")
                if engine.isRunning { engine.stop() }
                engine.reset()
                format = Self.tapFormat(node: input.outputFormat(forBus: 0), hardware: input.inputFormat(forBus: 0))
                try tapMicrophone(format)
            }
            micTapped = true
        }
        try start()
        return format
    }

    /// The input tap's format: the input node's output format at the hardware's live sample rate.
    ///
    /// AVFAudio refuses a tap whose sample rate differs from the input hardware's ("Failed to create tap due to
    /// format mismatch"). The node's output format can be stale. AirPods report 48 kHz until their microphone opens,
    /// then run at 24 kHz. The node keeps 48 kHz, while inputFormat(forBus: 0) reads the device's 24 kHz. Only the
    /// rate comes from the hardware: with echo cancellation on, the hardware's channel count is not the node's.
    /// TapFormatTests freezes it.
    static func tapFormat(node: AVAudioFormat, hardware: AVAudioFormat) -> AVAudioFormat {
        guard hardware.sampleRate > 0, hardware.sampleRate != node.sampleRate,
              let live = AVAudioFormat(commonFormat: node.commonFormat, sampleRate: hardware.sampleRate,
                                       channels: node.channelCount, interleaved: node.isInterleaved)
        else { return node }
        return live
    }

    private func tapMicrophone(_ format: AVAudioFormat) throws {
        try Self.avf {
            engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buf, _ in
                guard let self else { return }
                self.sink.push(buf)
                let level = Self.level(buf)
                DispatchQueue.main.async { self.onInputLevel?(level) }
            }
        }
    }

    public func stopMicrophone() {
        guard micTapped else { return }
        engine.inputNode.removeTap(onBus: 0)
        micTapped = false
    }

    /// Where a rendered buffer's last sample above -60 dBFS ends, in host seconds, or nil if it is silent.
    static func lastAudibleEnd(_ buf: AVAudioPCMBuffer, _ when: AVAudioTime) -> Double? {
        guard when.isHostTimeValid, let ch = buf.floatChannelData?[0] else { return nil }
        var i = Int(buf.frameLength) - 1
        while i >= 0, abs(ch[i]) < 0.001 { i -= 1 }
        guard i >= 0 else { return nil }
        return AVAudioTime.seconds(forHostTime: when.hostTime) + Double(i + 1) / buf.format.sampleRate
    }

    /// RMS level mapped from -50 dBFS (0) to -10 dBFS (1).
    public static func level(_ buf: AVAudioPCMBuffer) -> Double {
        guard let ch = buf.floatChannelData?[0], buf.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<Int(buf.frameLength) { sum += ch[i] * ch[i] }
        let rms = sqrt(sum / Float(buf.frameLength))
        let db = 20 * log10(max(rms, 1e-7))
        return Double(min(max((db + 50) / 40, 0), 1))
    }
}

/// Converts a buffer to another format (sample rate, channels, sample type).
enum Convert {
    static func buffer(_ input: AVAudioPCMBuffer, to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        if input.format == format { return input }
        guard let conv = AVAudioConverter(from: input.format, to: format) else { return nil }
        let ratio = format.sampleRate / input.format.sampleRate
        let capacity = AVAudioFrameCount(Double(input.frameLength) * ratio) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var fed = false
        var error: NSError?
        conv.convert(to: out, error: &error) { _, status in
            if fed { status.pointee = .endOfStream; return nil }
            fed = true
            status.pointee = .haveData
            return input
        }
        return error == nil ? out : nil
    }

    /// One utterance's converter: fed the synthesizer's buffers in order and flushed at the end, so the resampler
    /// sees one continuous signal. A voice's buffers are a few milliseconds long, and converting each alone to
    /// another sample rate clicks at every seam (the per-voice spike measured it); AVAudioConverter keeps the
    /// signal's state between calls, and this only feeds it. ConvertStreamTests freezes it against one conversion
    /// of the whole signal.
    final class Stream {
        private let converter: AVAudioConverter?
        private let format: AVAudioFormat
        /// The format it converts from.
        let source: AVAudioFormat

        /// Nil when no converter exists between the two formats.
        init?(from: AVAudioFormat, to: AVAudioFormat) {
            format = to
            source = from
            if from == to {
                converter = nil
            } else {
                guard let c = AVAudioConverter(from: from, to: to) else { return nil }
                converter = c
            }
        }

        /// The next buffer, converted; `nil` flushes what the converter still holds. The result may be empty;
        /// nil is a failed conversion.
        func convert(_ input: AVAudioPCMBuffer?) -> AVAudioPCMBuffer? {
            guard let converter else { return input ?? AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1) }
            let frames = Double(input?.frameLength ?? 0) * format.sampleRate / converter.inputFormat.sampleRate
            guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames) + 4096) else { return nil }
            var fed = false
            var error: NSError?
            converter.convert(to: out, error: &error) { _, status in
                guard let input, !fed else {
                    status.pointee = input == nil ? .endOfStream : .noDataNow
                    return nil
                }
                fed = true
                status.pointee = .haveData
                return input
            }
            return error == nil ? out : nil
        }
    }

    /// Channel 0 as floats at 16 kHz.
    static func mono16k(_ buffers: [AVAudioPCMBuffer]) -> [Float] {
        let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
        guard let first = buffers.first else { return [] }
        // Join, then convert once, so the resampler sees one continuous signal.
        let total = buffers.reduce(0) { $0 + Int($1.frameLength) }
        guard let joined = AVAudioPCMBuffer(pcmFormat: first.format, frameCapacity: AVAudioFrameCount(total)) else { return [] }
        for b in buffers where b.format == first.format {
            let n = Int(b.frameLength), at = Int(joined.frameLength)
            for c in 0..<Int(first.format.channelCount) {
                if let src = b.floatChannelData?[c], let dst = joined.floatChannelData?[c] {
                    (dst + at).update(from: src, count: n)
                } else if let src = b.int16ChannelData?[c], let dst = joined.int16ChannelData?[c] {
                    (dst + at).update(from: src, count: n)
                }
            }
            joined.frameLength += AVAudioFrameCount(n)
        }
        guard let out = buffer(joined, to: target), let ch = out.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: ch, count: Int(out.frameLength)))
    }
}

public enum AudioFile {
    /// A file's channel 0 as floats at 16 kHz.
    public static func mono16k(_ path: String) throws -> [Float] {
        let f = try AVAudioFile(forReading: URL(fileURLWithPath: path))
        guard let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)) else { return [] }
        try f.read(into: b)
        return Convert.mono16k([b])
    }
}
