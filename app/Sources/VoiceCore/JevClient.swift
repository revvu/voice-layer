import Foundation

// What this is for: the prototype wake mode's second setting (UserDefaults wakeMode = jev). Each level 2 segment's
// text goes to Jev, TypeSafe AI's decision model, with two questions: is it said to a voice assistant to have an app
// act, and to which open app. Only the text leaves the Mac, never the audio. What the answers decide is AppTurns'
// rule, not this client's.
// Why custom: TypeSafe publishes Python and JavaScript SDKs only, and no Swift SDK exists (docs.typesafe.ai/sdk.md,
// checked Dec 3, 2026). The API is one JSON POST (docs.typesafe.ai/api/system-one.md), so this calls it with
// URLSession, as OpenAIStyleClient calls chat servers. JevWakeTests freezes the request and the decision, replaying
// responses recorded from live calls.

/// One System One call per segment, and its two answers.
public struct JevClient: Sendable {
    public static let endpoint = URL(string: "https://api.typesafe.ai/v1/systemone")!
    /// The Keychain account of his TypeSafe key (KeyStore, service "Voice").
    public static let keyAccount = "typesafe"
    /// A call slower than this drops its segment: listening never waits longer on Jev.
    public static let defaultTimeout: TimeInterval = 2
    /// The criteria key for "no open app".
    public static let none = "none"
    /// Question (a): is the segment said to Voice Layer to have an app act. Tuned on experiments/wake's clips.
    public static let addressedQuestion = "Is this a request to a voice assistant, asking it to act or answer now?"
    /// Question (b): which open app.
    public static let appQuestion = "Which app is this said to, to have it do something?"
    public static let noneCriterion = "None of these apps: not said to an app, or none of them can do it"

    /// The bytes of one HTTP exchange: the app sends it with URLSession; tests replay recorded responses.
    public typealias Send = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    public let token: String
    public let model: String
    public let timeout: TimeInterval
    let send: Send

    public init(token: String, model: String = "jev-latest", timeout: TimeInterval = defaultTimeout, send: Send? = nil) {
        self.token = token
        self.model = model
        self.timeout = timeout
        self.send = send ?? Self.urlSession
    }

    /// One open app with a config, as Jev's option: the criteria key is its bundle identifier.
    public struct App: Equatable, Sendable {
        public let id: String
        /// Its config's name and its tools' about lines, cut to 300 characters.
        public let description: String

        public init(id: String, app: HostApp) {
            self.id = id
            let about = ([app.name + ":"] + app.tools.map(\.about)).joined(separator: " ")
            description = String(about.prefix(300))
        }

        public init(id: String, description: String) {
            self.id = id
            self.description = description
        }
    }

    /// What one call found; never the segment's words.
    public struct Answer: Equatable, Sendable {
        /// The probability the segment is said to Voice Layer to have an app act (question a).
        public var addressed: Double
        /// The chosen option of question (b): an app's bundle identifier, or `none`.
        public var app: String
        /// The probability of that option.
        public var appProbability: Double
        /// The model that answered, as the response names it ("jev-1.14.0" for jev-latest).
        public var version: String
        public var inputTokens: Int?
        public var outputTokens: Int?
    }

    /// One call's outcome: its status and round trip are known even when it failed.
    public struct Outcome: Sendable {
        public var answer: Answer?
        /// The HTTP status; nil when no response came (a timeout, no network).
        public var status: Int?
        public var seconds: Double
        /// Why it failed, never the key or the words.
        public var error: String?
    }

    public func request(state: String, apps: [App]) throws -> URLRequest {
        var req = URLRequest(url: Self.endpoint)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.timeoutInterval = timeout
        var criteria: [String: String] = [:]
        for a in apps { criteria[a.id] = a.description }
        criteria[Self.none] = Self.noneCriterion
        let body: [String: Any] = [
            "model": model,
            "state": state,
            "questions": [
                "addressed": ["type": "noul", "instructions": Self.addressedQuestion],
                "app": ["type": "choice", "instructions": Self.appQuestion, "criteria": criteria],
            ],
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        return req
    }

    /// Asks both questions about one segment. Never throws: a failure is an outcome with no answer.
    public func ask(state: String, apps: [App]) async -> Outcome {
        let t0 = Date()
        func took() -> Double { Date().timeIntervalSince(t0) }
        do {
            let req = try request(state: state, apps: apps)
            let send = self.send, timeout = self.timeout
            // The whole exchange races the timeout, whoever sends it.
            let (data, response) = try await withThrowingTaskGroup(of: (Data, HTTPURLResponse).self) { group in
                group.addTask { try await send(req) }
                group.addTask {
                    try await Task.sleep(for: .seconds(timeout))
                    throw URLError(.timedOut)
                }
                defer { group.cancelAll() }
                return try await group.next()!
            }
            guard response.statusCode == 200 else {
                return Outcome(answer: nil, status: response.statusCode, seconds: took(), error: "HTTP \(response.statusCode)")
            }
            guard let answer = Self.parse(data) else {
                return Outcome(answer: nil, status: 200, seconds: took(), error: "unreadable response")
            }
            return Outcome(answer: answer, status: 200, seconds: took(), error: nil)
        } catch let e as URLError {
            return Outcome(answer: nil, status: nil, seconds: took(),
                           error: e.code == .timedOut ? "timed out" : "network \(e.code.rawValue)")
        } catch {
            return Outcome(answer: nil, status: nil, seconds: took(), error: "request failed")
        }
    }

    /// The two answers out of a System One response.
    public static func parse(_ data: Data) -> Answer? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let answers = obj["answers"] as? [String: Any],
              let a = answers["addressed"] as? [String: Any], let noul = (a["noul"] as? NSNumber)?.doubleValue,
              let b = answers["app"] as? [String: Any], let choice = b["choice"] as? String else { return nil }
        let probabilities = b["probabilities"] as? [String: Any] ?? [:]
        let usage = obj["usage"] as? [String: Any] ?? [:]
        return Answer(addressed: noul, app: choice,
                      appProbability: (probabilities[choice] as? NSNumber)?.doubleValue ?? 0,
                      version: obj["model"] as? String ?? "",
                      inputTokens: (usage["input_tokens"] as? NSNumber)?.intValue,
                      outputTokens: (usage["output_tokens"] as? NSNumber)?.intValue)
    }

    /// The log line of one call: both probabilities, the chosen app, the status, the round trip and the tokens.
    /// Never the words, never the key.
    public static func logLine(_ o: Outcome) -> String {
        var s = "Voice: jev"
        if let a = o.answer {
            s += String(format: " addressed %.2f app %@ %.2f", a.addressed, a.app, a.appProbability)
        }
        s += " HTTP \(o.status.map(String.init) ?? "none")" + String(format: " %.3fs", o.seconds)
        if let a = o.answer {
            s += " tokens \(a.inputTokens.map(String.init) ?? "?")/\(a.outputTokens.map(String.init) ?? "?") \(a.version)"
        }
        if let e = o.error { s += " (\(e))" }
        return s
    }

    /// A dedicated session with no cache; `ask` cuts each exchange off at the client's timeout.
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        return URLSession(configuration: c)
    }()

    static let urlSession: Send = { req in
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }
}
