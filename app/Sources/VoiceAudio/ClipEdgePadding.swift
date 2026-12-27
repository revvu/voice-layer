// Copied verbatim from OpenSuperWhisper (github.com/my-monkeys/OpenSuperWhisper), tag v0.15.5, commit
// 9d35500a4e364916622c199d8a3e7f6fee6aeb54, OpenSuperWhisperCore/Sources/OpenSuperWhisperCore/Engines/ClipEdgePadding.swift,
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
import Foundation

/// Silence put around a dictation before Parakeet hears it; the file on disk is left as it was.
///
/// A take begins on the key press and ends on the release, so it often opens or closes in the
/// middle of a word. With no quiet on either side, Parakeet drops or garbles that word. On 25
/// real takes that ended with the speaker still talking, 17 transcripts changed once padded, and
/// the changes were nearly all a first or last word coming back. Padding one side only recovered
/// fewer than both.
enum ClipEdgePadding {
    static let sampleRate = 16_000
    static let leadingSeconds = 0.3
    static let trailingSeconds = 0.8
    /// Longer files are meetings or imports. FluidAudio streams them from disk, and their edges
    /// are too small a part of the whole to be worth loading them into memory to pad.
    static let maximumClipSeconds: Double = 300

    static func fits(durationSeconds: Double) -> Bool {
        durationSeconds <= maximumClipSeconds
    }

    static func padded(_ samples: [Float]) -> [Float] {
        silence(seconds: leadingSeconds) + samples + silence(seconds: trailingSeconds)
    }

    private static func silence(seconds: Double) -> [Float] {
        [Float](repeating: 0, count: Int(seconds * Double(sampleRate)))
    }
}
