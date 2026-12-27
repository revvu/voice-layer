import Foundation
import Observation
@_exported import VoiceLink

/// A listen from inside an app: the same lines `voice listen --app NAME --levels` gives, as state a view reads.
/// Map any input of the app to `toggle()` (or `start()` and `stop()`); draw `levels` with VoiceWaveform; read each
/// take's words in `onFinal`.
@MainActor
@Observable
public final class VoiceListen {
    public enum State: Equatable, Sendable {
        /// Not connected, or the connection ended.
        case closed
        /// Connected, no take open.
        case ready
        /// A take is recording.
        case recording
        /// The take ended; its final line is coming.
        case writing
    }

    public let app: String
    public private(set) var state: State = .closed
    /// The newest levels of the open take, oldest first, at most `keep` (at least one is kept).
    public private(set) var levels: [Double] = []
    /// The last error line Voice sent, or why the connection could not open.
    public private(set) var error: String?
    /// Every take's final line: its text and timed words.
    @ObservationIgnored public var onFinal: (String, [VoiceLink.Word]) -> Void = { _, _ in }
    @ObservationIgnored public var onEndOfSpeech: (Double) -> Void = { _ in }
    public var keep = 9

    @ObservationIgnored private var connection: LinkConnection?

    public init(app: String) { self.app = app }

    /// A listen that is only drawn, never opened, for voice-check's renders. Not part of the library's API:
    /// voice-check is in another package, where `package` does not reach.
    @_spi(VoiceCheck) public init(app: String, drawn state: State, levels: [Double] = []) {
        self.app = app
        self.state = state
        self.levels = levels
    }

    /// Dropping the listen closes its connection, so Voice ends a take it left recording instead of keeping the
    /// microphone open for nobody.
    isolated deinit { connection?.close() }

    /// Connects to Voice and opens the listen with level lines. Voice not running throws, with the one line to show.
    public func open(path: String = VoiceLink.socketPath()) throws {
        guard connection == nil else { return }
        let conn = try LinkConnection.connect(path: path)
        connection = conn
        error = nil
        conn.send(VoiceLink.Request(.listen, app: app, levels: true).line)
        let lines = conn.lines()
        Task { @MainActor [weak self] in
            for await line in lines { self?.read(line) }
            self?.ended(conn.end)
        }
    }

    public func start() { send(.start) }
    public func stop() {
        if state == .recording { state = .writing }
        send(.stop)
    }
    public func toggle() {
        if state == .recording { state = .writing }
        send(.toggle)
    }
    /// Ends the open take with its final line, then the connection.
    public func quit() {
        if state == .recording { state = .writing }
        send(.quit)
    }

    private func send(_ op: VoiceLink.Op) {
        connection?.send(VoiceLink.Request(op).line)
    }

    /// The connection ended: a take still open lost its final line, which `error` then says.
    private func ended(_ end: LinkConnection.End?) {
        if case .tooLong(let limit) = end {
            error = "a line from Voice passed \(limit) bytes; the connection was cut"
        } else if state == .recording || state == .writing {
            error = "Voice closed the connection before the take's final line"
        }
        connection = nil
        levels = []
        state = .closed
    }

    private func read(_ line: String) {
        guard let obj = VoiceLink.object(line) else { return }
        switch obj["event"] as? String {
        case "ready": state = .ready
        case "start":
            levels = []
            state = .recording
        case "level":
            guard let l = obj["level"] as? Double else { return }
            levels.append(l)
            let kept = max(keep, 1)
            if levels.count > kept { levels.removeFirst(levels.count - kept) }
        case "end_of_speech": onEndOfSpeech(obj["t"] as? Double ?? 0)
        case "error":
            error = obj["message"] as? String
            // While a take is open, Voice's error line ends it in place of the final line (speech to text failed);
            // a refusal comes only with no take open. The state may still read recording: a stop or toggle sent
            // before the take's start line arrived leaves it there.
            if state == .recording || state == .writing {
                levels = []
                state = .ready
            }
        case nil where obj["final"] as? Bool == true:
            let words = (obj["words"] as? [[String: Any]] ?? []).compactMap { w -> VoiceLink.Word? in
                guard let text = w["w"] as? String, let s = w["start"] as? Double, let e = w["end"] as? Double else { return nil }
                return VoiceLink.Word(w: text, start: s, end: e)
            }
            levels = []
            state = .ready
            onFinal(obj["confirmed"] as? String ?? "", words)
        default: break
        }
    }
}
