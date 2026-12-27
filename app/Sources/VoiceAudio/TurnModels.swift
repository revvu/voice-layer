import Accelerate
@preconcurrency import AVFoundation
import Foundation
import VoiceCore

/// The two model files, loaded once per process and shared: an ONNX Runtime session runs from any thread, and each
/// detector keeps its own Silero state.
/// Silero VAD 6.3 (snakers4/silero-vad, MIT) and Smart Turn v3.2 (pipecat-ai/smart-turn-v3 at f766f81d3c,
/// BSD-2-Clause), fetched by `make vendor` and copied into the app bundle's resources.
public final class TurnModels: @unchecked Sendable {
    public let silero: ONNXModel
    public let smartTurn: ONNXModel

    public init(silero: URL, smartTurn: URL) throws {
        self.silero = try ONNXModel(silero, threads: 1)
        self.smartTurn = try ONNXModel(smartTurn, threads: 0)
    }

    private static let loaded = Locked<Result<TurnModels, Error>?>(nil)

    /// The bundled models; throws, naming the missing file, when the bundle or vendor/ lacks one.
    public static func shared() throws -> TurnModels {
        try loaded.with { r -> Result<TurnModels, Error> in
            if let r { return r }
            let made = Result { () throws -> TurnModels in
                guard let s = Resources.url("silero_vad.onnx") else { throw ModelError("silero_vad.onnx not found: run make -C app vendor") }
                guard let t = Resources.url("smart-turn-v3.2-cpu.onnx") else {
                    throw ModelError("smart-turn-v3.2-cpu.onnx not found: run make -C app vendor")
                }
                return try TurnModels(silero: s, smartTurn: t)
            }
            r = made
            return made
        }.get()
    }
}

/// Silero VAD's speech probability for each 32 ms chunk of 16 kHz audio, carried from chunk to chunk.
/// What it is for: the model is stateful, and silero-vad's own streaming wrapper is Python (utils_vad.OnnxWrapper):
/// it carries the model's state between calls and prepends the previous chunk's last 64 samples to each 512-sample
/// chunk. No Swift library runs Silero at 32 ms chunks on this model (FluidAudio's Core ML Silero takes 256 ms chunks;
/// sherpa-onnx's would be a second ONNX Runtime). Frozen by ModelTests against silero-vad 6.3's Python probabilities.
public final class SileroVAD {
    public static let chunk = 512
    static let context = 64
    /// Speech when the probability is at least this: his settled value, the bench's best on his clips (Dec 4).
    public static let threshold: Float = 0.7

    private let model: ONNXModel
    private var state = [Float](repeating: 0, count: 2 * 128)
    private var previous = [Float](repeating: 0, count: SileroVAD.context)

    public init(_ model: ONNXModel) { self.model = model }

    /// One chunk of exactly 512 samples at 16 kHz.
    public func probability(_ x: ArraySlice<Float>) throws -> Float {
        precondition(x.count == Self.chunk)
        let input = previous + x
        let out = try model.run([.float(input, shape: [1, Int64(input.count)]),
                                 .float(state, shape: [2, 1, 128]),
                                 .int64([16000], shape: [])])
        state = out[1]
        previous = Array(input.suffix(Self.context))
        return out[0][0]
    }

    public func reset() {
        state = [Float](repeating: 0, count: 2 * 128)
        previous = [Float](repeating: 0, count: Self.context)
    }
}

/// Whisper's log-mel features, as transformers' WhisperFeatureExtractor(chunk_length=8) makes them for Smart Turn:
/// the waveform scaled to zero mean and unit variance, a 400-sample periodic Hann window every 160 samples with the
/// signal reflected at both edges, the power spectrum through 80 Slaney mel filters, log10, floored 8 below its
/// peak, then (x + 4) / 4. Returns 80 rows of `samples / 160` frames.
/// What it is for: Smart Turn takes these features, not audio. No Swift library makes them: FluidAudio's
/// AudioMelSpectrogram is NeMo's (zero edges, natural log, no peak floor), and vDSP's DFT has no 400-point size, so
/// the 201 frequency bins come from one matrix product with the windowed cosine and sine basis.
/// Frozen by ModelTests against WhisperFeatureExtractor's own features.
public enum WhisperFeatures {
    static let nFFT = 400, hop = 160, bins = 201, mels = 80

    public static func logMel(_ audio: [Float]) -> [Float] {
        let n = audio.count
        // Zero mean, unit variance (the extractor's do_normalize), on the whole window.
        let mean = vDSP.mean(audio)
        let variance = max(vDSP.meanSquare(audio) - mean * mean, 0)
        let x = vDSP.multiply(1 / (variance + 1e-7).squareRoot(), vDSP.add(-mean, audio))
        // Reflect 200 samples at each edge (center=True, pad_mode="reflect").
        let pad = nFFT / 2
        var padded = [Float](repeating: 0, count: n + 2 * pad)
        for i in 0..<pad {
            padded[pad - 1 - i] = x[i + 1]
            padded[pad + n + i] = x[n - 2 - i]
        }
        padded.replaceSubrange(pad..<(pad + n), with: x)
        // The last frame is dropped, as the extractor does.
        let frames = n / hop
        var framed = [Float](repeating: 0, count: frames * nFFT)
        for f in 0..<frames {
            padded.withUnsafeBufferPointer { p in
                framed.withUnsafeMutableBufferPointer { out in
                    vDSP_vmul(p.baseAddress! + f * hop, 1, window, 1, out.baseAddress! + f * nFFT, 1, vDSP_Length(nFFT))
                }
            }
        }
        // [frames x 400] · [400 x 402] → real and imaginary parts of bins 0...200.
        var spectrum = [Float](repeating: 0, count: frames * 2 * bins)
        vDSP_mmul(framed, 1, basis, 1, &spectrum, 1, vDSP_Length(frames), vDSP_Length(2 * bins), vDSP_Length(nFFT))
        var power = [Float](repeating: 0, count: bins * frames)  // [201 x frames]
        for f in 0..<frames {
            for k in 0..<bins {
                let re = spectrum[f * 2 * bins + k], im = spectrum[f * 2 * bins + bins + k]
                power[k * frames + f] = re * re + im * im
            }
        }
        // [80 x 201] · [201 x frames]
        var mel = [Float](repeating: 0, count: mels * frames)
        vDSP_mmul(filters, 1, power, 1, &mel, 1, vDSP_Length(mels), vDSP_Length(frames), vDSP_Length(bins))
        for i in mel.indices { mel[i] = log10(max(mel[i], 1e-10)) }
        let floor = (mel.max() ?? 0) - 8
        for i in mel.indices { mel[i] = (max(mel[i], floor) + 4) / 4 }
        return mel
    }

    static let window: [Float] = (0..<nFFT).map { 0.5 - 0.5 * cos(2 * Float.pi * Float($0) / Float(nFFT)) }

    /// Row i: cos(2πik/400) for k in 0...200, then -sin(2πik/400).
    static let basis: [Float] = {
        var b = [Float](repeating: 0, count: nFFT * 2 * bins)
        for i in 0..<nFFT {
            for k in 0..<bins {
                let a = 2 * Double.pi * Double(i * k % nFFT) / Double(nFFT)
                b[i * 2 * bins + k] = Float(cos(a))
                b[i * 2 * bins + bins + k] = Float(-sin(a))
            }
        }
        return b
    }()

    /// transformers' mel_filter_bank(201, 80, 0, 8000, 16000, norm="slaney", mel_scale="slaney"), as [80 x 201].
    static let filters: [Float] = {
        func toMel(_ f: Double) -> Double { f < 1000 ? 3 * f / 200 : 15 + log(f / 1000) * 27 / log(6.4) }
        func toHz(_ m: Double) -> Double { m < 15 ? 200 * m / 3 : 1000 * exp((m - 15) * log(6.4) / 27) }
        let top = toMel(8000)
        let edges = (0..<(mels + 2)).map { toHz(top * Double($0) / Double(mels + 1)) }
        var out = [Float](repeating: 0, count: mels * bins)
        for m in 0..<mels {
            let norm = 2 / (edges[m + 2] - edges[m])
            for k in 0..<bins {
                let f = 8000 * Double(k) / Double(bins - 1)
                let down = (f - edges[m]) / (edges[m + 1] - edges[m])
                let up = (edges[m + 2] - f) / (edges[m + 2] - edges[m + 1])
                out[m * bins + k] = Float(max(0, min(down, up)) * norm)
            }
        }
        return out
    }()
}

/// Smart Turn v3.2: is what was said so far a complete turn? It hears the turn's last 8 s at 16 kHz, zero-padded at
/// the front when shorter, as pipecat-ai/smart-turn's inference.py and experiments/turn/bench.py give it.
public final class SmartTurn {
    public static let seconds = 8
    /// A yes is a probability above this (inference.py's and the bench's 0.5).
    public static let yes: Float = 0.5

    private let model: ONNXModel

    public init(_ model: ONNXModel) { self.model = model }

    /// The probability that the turn in `audio` (16 kHz, from where its speech began) is complete.
    public func probability(_ audio: ArraySlice<Float>) throws -> Float {
        let n = Self.seconds * 16000
        let window = audio.count >= n ? Array(audio.suffix(n)) : [Float](repeating: 0, count: n - audio.count) + audio
        let features = WhisperFeatures.logMel(window)
        return try model.run([.float(features, shape: [1, 80, Int64(features.count / 80)])])[0][0]
    }
}

/// Hands-free hearing: Silero says, every 32 ms, whether he is speaking; the turn rule (TurnTimer) starts a turn on
/// his speech and asks Smart Turn, at 0.2 s of quiet, whether he has finished.
/// Why Silero now: the Dec 4 bench on his own clips (experiments/turn/RESULTS.md) found the loudness line it replaces
/// missed six of sixteen laptop clips and let a playing video hold a turn open, while Silero at 0.7 on 32 ms chunks
/// found every clip on both microphones and started no turn on the video. It was not shipped before because the only
/// Silero then at hand (FluidAudio's Core ML model) takes 256 ms chunks; ONNX Runtime runs it at 32 ms. Behind the old
/// 0.7 s pause it cut his pauses short, which is why the end is now Smart Turn's.
/// Times are on the input clock: seconds since the first sample fed, at the input's own rate.
public final class SileroTurnDetector: SpeechDetector {
    public let sampleRate: Double
    private let vad: SileroVAD
    private let smartTurn: SmartTurn
    private var timer: TurnTimer!
    /// To 16 kHz mono, keeping the resampler's state from buffer to buffer; nil when the input is already 16 kHz.
    private let resampler: Convert.Stream?
    private let inputFormat: AVAudioFormat
    private var pending: [Float] = []
    /// 16 kHz samples framed so far.
    private var consumed = 0
    /// The last stretch of 16 kHz audio Smart Turn may need, and the index of its first sample.
    private var recent: [Float] = []
    private var recentStart = 0
    /// Each Smart Turn answer, for voice-check's log: its probability and how long it took, in seconds.
    public var onAsk: ((_ probability: Float, _ seconds: Double) -> Void)?

    public init(sampleRate: Double, minSpeech: Double = EndOfSpeech.minSpeech, models: TurnModels) {
        self.sampleRate = sampleRate
        vad = SileroVAD(models.silero)
        smartTurn = SmartTurn(models.smartTurn)
        inputFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
        let mono16k = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
        resampler = sampleRate == 16000 ? nil : Convert.Stream(from: inputFormat, to: mono16k)
        timer = TurnTimer(minSpeech: minSpeech) { [unowned self] start, now in self.complete(from: start, to: now) }
    }

    public func feed(_ samples: UnsafeBufferPointer<Float>) -> [SpeechEvent] {
        if let resampler {
            guard samples.count > 0, let b = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(samples.count)) else { return [] }
            b.frameLength = AVAudioFrameCount(samples.count)
            b.floatChannelData![0].update(from: samples.baseAddress!, count: samples.count)
            if let out = resampler.convert(b), let ch = out.floatChannelData?[0] {
                pending += UnsafeBufferPointer(start: ch, count: Int(out.frameLength))
            }
        } else {
            pending += samples
        }
        var events: [SpeechEvent] = []
        let n = SileroVAD.chunk
        var i = 0
        while pending.count - i >= n {
            let chunk = pending[i..<(i + n)]
            recent += chunk
            let start = Double(consumed) / 16000
            consumed += n
            let p = (try? vad.probability(chunk)) ?? 0
            if let e = timer.frame(voice: p >= SileroVAD.threshold, start: start, end: Double(consumed) / 16000) {
                events.append(e)
            }
            i += n
        }
        pending.removeFirst(i)
        // Keep Smart Turn's 8 s plus a second of margin.
        let keep = (SmartTurn.seconds + 1) * 16000
        if recent.count > keep + 16000 {
            let drop = recent.count - keep
            recent.removeFirst(drop)
            recentStart += drop
        }
        return events
    }

    public func feed(_ samples: [Float]) -> [SpeechEvent] {
        samples.withUnsafeBufferPointer { feed($0) }
    }

    public func reset() { timer.reset() }

    /// Smart Turn on the turn's audio from where its speech began to the end of the asking frame.
    private func complete(from start: Double, to now: Double) -> Bool {
        let a = max(Int((start * 16000).rounded()) - recentStart, 0)
        let b = min(Int((now * 16000).rounded()) - recentStart, recent.count)
        guard b > a else { return false }
        let t0 = Date()
        let p: Float
        do {
            p = try smartTurn.probability(recent[a..<b])
        } catch {
            NSLog("Voice: Smart Turn failed: \(error)")
            return false
        }
        onAsk?(p, Date().timeIntervalSince(t0))
        return p > SmartTurn.yes
    }
}
