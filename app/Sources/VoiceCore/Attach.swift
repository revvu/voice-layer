import Foundation
import VoiceLink

/// What a take heard, written down once it ended: the whole text and its words, timed from the take's first sample.
public struct ListenTranscript: Equatable, Sendable {
    public var text: String
    public var words: [VoiceLink.Word]

    public init(text: String, words: [VoiceLink.Word]) {
        self.text = text
        self.words = words
    }
}

/// The audio side of an app's take: the microphone in Voice, frames from a file in voice-check, a stand-in in tests.
@MainActor
public protocol ListenTaking: AnyObject {
    /// The speech model the takes are written down with, as the ready line names it.
    var model: String { get }
    /// Starts recording. `onAudio` gets the take's samples, mono at `TakeMeter.sampleRate`, in order, on the main actor.
    func begin(onAudio: @escaping @MainActor ([Float]) -> Void) async throws
    /// Stops recording and writes the take down.
    func end() async throws -> ListenTranscript
    /// Stops recording and hands back every sample of the take, for a live take whose words were written as it
    /// went: what `onAudio` has not delivered yet is at its end.
    func endRecording() throws -> [Float]
    /// Stops recording and drops the take.
    func cancel()
}

/// The level and end-of-speech readings of a take, from its samples: what the level lines and the pill's waveform
/// show, and when the end_of_speech line goes.
/// The end of speech is Voice Layer's measured energy rule (experiments/RESULTS.md, energy-timer 0.7 s): 32 ms
/// frames, a frame below -45 dBFS RMS is quiet, and 0.7 s of quiet after speech ends it; once per stretch of speech.
/// It is the rule scratch-ear's lines were made with, so an app reading them sees the same timing.
/// The level is AudioEngine's meter, (dBFS + 50) / 40 clamped to 0...1, over 50 ms windows: twenty a second.
/// Frozen by TakeMeterTests.
public struct TakeMeter: Sendable {
    public static let sampleRate = 16_000.0
    public static let frameSamples = 512
    public static let quietDBFS: Float = -45
    public static let quietSeconds = 0.7
    public static let levelSamples = 800

    public enum Reading: Equatable, Sendable {
        /// The level of the window that ended at `t` seconds.
        case level(t: Double, level: Double)
        /// Speech ended: `t` is the end of the frame that completed 0.7 s of quiet.
        case endOfSpeech(t: Double)
    }

    private var frame: [Float] = []
    private var window: [Float] = []
    private var fed = 0
    private var heardSpeech = false
    private var quietFrames = 0

    public init() {}

    public mutating func feed(_ samples: [Float]) -> [Reading] {
        var out: [Reading] = []
        for s in samples {
            fed += 1
            frame.append(s)
            window.append(s)
            if window.count == Self.levelSamples {
                out.append(.level(t: Double(fed) / Self.sampleRate, level: Self.level(window)))
                window.removeAll(keepingCapacity: true)
            }
            if frame.count == Self.frameSamples {
                if Self.dbfs(frame) >= Self.quietDBFS {
                    heardSpeech = true
                    quietFrames = 0
                } else if heardSpeech {
                    quietFrames += 1
                    if Double(quietFrames * Self.frameSamples) / Self.sampleRate >= Self.quietSeconds {
                        out.append(.endOfSpeech(t: Double(fed) / Self.sampleRate))
                        heardSpeech = false
                        quietFrames = 0
                    }
                }
                frame.removeAll(keepingCapacity: true)
            }
        }
        return out
    }

    static func dbfs(_ x: [Float]) -> Float {
        var sum: Float = 0
        for v in x { sum += v * v }
        return 20 * log10(max((sum / Float(max(x.count, 1))).squareRoot(), 1e-7))
    }

    static func level(_ x: [Float]) -> Double {
        min(max((Double(dbfs(x)) + 50) / 40, 0), 1)
    }
}

/// Voice's side of the attach link (docs/voice-layer-apps.md, "Attach an app"): it answers status and say, and runs
/// each app's listen. One take records at a time, as the conversation and dictation share the microphone (MicOwner);
/// while an app's listen is open, between takes too, the conversation's controls and dictation wait. Voice knows no app's button: an app maps whatever it likes to
/// start, stop or toggle.
/// Frozen by AttachTests.
@MainActor
@Observable
public final class Attach {
    public enum Take: Equatable, Sendable { case idle, recording, writing }

    /// The open take: recording, or being written down.
    public private(set) var take: Take = .idle
    /// The app whose take is open, as its listen named it.
    public private(set) var takeApp: String?
    /// The open take's app draws its own waveform (it asked for level lines), so Voice's pill stays hidden.
    public private(set) var appDrawsWaveform = false
    /// The newest levels of the open take, oldest first, at most `pillBars`: the pill's waveform.
    public private(set) var levels: [Double] = []
    public static let pillBars = 9
    /// Whether a take holds the microphone.
    public var taking: Bool { take != .idle }
    /// How many listens are open: while any is, the conversation's controls and dictation wait, between takes too.
    public private(set) var openListens = 0
    /// A `voice say` line is playing: nothing else starts recording or speaking until it ends.
    public private(set) var saying = false
    /// An attached app holds the microphone (MicOwner.listen): a listen is open or a say is playing.
    public var holds: Bool { openListens > 0 || saying }

    @ObservationIgnored public var taker: any ListenTaking
    /// The streaming speech to text of live listens; nil refuses a live listen.
    @ObservationIgnored public var live: (any LiveTranscribing)?
    /// Who holds the microphone apart from an app's take: the conversation and dictation.
    @ObservationIgnored public var mic: () -> MicOwner = { .nobody }
    /// The microphone's permission: allowed, denied, restricted or not_asked.
    @ObservationIgnored public var microphone: () -> String = { "not_asked" }
    /// Speaks a line for `voice say`; throws a refusal, whose message goes back as an error line.
    @ObservationIgnored public var speak: (_ text: String, _ app: String?) async throws -> Void = { _, _ in
        throw LinkError("Voice cannot speak here")
    }
    /// Called when a take starts or ends, so the app can run its audio engine and its pill.
    @ObservationIgnored public var onTake: (Take) -> Void = { _ in }
    /// Called when a say has ended, played or refused, so the app can stop its audio engine.
    @ObservationIgnored public var onSaid: () -> Void = {}
    @ObservationIgnored public var log: (String) -> Void = { NSLog("%@", $0) }

    /// The listens open now, in the order they opened.
    @ObservationIgnored private var sessions: [Session] = []
    @ObservationIgnored private var owner: Session?
    @ObservationIgnored private var meter = TakeMeter()
    /// When the open take started, on the wall clock: an update line's t counts from it.
    @ObservationIgnored private var startedAt = Date()
    /// Counts takes, so a late reading of an ended take is dropped.
    @ObservationIgnored private var takeID = 0
    /// The open live take's words, written as its samples arrive.
    @ObservationIgnored private var liveRun: LiveRun?

    final class Session {
        let app: String
        let levels: Bool
        let live: Bool
        let boost: [String]
        let send: (String) -> Void
        init(app: String, levels: Bool, live: Bool = false, boost: [String] = [], send: @escaping (String) -> Void) {
            self.app = app
            self.levels = levels
            self.live = live
            self.boost = boost
            self.send = send
        }
    }

    /// A live take's streaming: samples queue in `feed` in the order they arrived and one task hands them to the
    /// model in turn, so a slow decode delays the words but never reorders them or holds up the level lines.
    @MainActor final class LiveRun {
        let feed: AsyncStream<[Float]>.Continuation
        var task: Task<Void, Never>?
        /// Samples queued so far: the take's samples past this are its tail, not yet heard when it stopped.
        var queued = 0
        var words = LiveWords()
        var lastLine: LiveWords.Line?
        /// The first decode that failed; the take then ends with an error line in place of its final line.
        var failure: Error?
        init(feed: AsyncStream<[Float]>.Continuation) { self.feed = feed }
    }

    public init(taker: any ListenTaking) {
        self.taker = taker
    }

    /// Serves one connection until it ends: its first line names what it asks; a listen's later lines are takes.
    public func serve(_ connection: LinkConnection) {
        let lines = connection.lines(limit: LinkConnection.requestLimit, backlog: LinkConnection.requestBacklog)
        Task { @MainActor [weak self] in
            await self?.serve(lines: lines, send: connection.send, close: connection.close, connected: { connection.end == nil })
        }
    }

    /// The connection's lines handled in order, one at a time: a stop's final line goes out before the next line is
    /// read. `close` ends the connection from Voice's side. Once `connected` is false the client has gone, and a
    /// listen's lines still waiting are dropped: a start among them would record for nobody.
    public func serve(lines: AsyncStream<String>, send: @escaping (String) -> Void, close: @escaping () -> Void,
                      connected: @escaping () -> Bool = { true }) async {
        var iterator = lines.makeAsyncIterator()
        guard let first = await iterator.next() else { return close() }
        let request: VoiceLink.Request
        switch VoiceLink.Request.parse(first) {
        case .success(let r): request = r
        case .failure(let e):
            send(VoiceLink.Event.error(e.reason))
            return close()
        }
        switch request.op {
        case .status:
            send(VoiceLink.Event.status(microphone: microphone(), listening: takeApp ?? sessions.last?.app))
            close()
        case .say:
            guard let text = request.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                send(VoiceLink.Event.error("say needs text"))
                return close()
            }
            guard !saying else {
                send(VoiceLink.Event.error("another say is playing"))
                return close()
            }
            saying = true
            let line: String
            do {
                try await speak(text, request.app)
                line = VoiceLink.Event.said()
            } catch {
                line = VoiceLink.Event.error((error as? LinkError)?.reason ?? error.localizedDescription)
            }
            saying = false
            onSaid()
            send(line)
            close()
        case .listen:
            guard let app = request.app?.trimmingCharacters(in: .whitespaces), !app.isEmpty else {
                send(VoiceLink.Event.error("listen needs app, the name Voice shows while it listens"))
                return close()
            }
            if !request.boost.isEmpty && !request.live {
                send(VoiceLink.Event.error("boost needs live: the words are boosted in live takes only"))
                return close()
            }
            if request.live {
                guard let live else {
                    send(VoiceLink.Event.error("live words are not available in this Voice"))
                    return close()
                }
                // The first live listen loads the streaming model (and downloads it once); its lines wait for ready.
                do { try await live.prepare(boost: request.boost) } catch {
                    send(VoiceLink.Event.error("the live speech model did not load: \(error.localizedDescription)"))
                    return close()
                }
            }
            let session = Session(app: app, levels: request.levels, live: request.live, boost: request.boost, send: send)
            sessions.append(session)
            openListens = sessions.count
            log("Voice: \(app) opened a\(request.live ? " live" : "") listen")
            send(VoiceLink.Event.ready(model: request.live ? live?.model ?? taker.model : taker.model, live: request.live))
            listening: while let line = await iterator.next() {
                guard connected() else { break listening }
                if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
                switch VoiceLink.Request.parse(line) {
                case .failure(let e): send(VoiceLink.Event.error(e.reason))
                case .success(let r):
                    switch r.op {
                    case .start: await start(session)
                    case .stop: await stop(session)
                    case .toggle: if owner === session && take == .recording { await stop(session) } else { await start(session) }
                    case .quit:
                        await stop(session)
                        break listening
                    case .status, .say, .listen:
                        send(VoiceLink.Event.error("\(r.op.rawValue) is not a listen's line (start, stop, toggle or quit)"))
                    }
                }
            }
            // A listen that ends without quit drops its take unwritten: nobody is left to read its final line.
            if owner === session { cancelTake() }
            sessions.removeAll { $0 === session }
            openListens = sessions.count
            log("Voice: \(app) closed its listen")
            close()
        case .start, .stop, .toggle, .quit:
            send(VoiceLink.Event.error("\(request.op.rawValue) needs a listen first: send {\"op\":\"listen\",\"app\":…}"))
            close()
        }
    }

    /// Starts a take for `session`. Its own take recording is ended first, with its final line, as scratch-ear's start
    /// does; another app's take, the conversation or dictation holding the microphone refuses it with an error line.
    private func start(_ session: Session) async {
        if owner === session, take == .recording { await stop(session) }
        if let other = owner, other !== session {
            return session.send(VoiceLink.Event.error("\(other.app) holds the microphone"))
        }
        if saying { return session.send(VoiceLink.Event.error("a say is playing")) }
        let holder = mic()
        guard holder.allows(.listen) else {
            return session.send(VoiceLink.Event.error("\(holder.holder) holds the microphone"))
        }
        takeID += 1
        let id = takeID
        owner = session
        takeApp = session.app
        appDrawsWaveform = session.levels
        levels = []
        meter = TakeMeter()
        take = .recording
        onTake(.recording)
        if session.live, let live {
            do { try await live.begin(boost: session.boost) } catch {
                guard takeID == id else { return }
                clear()
                return session.send(VoiceLink.Event.error("live speech to text did not start: \(error.localizedDescription)"))
            }
            guard takeID == id else { return }
            liveRun = startLive(live, session: session, take: id)
        }
        do {
            try await taker.begin { [weak self] samples in self?.heard(samples, take: id) }
        } catch {
            guard takeID == id else { return }
            taker.cancel()
            cancelLive()
            clear()
            return session.send(VoiceLink.Event.error("the microphone did not start: \(error.localizedDescription)"))
        }
        guard takeID == id else { return }
        startedAt = Date()
        session.send(VoiceLink.Event.started())
    }

    /// Starts the task that feeds a live take's samples to the model and sends an update line each time its
    /// confirmed or volatile words change.
    private func startLive(_ live: any LiveTranscribing, session: Session, take id: Int) -> LiveRun {
        let (stream, feed) = AsyncStream.makeStream(of: [Float].self)
        let run = LiveRun(feed: feed)
        run.task = Task { @MainActor [weak self, weak run] in
            for await samples in stream {
                guard let run, run.failure == nil else { continue }
                do {
                    let heard = try await live.feed(samples)
                    guard let self, self.takeID == id else { return }
                    run.words.add(heard)
                    let line = run.words.line(final: false)
                    if !run.words.isEmpty, !line.sameText(as: run.lastLine) {
                        run.lastLine = line
                        session.send(line.json(t: Date().timeIntervalSince(self.startedAt)))
                    }
                } catch {
                    run.failure = error
                }
            }
        }
        return run
    }

    private func heard(_ samples: [Float], take id: Int) {
        guard id == takeID, take == .recording, let session = owner else { return }
        if let run = liveRun {
            run.queued += samples.count
            run.feed.yield(samples)
        }
        for reading in meter.feed(samples) {
            switch reading {
            case .level(let t, let level):
                if session.levels {
                    session.send(VoiceLink.Event.level(t: t, level: level))
                } else {
                    levels.append(level)
                    if levels.count > Self.pillBars { levels.removeFirst(levels.count - Self.pillBars) }
                }
            case .endOfSpeech(let t):
                session.send(VoiceLink.Event.endOfSpeech(t: t))
            }
        }
    }

    /// Ends `session`'s take, if it has one recording, and sends its final line. Nothing open is no error: stop and
    /// quit may come at any time.
    private func stop(_ session: Session) async {
        guard owner === session, take == .recording else { return }
        let id = takeID
        take = .writing
        onTake(.writing)
        if let run = liveRun, let live {
            return await stopLive(run, live, session: session, take: id)
        }
        let result: Result<ListenTranscript, Error>
        do { result = .success(try await taker.end()) } catch { result = .failure(error) }
        guard id == takeID else { return }
        let t = Date().timeIntervalSince(startedAt)
        clear()
        switch result {
        case .success(let heard):
            session.send(VoiceLink.update(t: t, confirmed: heard.text, words: heard.words, final: true))
        case .failure(let error):
            session.send(VoiceLink.Event.error("speech to text: \(error.localizedDescription)"))
        }
    }

    /// Ends a live take: the samples it had not heard yet go to the model, the model decodes what is left, and the
    /// final line carries every word, rescored when the listen boosts words.
    private func stopLive(_ run: LiveRun, _ live: any LiveTranscribing, session: Session, take id: Int) async {
        var failure: Error?
        do {
            let all = try taker.endRecording()
            if all.count > run.queued { run.feed.yield(Array(all[run.queued...])) }
        } catch { failure = error }
        run.feed.finish()
        await run.task?.value
        guard id == takeID else { return }
        failure = failure ?? run.failure
        if failure == nil {
            do {
                let (heard, rescored) = try await live.finish()
                run.words.add(heard)
                if let rescored { run.words.replaceText(with: rescored) }
            } catch { failure = error }
        } else {
            await live.cancel()
        }
        guard id == takeID else { return }
        let t = Date().timeIntervalSince(startedAt)
        clear()
        if let failure {
            session.send(VoiceLink.Event.error("speech to text: \(failure.localizedDescription)"))
        } else {
            session.send(run.words.line(final: true).json(t: t))
        }
    }

    private func cancelLive() {
        guard let run = liveRun else { return }
        liveRun = nil
        run.feed.finish()
        run.task?.cancel()
        if let live { Task { await live.cancel() } }
    }

    private func cancelTake() {
        taker.cancel()
        cancelLive()
        clear()
    }

    private func clear() {
        takeID += 1
        liveRun = nil
        owner = nil
        takeApp = nil
        appDrawsWaveform = false
        levels = []
        take = .idle
        onTake(.idle)
    }
}
