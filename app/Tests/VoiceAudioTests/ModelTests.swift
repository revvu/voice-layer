import Foundation
import Testing
@testable import VoiceAudio
import VoiceCore

/// The turn models' Swift against each project's own Python, on two of experiments/audio's clips
/// (Fixtures/turn-models.json, made by experiments/turn/model_reference.py).
@Suite struct ModelTests {
    struct Reference: Decodable {
        struct Silero: Decodable { let file: String; let probabilities: [Float] }
        struct Features: Decodable { let file: String; let step: Int; let frames: Int; let values: [[Float]] }
        struct Turn: Decodable { let file: String; let seconds: Double; let probability: Float }
        let silero: Silero
        let features: Features
        let smart_turn: [Turn]
    }

    static let reference: Reference = {
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/turn-models.json")
        return try! JSONDecoder().decode(Reference.self, from: Data(contentsOf: u))
    }()

    func samples(_ file: String) throws -> [Float] {
        try AudioFile.mono16k(Clip.dir.appendingPathComponent(file).path)
    }

    /// Silero's streaming wrapper (state carried, 64 samples of context) gives silero-vad's own probabilities, chunk
    /// for chunk, within 1e-4.
    @Test func sileroMatchesItsPythonWrapper() throws {
        let r = Self.reference.silero
        let x = try samples(r.file)
        let vad = SileroVAD(try TurnModels.shared().silero)
        let mine = try stride(from: 0, through: x.count - SileroVAD.chunk, by: SileroVAD.chunk).map {
            try vad.probability(x[$0..<($0 + SileroVAD.chunk)])
        }
        #expect(mine.count == r.probabilities.count)
        let worst = zip(mine, r.probabilities).map { abs($0 - $1) }.max() ?? 1
        print("silero: \(mine.count) chunks, largest difference \(worst)")
        #expect(worst < 1e-4)
        #expect(r.probabilities.contains { $0 >= SileroVAD.threshold } && r.probabilities.contains { $0 < 0.1 })
    }

    /// The Whisper features match WhisperFeatureExtractor(chunk_length=8)'s within 1e-4 (on a scale of about -1 to 2).
    @Test func whisperFeaturesMatchTheExtractor() throws {
        let r = Self.reference.features
        let x = try samples(r.file)
        let n = SmartTurn.seconds * 16000
        let f = WhisperFeatures.logMel([Float](repeating: 0, count: n - x.count) + x)
        #expect(f.count == 80 * r.frames)
        var worst: Float = 0
        for (j, column) in r.values.enumerated() {
            let frame = j * r.step
            for (m, v) in column.enumerated() { worst = max(worst, abs(f[m * r.frames + frame] - v)) }
        }
        print("whisper features: largest difference \(worst)")
        #expect(worst < 1e-4)
    }

    /// Smart Turn's answer matches bench.py's within 1e-3: a whole clip, and a paused clip cut 0.2 s into its pause.
    /// Its int8 weights make the two differ by more on some audio, so model_reference.py names clips where they agree.
    @Test func smartTurnMatchesTheBench() throws {
        let st = SmartTurn(try TurnModels.shared().smartTurn)
        for t in Self.reference.smart_turn {
            let x = try samples(t.file)
            let p = try st.probability(x[0..<Int((t.seconds * 16000).rounded())])
            print("smart turn \(t.file) \(t.seconds) s: \(p), python \(t.probability)")
            #expect(abs(p - t.probability) < 1e-3)
        }
    }
}
