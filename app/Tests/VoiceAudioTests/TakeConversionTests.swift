@preconcurrency import AVFoundation
import Testing
@testable import VoiceAudio

/// An app's take over a device change: the microphone restarts in another sample rate mid-take (AudioEngine's
/// restart), and the take still holds every second said, at 16 kHz.
struct TakeConversionTests {
    @Test func aTakeKeepsItsLengthWhenTheInputRateChangesMidway() {
        var conversion = TakeConversion()
        var out: [Float] = []
        // One second at 48 kHz, then one at 44.1 kHz, in the 100 ms buffers the sink hands over.
        for rate in [48000.0, 44100.0] {
            for piece in ConvertStreamTests.pieces(ConvertStreamTests.tone(rate: rate, seconds: 1), size: Int(rate / 10)) {
                out += conversion.feed(piece)
            }
        }
        out += conversion.flush()
        #expect(!conversion.lost)
        #expect(abs(out.count - 32000) <= 64, "\(out.count) samples for 2 s")
        // The tone is there at the end, not silence or a stall after the change.
        #expect((out.suffix(1600).map(abs).max() ?? 0) > 0.4)
    }
}
