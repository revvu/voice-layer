import Foundation

/// What the detector reports, on the audio clock: seconds since the first sample it was fed.
public struct SpeechEvent: Equatable, Sendable {
    public enum Kind: Sendable { case started, ended }
    public let kind: Kind
    /// For started: where the speech began (speech to text reads the pre-roll from here). For ended: where the quiet began.
    public let at: Double
    /// When the detector decided: for started, the end of the frame that settled it; for ended, when the turn model said
    /// the turn is complete or the fallback quiet ran out.
    public let decided: Double

    public init(_ kind: Kind, at: Double, decided: Double) {
        self.kind = kind
        self.at = at
        self.decided = decided
    }
}

/// End-of-speech detection over mono samples, independent of the speech-to-text engine.
public protocol SpeechDetector: AnyObject {
    /// Samples in order; returns what they settled.
    func feed(_ samples: UnsafeBufferPointer<Float>) -> [SpeechEvent]
    /// Forgets any speech in progress; the clock keeps running.
    func reset()
}

public enum EndOfSpeech {
    /// Speech shorter than this does not start a turn.
    public static let minSpeech = 0.3
    /// Level 3's trigger: speech this long while it thinks or speaks interrupts it. max(0.25 s, minSpeech), so a
    /// cough or a leftover syllable of its own voice does not; the UserDefaults key interruptSeconds lengthens it.
    public static let interruptMinSpeech = max(0.25, minSpeech)
    /// Quiet this long asks the turn model, once per quiet, whether the turn is complete (Pipecat's stop_secs when a
    /// turn model decides, as experiments/turn/bench.py ran it).
    public static let askAfter = 0.2
    /// Quiet this long ends the turn whatever the turn model said. Pipecat's LocalSmartTurnAnalyzerV3 stop_secs is 3 s;
    /// Raised to 4 s (Dec 6, 2026) so the author's longest mid-thought pause on recorded clips, 3.6 s, does not end the turn.
    public static let fallback = 4.0
}

/// The turn rule: speech starts after `minSpeech` of voice; once it has started, `askAfter` of quiet asks the turn
/// model whether the turn is complete, once per quiet; a yes ends the turn there, and `fallback` of quiet ends it anyway.
/// Each frame arrives already classified as voice or not, so the detector behind it is a one-piece swap.
/// It is experiments/turn/bench.py's smart_turn_segments, frozen by TurnTimerTests.
public struct TurnTimer {
    public var minSpeech: Double
    /// A gap this long before the voice reaches minSpeech forgets it (a click, a cough).
    public var startGap: Double
    /// The turn model: given where the turn's speech began and the end of the frame that asks, is the turn complete?
    public var isComplete: (_ turnStart: Double, _ now: Double) -> Bool

    public private(set) var inSpeech = false
    private var runStart: Double?
    private var voiced = 0.0
    private var lastVoiced = 0.0
    private var turnStart = 0.0
    private var quietStart: Double?
    private var asked = false

    public init(minSpeech: Double = EndOfSpeech.minSpeech, startGap: Double = 0.15,
                isComplete: @escaping (_ turnStart: Double, _ now: Double) -> Bool) {
        self.minSpeech = minSpeech
        self.startGap = startGap
        self.isComplete = isComplete
    }

    /// One classified frame from `start` to `end` seconds.
    public mutating func frame(voice: Bool, start: Double, end: Double) -> SpeechEvent? {
        if !inSpeech {
            if voice {
                if runStart == nil { runStart = start; voiced = 0 }
                voiced += end - start
                lastVoiced = end
                if voiced >= minSpeech - 1e-9, let s = runStart {
                    inSpeech = true
                    runStart = nil
                    turnStart = s
                    quietStart = nil
                    asked = false
                    return SpeechEvent(.started, at: s, decided: end)
                }
            } else if runStart != nil, end - lastVoiced >= startGap - 1e-9 {
                runStart = nil
            }
            return nil
        }
        if voice {
            quietStart = nil
            asked = false
            return nil
        }
        if quietStart == nil { quietStart = start }
        guard let q = quietStart else { return nil }
        var complete = false
        if !asked, end - q >= EndOfSpeech.askAfter - 1e-9 {
            asked = true
            complete = isComplete(turnStart, end)
        }
        if complete || end - q >= EndOfSpeech.fallback - 1e-9 {
            inSpeech = false
            quietStart = nil
            return SpeechEvent(.ended, at: q, decided: end)
        }
        return nil
    }

    public mutating func reset() {
        inSpeech = false
        runStart = nil
        voiced = 0
        quietStart = nil
        asked = false
    }
}
