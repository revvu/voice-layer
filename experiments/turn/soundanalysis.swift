// Apple SoundAnalysis' built-in classifier (SNClassifierIdentifier.version1) over one audio file: one line per
// window, "start duration speech_confidence", for detectors.py. Run: swift soundanalysis.swift FILE.wav [WINDOW_S]
// (the window defaults to the request's own, 3 s; a shorter one is clamped to what the classifier allows).
// Why custom: SoundAnalysis has no command-line front end, and its classifier is reachable only through this API.
import AVFoundation
import Foundation
import SoundAnalysis

final class Observer: NSObject, SNResultsObserving {
    func request(_ request: SNRequest, didProduce result: SNResult) {
        guard let r = result as? SNClassificationResult else { return }
        let c = r.classification(forIdentifier: "speech")?.confidence ?? 0
        print(String(format: "%.4f %.4f %.4f", r.timeRange.start.seconds, r.timeRange.duration.seconds, c))
    }
    func request(_ request: SNRequest, didFailWithError error: Error) {
        FileHandle.standardError.write("failed: \(error)\n".data(using: .utf8)!)
        exit(1)
    }
}

let url = URL(fileURLWithPath: CommandLine.arguments[1])
let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
if CommandLine.arguments.count > 2, let w = Double(CommandLine.arguments[2]) {
    var want = CMTime(seconds: w, preferredTimescale: 16000)
    switch request.windowDurationConstraint {
    case .enumeratedDurations(let ds): want = ds.min { abs($0.seconds - w) < abs($1.seconds - w) } ?? want
    case .durationRange(let r): want = max(r.start, min(want, r.end))
    @unknown default: break
    }
    request.windowDuration = want
}
let analyzer = try SNAudioFileAnalyzer(url: url)
let observer = Observer()
try analyzer.add(request, withObserver: observer)
analyzer.analyze()
