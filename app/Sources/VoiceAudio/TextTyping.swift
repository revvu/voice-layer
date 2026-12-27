// Copied from OpenSuperWhisper (github.com/my-monkeys/OpenSuperWhisper), tag v0.15.5, commit
// 9d35500a4e364916622c199d8a3e7f6fee6aeb54, OpenSuperWhisper/Utils/TextInserter.swift, for the app's dictation:
// `chunks`, `type` and the pause helpers they call. Its logging, app rules, paste, key-stroke and Return paths are
// left out. Two changes, each marked "Changed for Voice" below; everything else is as upstream wrote it.
// Its MIT licence follows.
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
import CoreGraphics
import Foundation

/// Inserts text into the frontmost app by synthesizing Unicode keyboard input.
/// Never touches the pasteboard, so there is no clipboard race or restore.
enum TextInserter {

    /// Splits `text` into UTF-16 unit groups of at most `maxUnits` units each,
    /// never splitting a surrogate pair (a group may be one unit longer when it
    /// has to absorb a trailing low surrogate). Concatenating the groups
    /// reproduces `text` exactly.
    static func chunks(of text: String, maxUnits: Int = 20) -> [[UniChar]] {
        let units = Array(text.utf16)
        guard !units.isEmpty else { return [] }

        var result: [[UniChar]] = []
        var start = 0
        while start < units.count {
            var end = min(start + maxUnits, units.count)
            // A high surrogate must keep its following low surrogate in the same
            // chunk, or the emoji is torn in half.
            if end < units.count, (0xD800...0xDBFF).contains(units[end - 1]) {
                end += 1
            }
            result.append(Array(units[start..<end]))
            start = end
        }
        return result
    }

    /// Default pause between chunks, so the receiving app gets a chance to process each one.
    ///
    /// Unpaced, a 400-character dictation is ~40 key events posted inside a millisecond. An app
    /// that re-renders its whole input area per keystroke falls behind, and its buffer and caret
    /// drift apart: reported as existing text duplicated two or three times with the new speech
    /// wedged inside, in a terminal TUI, and it got likelier the fuller the input box already was
    /// (#85). Paste mode was unaffected, which is one event instead of forty.
    ///
    /// Two milliseconds is not enough for the app that produced the report, and the reason is that
    /// the cost this has to cover is the target's redraw, which scales with what the box already
    /// holds rather than with what we are sending. A short dictation into a long message therefore
    /// gets the least pacing exactly where it needs the most, and no single constant fixes that.
    /// Measured there at 10ms of total pacing into a 400-character box, still corrupt. So this is
    /// a default that can be raised, globally and per app, rather than the answer.
    static let defaultChunkPauseMilliseconds = 2

    /// Anything above this is almost certainly a mistake rather than a preference: at 50ms a
    /// 400-character dictation would take two seconds of blocked main thread.
    static let maxChunkPauseMilliseconds = 50

    static func microseconds(fromMilliseconds milliseconds: Int) -> useconds_t {
        useconds_t(min(max(milliseconds, 0), maxChunkPauseMilliseconds)) * 1_000
    }


    /// Ceiling on the delay this adds in total. Typing runs on the main thread, and it has to:
    /// the caller presses Return after it returns, so going async would race the submit key
    /// against the text. A very long dictation therefore trades pacing for responsiveness rather
    /// than freezing the app.
    static let maxTotalPauseMicroseconds: useconds_t = 500_000

    /// How long to wait between chunks for a text of `chunkCount` chunks, given a requested pace.
    // Changed for Voice: `requested` has no default; upstream's read AppPreferences.shared, which does not exist here.
    static func chunkPause(forChunkCount chunkCount: Int,
                           requested: useconds_t) -> useconds_t {
        guard chunkCount > 1, requested > 0 else { return 0 }
        let gaps = useconds_t(chunkCount - 1)
        return min(requested, maxTotalPauseMicroseconds / gaps)
    }

    /// Types `text` into the focused app as Unicode keyboard events. Each chunk
    /// is sent as one key-down/key-up pair carrying the Unicode string; modifier
    /// flags are cleared so a still-held hotkey can't combine with the input.

    // Changed for Voice: the pace is a parameter defaulting to upstream's own default (AppPreferences'
    // typingPaceMilliseconds, 2 at v0.15.5) instead of an optional read from AppPreferences.shared, and each event
    // is posted through `post`, which defaults to upstream's post, so tests can count events.
    static func type(_ text: String, paceMilliseconds: Int = defaultChunkPauseMilliseconds,
                     post: (CGEvent) -> Void = { $0.post(tap: .cghidEventTap) }) {
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return }

        let allChunks = chunks(of: text)
        let requested = microseconds(fromMilliseconds: paceMilliseconds)
        let pause = chunkPause(forChunkCount: allChunks.count, requested: requested)

        for (index, chunk) in allChunks.enumerated() {
            guard
                let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
                let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false)
            else { continue }

            var units = chunk
            keyDown.flags = []
            keyUp.flags = []
            keyDown.keyboardSetUnicodeString(stringLength: units.count, unicodeString: &units)
            keyUp.keyboardSetUnicodeString(stringLength: units.count, unicodeString: &units)

            post(keyDown)
            post(keyUp)

            if pause > 0 && index < allChunks.count - 1 {
                usleep(pause)
            }
        }
    }
}
