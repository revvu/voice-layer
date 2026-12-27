import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import VoiceAudio
import VoiceCore

/// Dictation's audio side: OpenSuperWhisper's two edge steps in order, the one shared model load, and the typing.
@MainActor
struct DictationAudioTests {
    // MARK: - The steps

    static func tone(_ amplitude: Float, seconds: Double) -> [Float] {
        (0..<Int(seconds * 16000)).map { amplitude * sin(Float($0) * 2 * .pi * 220 / 16000) }
    }

    @Test func aQuietClipIsLiftedThenPadded() {
        // A second of near silence, then a second of speech-like sound peaking about -50 dBFS.
        let quiet = Self.tone(0.00003, seconds: 1) + Self.tone(0.00316, seconds: 1)
        let peak = quiet.map(abs).max()!
        #expect(abs(20 * log10(peak) + 50) < 0.1)
        let out = ParakeetSTT.dictationTransform(quiet)
        let lead = 4800, trail = 12800  // 0.3 s and 0.8 s at 16 kHz
        #expect(out.count == lead + quiet.count + trail)
        #expect(out[..<lead].allSatisfy { $0 == 0 })
        #expect(out[(lead + quiet.count)...].allSatisfy { $0 == 0 })
        // The most a clip is lifted: 36 dB, which leaves this one's peak under the -3 dBFS target.
        let gain = pow(Float(10), 36.0 / 20)
        let body = Array(out[lead..<(lead + quiet.count)])
        #expect(zip(body, quiet).allSatisfy { abs($0 - $1 * gain) <= 1e-6 })
        #expect(abs(body.map(abs).max()! - peak * gain) < 1e-5)
        // The gain came first: padding first would have put the silence in before the level was read, and the
        // result is the same samples, so the order is pinned by sttbench's own: gain on the raw clip, then padding.
        #expect(out == ClipEdgePadding.padded(QuietClipGain.lifted(quiet)))
    }

    @Test func aNormalClipIsPaddedOnly() {
        let normal = Self.tone(0.3, seconds: 1.5)
        let out = ParakeetSTT.dictationTransform(normal)
        #expect(out.count == 4800 + normal.count + 12800)
        #expect(Array(out[4800..<(4800 + normal.count)]) == normal)
        #expect(out[..<4800].allSatisfy { $0 == 0 })
        #expect(out[(4800 + normal.count)...].allSatisfy { $0 == 0 })
    }

    @Test func aConversationTurnKeepsItsOwnTransform() {
        let short = Self.tone(0.3, seconds: 0.5)
        #expect(ParakeetSTT.conversationTransform(short) == short + [Float](repeating: 0, count: 8000))
        let long = Self.tone(0.3, seconds: 1.5)
        #expect(ParakeetSTT.conversationTransform(long) == long)
    }

    // MARK: - The one shared load

    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        func next() -> Int { lock.withLock { n += 1; return n } }
        var value: Int { lock.withLock { n } }
    }

    @Test func twoPreparesAtOnceLoadOnce() async throws {
        let loads = Counter()
        let shared = SharedLoad<Int> {
            let n = loads.next()
            try await Task.sleep(for: .milliseconds(100))
            return n
        }
        async let a = shared.value()
        async let b = shared.value()
        let (x, y) = try await (a, b)
        #expect(x == 1)
        #expect(y == 1)
        #expect(try await shared.value() == 1)
        #expect(loads.value == 1)
    }

    @Test func aFailedLoadIsTriedAgain() async throws {
        let loads = Counter()
        let shared = SharedLoad<Int> {
            let n = loads.next()
            if n == 1 { throw ModelError("offline") }
            return n
        }
        await #expect(throws: (any Error).self) { try await shared.value() }
        #expect(try await shared.value() == 2)
        #expect(loads.value == 2)
    }

    // MARK: - The typing

    @Test func thePiecesNeverSplitAnEmojiOrAnAccent() {
        // The emoji's two units land on units 20 and 21: the piece takes both.
        let text = String(repeating: "a", count: 19) + "😀" + " café déjà vu, " + String(repeating: "b", count: 30) + "é"
        let pieces = TextInserter.chunks(of: text)
        #expect(pieces.flatMap { $0 } == Array(text.utf16))
        #expect(pieces[0].count == 21)
        #expect(pieces.dropFirst().dropLast().allSatisfy { $0.count == 20 })
        #expect(pieces.allSatisfy { !(0xD800...0xDBFF).contains($0.last!) && !(0xDC00...0xDFFF).contains($0.first!) })
        // Each piece is whole text on its own: an accented letter is one unit and is never cut.
        #expect(pieces.map { String(utf16CodeUnits: $0, count: $0.count) }.joined() == text)
        #expect(TextInserter.chunks(of: String(repeating: "x", count: 45)).map(\.count) == [20, 20, 5])
        #expect(TextInserter.chunks(of: "").isEmpty)
    }

    func writer(mayType: Bool) -> (DictationWriter, () -> [CGEvent], () -> [String], () -> Int) {
        let w = DictationWriter()
        var events: [CGEvent] = [], copied: [String] = [], asks = 0
        w.mayType = { mayType }
        w.askToType = { asks += 1 }
        w.copy = { copied.append($0) }
        w.post = { events.append($0) }
        return (w, { events }, { copied }, { asks })
    }

    @Test func withoutThePermissionTheWordsGoToTheClipboardAndNothingIsTyped() {
        let (w, events, copied, asks) = writer(mayType: false)
        #expect(w.write("Hello there.") == .copied)
        #expect(copied() == ["Hello there."])
        #expect(events().isEmpty)
        #expect(asks() == 1)
        // The Mac's prompt is asked for once per launch; the words are copied every time.
        #expect(w.write("Again.") == .copied)
        #expect(copied() == ["Hello there.", "Again."])
        #expect(asks() == 1)
        #expect(events().isEmpty)
    }

    @Test func withThePermissionThePiecesAreTypedAndTheClipboardIsUntouched() {
        let (w, events, copied, asks) = writer(mayType: true)
        let text = "Dictation types exactly what you said, café and 😀 included."
        let before = NSPasteboard.general.changeCount
        #expect(w.write(text) == .typed)
        #expect(copied().isEmpty)
        #expect(asks() == 0)
        #expect(NSPasteboard.general.changeCount == before)
        let pieces = TextInserter.chunks(of: text)
        // A key-down and a key-up per piece, each carrying the piece, with no modifier flags.
        #expect(events().count == pieces.count * 2)
        #expect(events().map(\.type) == pieces.flatMap { _ in [CGEventType.keyDown, .keyUp] })
        #expect(events().allSatisfy { $0.flags.intersection([.maskControl, .maskAlternate, .maskCommand, .maskShift]).isEmpty })
        var typed: [UniChar] = []
        for e in events() where e.type == .keyDown {
            var n = 0
            var units = [UniChar](repeating: 0, count: 32)
            e.keyboardGetUnicodeString(maxStringLength: 32, actualStringLength: &n, unicodeString: &units)
            typed += units[..<n]
        }
        #expect(String(utf16CodeUnits: typed, count: typed.count) == text)
    }
}
