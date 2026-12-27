// What this is for: docs/voice-layer-apps.md is the one home of the config file's fields, and this keeps every
// example in it, and every sample under app/samples/, accepted by the code.
import Foundation
import Testing
@testable import VoiceCore

@Suite struct HostAppGuideTests {
    static let guide = repoRoot.appendingPathComponent("docs/voice-layer-apps.md")

    /// The body of every ```json block in the guide.
    static func jsonBlocks() throws -> [String] {
        let text = try String(contentsOf: guide, encoding: .utf8)
        return text.matches(of: #/```json\n(?<body>[\s\S]*?)\n```/#).map { String($0.output.body) }
    }

    @Test func everyConfigInTheGuideIsAccepted() throws {
        let blocks = try Self.jsonBlocks()
        #expect(blocks.count >= 2)
        for block in blocks {
            #expect(throws: Never.self) { try HostApp.decode(Data(block.utf8), folder: URL(fileURLWithPath: "/tmp")) }
        }
    }

    @Test func everySampleIsAccepted() throws {
        let samples = repoRoot.appendingPathComponent("app/samples")
        let names = try FileManager.default.contentsOfDirectory(atPath: samples.path).filter { !$0.hasPrefix(".") }.sorted()
        #expect(names.contains("clock"))
        for name in names {
            // A sample whose script lives beside it names it by $SAMPLES (the list sample); see the guide.
            #expect(throws: Never.self) {
                try HostApp.decode(Data(sampleConfig(name).utf8), folder: URL(fileURLWithPath: "/tmp"))
            }
        }
    }
}
