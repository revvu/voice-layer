import Foundation

// Voice Layer's attach link: one unix socket on Voice.app, one JSON object per line each way.
// docs/voice-layer-apps.md, "Attach an app", is the one home of the lines; this file is the one place they are
// spelled in code, for Voice, the voice command and VoiceLayerKit alike.

/// Where the socket is, and the lines that cross it.
public enum VoiceLink {
    /// The socket's folder, `~/Library/Application Support/voice-layer`, made 0700 by the server.
    public static var defaultFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/voice-layer", isDirectory: true)
    }

    /// The environment variable that points the voice command, VoiceLayerKit and voice-check at another socket
    /// (tests run a server on a scratch path); unset is the default path.
    public static let socketVariable = "VOICE_LAYER_SOCKET"

    /// The socket's path: the variable's value when set and not empty, else `voice.sock` in the default folder.
    public static func socketPath(environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        if let p = environment[socketVariable], !p.isEmpty { return p }
        return defaultFolder.appendingPathComponent("voice.sock").path
    }

    /// The one line every client prints when nothing answers at the socket, so an app can show it as is.
    public static func notRunning(path: String) -> String { "Voice is not running (nothing at \(path))." }

    // MARK: - Requests, client to Voice

    /// What a client asks: the first line on a connection names it; a listen connection then sends takes.
    public enum Op: String, Sendable, CaseIterable {
        /// Whether Voice runs and the microphone is allowed; answered with one status line, then closed.
        case status
        /// Speaks `text`; answered with a said line once it has played, then closed.
        case say
        /// Opens a listen for `app`: Voice answers ready, then takes start, stop, toggle and quit lines.
        case listen
        /// On a listen: begins a take (ends the current one first, as scratch-ear's start does).
        case start
        /// On a listen: ends the take; its final line follows.
        case stop
        /// On a listen: start when no take is open, stop when one is. One button an app maps to talk.
        case toggle
        /// On a listen: ends the take, if any, with its final line, then Voice closes the connection.
        case quit
    }

    /// One request line: `{"op": …}` with `app`, `text`, `levels`, `live` and `boost` where the op takes them.
    public struct Request: Equatable, Sendable {
        public var op: Op
        public var app: String?
        public var text: String?
        public var levels: Bool
        /// A listen that sends words while the person talks, not only in the final line.
        public var live: Bool
        /// A listen's words to boost in its live takes: one word or phrase each.
        public var boost: [String]

        public init(_ op: Op, app: String? = nil, text: String? = nil, levels: Bool = false, live: Bool = false, boost: [String] = []) {
            self.op = op
            self.app = app
            self.text = text
            self.levels = levels
            self.live = live
            self.boost = boost
        }

        public var line: String {
            var obj: [String: Any] = ["op": op.rawValue]
            if let app { obj["app"] = app }
            if let text { obj["text"] = text }
            if levels { obj["levels"] = true }
            if live { obj["live"] = true }
            if !boost.isEmpty { obj["boost"] = boost }
            return VoiceLink.json(obj)
        }

        /// Reads a request line; a line that is not one gives the reason, which Voice sends back as an error line.
        public static func parse(_ line: String) -> Result<Request, LinkError> {
            guard let obj = VoiceLink.object(line) else { return .failure(LinkError("not a JSON object: \(line.prefix(80))")) }
            guard let name = obj["op"] as? String else { return .failure(LinkError("op: missing")) }
            guard let op = Op(rawValue: name) else {
                return .failure(LinkError("op: \(name) is not one of \(Op.allCases.map(\.rawValue).joined(separator: ", "))"))
            }
            if let a = obj["app"], !(a is String) { return .failure(LinkError("app: must be a string")) }
            if let t = obj["text"], !(t is String) { return .failure(LinkError("text: must be a string")) }
            func flag(_ key: String) -> Bool {
                obj[key].map { ($0 as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() && $0.boolValue } ?? false } ?? false
            }
            var boost: [String] = []
            if let b = obj["boost"] {
                guard let terms = b as? [Any], terms.allSatisfy({ $0 is String }) else {
                    return .failure(LinkError("boost: must be a list of strings"))
                }
                boost = terms.compactMap { $0 as? String }
            }
            return .success(Request(op, app: obj["app"] as? String, text: obj["text"] as? String,
                                    levels: flag("levels"), live: flag("live"), boost: boost))
        }
    }

    /// An app's word list for `voice listen --boost FILE`: one word or phrase per line; blank lines are skipped and
    /// each line's surrounding spaces trimmed.
    public static func boostList(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    // MARK: - Lines, Voice to client

    /// One word of a take, timed in seconds from the take's start on the audio's clock.
    public struct Word: Equatable, Sendable {
        public var w: String
        public var start: Double
        public var end: Double

        public init(w: String, start: Double, end: Double) {
            self.w = w
            self.start = start
            self.end = end
        }
    }

    /// scratch-ear's update line: `{"t", "confirmed", "volatile", "words": [{"w", "start", "end"}], "final"}`.
    /// `t` is seconds since the take's start on the wall clock, when the line was sent.
    public static func update(t: Double, confirmed: String, volatile: String = "", words: [Word], final: Bool) -> String {
        let ws = words.map { "{\"w\":\(quote($0.w)),\"start\":\(seconds($0.start)),\"end\":\(seconds($0.end))}" }
        return "{\"t\":\(seconds(t)),\"confirmed\":\(quote(confirmed)),\"volatile\":\(quote(volatile)),"
            + "\"words\":[\(ws.joined(separator: ","))],\"final\":\(final)}"
    }

    /// Lines that are not updates carry an `event` key, as scratch-ear's do.
    public enum Event {
        /// Once on a listen, when Voice took it: the speech model it transcribes with, and whether it is live
        /// (true: update lines while the person talks, then the final line; false: the final line only, after stop).
        public static func ready(model: String, live: Bool) -> String {
            "{\"event\":\"ready\",\"model\":\(quote(model)),\"live\":\(live)}"
        }
        public static func started() -> String { "{\"event\":\"start\"}" }
        /// 0.7 s of quiet after speech, on the take's audio clock. Listening goes on.
        public static func endOfSpeech(t: Double) -> String { "{\"event\":\"end_of_speech\",\"t\":\(seconds(t))}" }
        /// The microphone's level, 0 to 1, with `--levels` only: about twenty a second while a take is open.
        public static func level(t: Double, level: Double) -> String {
            "{\"event\":\"level\",\"t\":\(seconds(t)),\"level\":\(String(format: "%.3f", min(max(level, 0), 1)))}"
        }
        public static func error(_ message: String) -> String { "{\"event\":\"error\",\"message\":\(quote(message))}" }
        /// The answer to status. `microphone` is allowed, denied, restricted or not_asked.
        public static func status(microphone: String, listening: String?) -> String {
            "{\"event\":\"status\",\"running\":true,\"microphone\":\(quote(microphone)),\"listening\":\(listening.map(quote) ?? "null")}"
        }
        /// The answer to say, once the line has played.
        public static func said() -> String { "{\"event\":\"said\"}" }
    }

    // MARK: - JSON text

    public static func object(_ line: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any]
    }

    static func json(_ obj: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    /// Seconds to the millisecond, as scratch-ear prints them, so lines stay short and compare cleanly.
    public static func seconds(_ value: Double) -> String { String(format: "%.3f", value) }

    /// A JSON string literal. Hand-written so the line's key order and number format match scratch-ear's.
    public static func quote(_ s: String) -> String {
        var out = "\""
        for scalar in s.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case let c where c.value < 0x20: out += String(format: "\\u%04x", c.value)
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out + "\""
    }
}

public struct LinkError: Error, Equatable, CustomStringConvertible, LocalizedError {
    public let reason: String
    public init(_ reason: String) { self.reason = reason }
    public var description: String { reason }
    public var errorDescription: String? { reason }
}
