import Foundation
import Testing
@testable import VoiceAudio
import VoiceCore
import VoiceTestSupport

/// The speech-to-text list: Parakeet alone, and a saved pick of a removed engine opens on it.
@Suite struct STTCatalogTests {
    static let file = try! ModelsFile.load(URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../../experiments/models.json").standardizedFileURL)

    @Test func theBundledFilesRowsAreExactlyParakeet() {
        #expect(STTCatalog.rows(Self.file) == [.init(id: "parakeet-tdt-0.6b-v2", name: "Parakeet TDT 0.6B v2 (FluidAudio)", engine: "parakeet")])
    }

    @Test func aSavedApplePickOpensOnParakeet() {
        let d = ScratchDefaults()
        d.set("apple-speech", forKey: "stt")
        let rows = STTCatalog.rows(Self.file)
        #expect(STTCatalog.pick(saved: d.string(forKey: "stt"), rows: rows, defaultID: Self.file.defaultSTT) == "parakeet-tdt-0.6b-v2")
        #expect(STTCatalog.pick(saved: nil, rows: rows, defaultID: Self.file.defaultSTT) == "parakeet-tdt-0.6b-v2")
        #expect(STTCatalog.make(rows[0]) is ParakeetSTT)
    }
}
