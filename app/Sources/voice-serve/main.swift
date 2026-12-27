import ArgumentParser
import Foundation
import Hummingbird
import VoiceCore

/// The headless Voice Layer (docs/voice-serve.md): listens on loopback only.
/// Two requests: POST /apps/<bundle id>/turns with the words as the body, then GET /turns/<id>/sentences/<n> from
/// n = 0 until {"end": true}. The turn rules are all HeadlessVoice's and the laptop app's; this file is only HTTP.
@main
struct VoiceServe: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "voice-serve",
        abstract: "Voice Layer with no microphone and no voice: turns as text over HTTP on loopback.")

    @Option(help: "The loopback port.")
    var port = 7350

    @Option(help: "The model's id in models.json; default: the saved pick (defaults com.revvu.Voice model), else the start model.")
    var model: String?

    @Option(help: "The folder of the apps' config files; default ~/.config/voice-layer/apps.")
    var appsFolder: String?

    /// The model the laptop app saved: its defaults domain, named, as this is a separate program.
    static func savedModel() -> String? {
        (UserDefaults(suiteName: HostApp.ownBundleID) ?? .standard).string(forKey: "model")
    }

    func run() async throws {
        let file = try Resources.modelsFile()
        let id = model ?? file.headlessPick(saved: Self.savedModel())
        guard let row = file.model(id) else { throw ValidationError("No model \(id) in models.json.") }
        let prompt = try Resources.systemPrompt()
        let folder = appsFolder.map { URL(fileURLWithPath: $0) } ?? HostApp.appsFolder
        let voice = await MainActor.run {
            // The plain conversation (no app) never answers here, so it gets no model process of its own.
            let voice = HeadlessVoice(appsFolder: folder, systemPrompt: prompt) { app in
                guard let app else { return AppleModel() }
                return ModelFactory.make(row, for: app, systemPrompt: prompt) ?? AppleModel()
            }
            voice.start()
            return voice
        }
        NSLog("voice-serve: model %@, apps folder %@, port %d", row.id, folder.path, port)

        let router = Router()
        router.post("apps/:app/turns") { request, context -> Response in
            guard !Self.sentByWebPage(request) else {
                NSLog("Voice: turn from a web page refused")
                return Self.json(403, #"{"error":"voice-serve takes no turn from a web page"}"#)
            }
            let app = try context.parameters.require("app")
            let body = try await request.body.collect(upTo: 64 * 1024)
            let turn = await voice.send(app: app, words: String(buffer: body))
            return Self.json(200, #"{"turn":"\#(turn)"}"#)
        }
        router.get("turns/:turn/sentences/:n") { _, context -> Response in
            let turn = try context.parameters.require("turn")
            guard let n = Int(try context.parameters.require("n")), n >= 0 else {
                return Self.json(404, HeadlessVoice.Answer.unknown.json)
            }
            let answer = await voice.sentence(turn: turn, n)
            return Self.json(answer.status, answer.json)
        }
        let app = Application(router: router,
                              configuration: .init(address: .hostname("127.0.0.1", port: port), serverName: "voice-serve"))
        try await app.runService()
    }

    /// Browsers put these headers on what a page sends and no page can change them; a plain-text post needs no
    /// permission asked first, so refusing here is all that stops one. Origin is refused whatever it names: "null" is
    /// a page hiding its address, and voice-serve has no page of its own. Sec-Fetch-Site "none" is a request no page made.
    static func sentByWebPage(_ request: Request) -> Bool {
        if request.headers[.origin] != nil { return true }
        guard let site = request.headers[.init("Sec-Fetch-Site")!] else { return false }
        return site != "none"
    }

    static func json(_ status: Int, _ body: String) -> Response {
        Response(status: .init(code: status), headers: [.contentType: "application/json"],
                 body: .init(byteBuffer: ByteBuffer(string: body)))
    }
}
