// Copied verbatim from OpenSuperWhisper (github.com/my-monkeys/OpenSuperWhisper), tag v0.15.5, commit
// 9d35500a4e364916622c199d8a3e7f6fee6aeb54, OpenSuperWhisperCore/Sources/OpenSuperWhisperCore/Engines/QuietClipGain.swift,
// for the app's dictation: ParakeetSTT.dictationTransform applies it the way FluidAudioEngine.samplesIfNeeded does.
// Its MIT licence follows; the code below this header is unchanged.
//
// MIT License
//
// Copyright (c) 2024 OpenSuperWhisper
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in all
// copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
// SOFTWARE.
import Accelerate
import Foundation

/// One linear gain for a clip recorded far too quiet, applied to the samples the engines get and
/// never to the file on disk.
///
/// Parakeet and Whisper turn speech peaking around -50 dBFS into nonsense, where Apple Speech
/// copes: that is what the MacBook's built-in mic array gave when all three of its raw channels
/// were recorded. A clip that is merely quiet, silent, or only room noise is left as it is.
enum QuietClipGain {
    /// A clip peaking at or above this is at a normal level.
    static let quietPeakDBFS: Float = -30
    /// Where a lifted clip's peak lands, with headroom so the gain can never clip.
    static let targetPeakDBFS: Float = -3
    /// The most a clip is lifted. Beyond it the noise floor comes up with the speech.
    static let maximumGainDB: Float = 36
    /// Below this peak a clip holds nothing to lift: digital silence or as good as.
    static let minimumPeakDBFS: Float = -75
    /// How far the loudest frame must stand above the clip's floor to count as signal. A take of
    /// room noise alone is flat, and lifting it 36 dB hands whisper hiss to hallucinate on.
    static let minimumDynamicRangeDB: Float = 15
    /// 20 ms at the engines' 16 kHz.
    static let frameLength = 320
    /// The frame, in loudness order, taken as the floor: the quiet between words.
    static let floorPercentile = 0.1
    /// The frame, in loudness order, taken as the clip's loud part. Speech fills a good share of
    /// a take; a single keyboard click in room noise does not, and must not count as signal.
    static let loudPercentile = 0.9

    static let quietPeakAmplitude = amplitude(dB: quietPeakDBFS)

    /// The samples with the gain applied, or unchanged when the clip does not need it.
    static func lifted(_ samples: [Float]) -> [Float] {
        let gain = gain(for: samples)
        guard gain > 1 else { return samples }
        return vDSP.multiply(gain, samples)
    }

    /// 1 when the clip is left alone.
    static func gain(for samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 1 }
        let peak = vDSP.maximumMagnitude(samples)
        guard peak >= amplitude(dB: minimumPeakDBFS), peak < quietPeakAmplitude,
              carriesSignal(samples) else { return 1 }
        return min(amplitude(dB: targetPeakDBFS) / peak, amplitude(dB: maximumGainDB))
    }

    /// Frames of exact digital zero are left out: a recorder that starts, or a Bluetooth mic still
    /// connecting, writes some, and as the floor they made any room noise after them look like
    /// speech standing 36 dB proud.
    private static func carriesSignal(_ samples: [Float]) -> Bool {
        let frames = frameLevels(samples).filter { $0 > 0 }.sorted()
        guard !frames.isEmpty else { return false }
        let floor = frames[Int(Double(frames.count - 1) * floorPercentile)]
        let loud = frames[Int(Double(frames.count - 1) * loudPercentile)]
        guard floor > 0 else { return true }
        return 20 * log10(loud / floor) >= minimumDynamicRangeDB
    }

    private static func frameLevels(_ samples: [Float]) -> [Float] {
        stride(from: 0, to: samples.count, by: frameLength).map { start in
            vDSP.rootMeanSquare(samples[start..<min(start + frameLength, samples.count)])
        }
    }

    private static func amplitude(dB: Float) -> Float {
        pow(10, dB / 20)
    }
}
