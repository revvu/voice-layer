import Foundation

/// An app Voice Layer talks to, from its config file: the command-line tools the model may run, each with a few
/// words on what its commands do. It names no model: the model is the one he picked.
/// Every field must be present and valid, so a half-written file is refused with one line naming the field.
/// docs/voice-layer-apps.md is the one home of the file's fields; HostAppGuideTests keeps its examples accepted here.
public struct HostApp: Equatable, Sendable {
    /// One program the model may run: a short name the model calls it by, its absolute path, and what it does.
    public struct Tool: Equatable, Sendable {
        public let name: String
        /// The absolute path of the executable.
        public let command: String
        public let about: String

        public init(name: String, command: String, about: String) {
            self.name = name
            self.command = command
            self.about = about
        }

        static let fields = ["name", "command", "about"]
    }

    public let name: String
    /// The programs the model may run, in the file's order; never empty.
    public let tools: [Tool]
    /// The app's working folder: its commands run there, and files left in it stay. With a config file it is that
    /// file's path with .json removed (apps/com.example.Brindle.json works out of apps/com.example.Brindle/), the one
    /// rule for every way a config loads; only an app with no file (tests) is given a folder.
    public let folder: URL
    /// The config file itself, when the app was loaded from one.
    public let file: URL?
    /// The app's VOICE.md, word for word: what Voice Layer is for inside this app, in the app's own words. It opens
    /// each of the app's conversations, before Voice Layer's own rules. Nil when the app has none.
    public let voiceText: String?
    /// Whether replies in this app are spoken (version 3's `voice`): false shows each reply as text only. A version 2
    /// file has no `voice` and speaks, as every app did before.
    public let speaks: Bool

    /// The one model tool's name, whatever the app's programs: only one app is attached at a time.
    public static let toolName = "run_app"

    /// Each version's fields: 2 lists its programs under tools (version 1 named one command); 3 adds `voice`.
    static let fields: [Int: [String]] = [2: ["version", "name", "tools"], 3: ["version", "name", "tools", "voice"]]

    /// `folder` is used only when there is no `file`: a file's folder is derived from it.
    public init(name: String, tools: [Tool], folder: URL, file: URL? = nil, voiceText: String? = nil, speaks: Bool = true) {
        self.name = name
        self.tools = tools
        self.folder = file.map(Self.workFolder(of:)) ?? folder
        self.file = file
        self.voiceText = voiceText
        self.speaks = speaks
    }

    /// A config file's working folder: its path with .json removed.
    public static func workFolder(of file: URL) -> URL {
        file.deletingPathExtension()
    }

    /// A config file's VOICE.md: beside it, its path with .json made .md (apps/com.example.Brindle.json reads
    /// apps/com.example.Brindle.md). Out of the working folder, so no tool the model runs can touch it: only the
    /// app's makers change it. The one place its path is spelled.
    public static func voiceFile(of config: URL) -> URL {
        config.deletingPathExtension().appendingPathExtension("md")
    }

    public static func load(_ url: URL) throws -> HostApp {
        let data: Data
        do { data = try Data(contentsOf: url) } catch { throw HostAppError("cannot read \(url.path)") }
        let app = try decode(data, folder: workFolder(of: url), file: url)
        guard let text = try voiceText(of: url) else { return app }
        return HostApp(name: app.name, tools: app.tools, folder: app.folder, file: app.file, voiceText: text, speaks: app.speaks)
    }

    /// The text of a config's VOICE.md, read only: none, or only whitespace, is nil; otherwise the text as written,
    /// less its trailing newlines. A file that cannot be read as UTF-8 text refuses the app, as a broken config does.
    static func voiceText(of config: URL) throws -> String? {
        let file = voiceFile(of: config)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let data: Data
        do { data = try Data(contentsOf: file) } catch { throw HostAppError("VOICE.md: cannot read \(file.path)") }
        guard let text = String(data: data, encoding: .utf8) else {
            throw HostAppError("VOICE.md: \(file.path) is not UTF-8 text")
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        var end = text.endIndex
        while end > text.startIndex, text[text.index(before: end)].isNewline { end = text.index(before: end) }
        return String(text[..<end])
    }

    /// What looking an app up found: its file, no file, or a file refused with the field at fault.
    public enum Lookup: Equatable, Sendable {
        case app(HostApp)
        case none
        case refused(String)

        public var app: HostApp? {
            if case .app(let a) = self { return a }
            return nil
        }
    }

    /// Voice's own bundle identifier: in front of itself it is the plain conversation.
    public static let ownBundleID = "com.revvu.Voice"

    /// One file per app, named by the app's bundle identifier: ~/.config/voice-layer/apps/com.example.Brindle.json.
    public static var appsFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/voice-layer/apps")
    }

    /// The config file of the app in front, read afresh on every call (no cache, no watcher), so a new file works
    /// on the next turn. The file system matches the name (APFS ignores case by default, as macOS does for bundle
    /// identifiers). A symbolic link is read through but not resolved, so the working folder stays in apps/, in
    /// Voice Layer's folder on this Mac, never beside the link's target in the app's own repo or data. No
    /// identifier, Voice itself, no file and no folder are all `.none`: the plain conversation.
    /// Custom because no library maps an app's identity to a config file; HostAppLookupTests freezes it.
    public static func lookup(bundleID: String?, in folder: URL = appsFolder) -> Lookup {
        guard let id = bundleID, !id.isEmpty, !id.contains("/"), !id.hasPrefix("."),
              id.caseInsensitiveCompare(ownBundleID) != .orderedSame else { return .none }
        let file = folder.appendingPathComponent(id + ".json")
        guard FileManager.default.fileExists(atPath: file.path) else { return .none }
        do { return .app(try load(file)) } catch { return .refused(error.localizedDescription) }
    }

    /// Every config file in the folder that loads, read afresh on every call as the lookup is: what a spoken name
    /// is matched against. A refused file names no app, and Voice's own identifier is never one.
    public static func configs(in folder: URL = appsFolder) -> [AppName.Config] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.sorted { $0.path < $1.path }.compactMap { file in
            let id = file.deletingPathExtension().lastPathComponent
            guard let app = lookup(bundleID: id, in: folder).app else { return nil }
            return AppName.Config(id: id, name: app.name)
        }
    }

    /// The one line a turn's start logs: the active app, then its file's name, "none", or the refusal.
    public static func logLine(bundleID: String?, _ found: Lookup) -> String {
        let what: String
        switch found {
        case .app(let a): what = a.voiceText == nil ? a.name : a.name + ", with VOICE.md"
        case .none: what = "none"
        case .refused(let reason): what = "refused: \(reason)"
        }
        return "Voice: active app \(bundleID ?? "unknown"): \(what)"
    }

    public static func decode(_ data: Data, folder: URL, file: URL? = nil) throws -> HostApp {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw HostAppError("not a JSON object")
        }
        // The version first, so a file in an older shape reads why, not which of its fields is unknown.
        guard let v = obj["version"] else { throw HostAppError("version: missing") }
        // JSON true also bridges to NSNumber 1; only the numbers 2 and 3 are versions.
        guard let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
              let fields = fields.first(where: { Double($0.key) == n.doubleValue })?.value else {
            throw HostAppError("version: must be 2 or 3 (version 1 named one command; see docs/voice-layer-apps.md)")
        }
        if let extra = obj.keys.sorted().first(where: { !fields.contains($0) }) {
            if extra == "voice" { throw HostAppError("voice: not a field in version 2 (version 3 adds it)") }
            throw HostAppError("\(extra): not a field (the fields are \(fields.joined(separator: ", ")))")
        }
        let name = try string(obj, "name", at: "name")
        var speaks = true
        if fields.contains("voice") {
            guard let voice = obj["voice"] else { throw HostAppError("voice: missing (true speaks replies, false shows them as text)") }
            guard let b = voice as? NSNumber, CFGetTypeID(b) == CFBooleanGetTypeID() else {
                throw HostAppError("voice: must be true or false")
            }
            speaks = b.boolValue
        }
        guard let list = obj["tools"] else { throw HostAppError("tools: missing") }
        guard let items = list as? [Any], !items.isEmpty else {
            throw HostAppError("tools: must be a non-empty list of tools")
        }
        var tools: [Tool] = []
        for (i, item) in items.enumerated() {
            let at = "tools[\(i)]"
            guard let t = item as? [String: Any] else { throw HostAppError("\(at): must be an object") }
            if let extra = t.keys.sorted().first(where: { !Tool.fields.contains($0) }) {
                throw HostAppError("\(at).\(extra): not a field (a tool's fields are \(Tool.fields.joined(separator: ", ")))")
            }
            let toolName = try string(t, "name", at: "\(at).name")
            guard toolName.wholeMatch(of: #/[a-z][a-z0-9-]{0,31}/#) != nil else {
                throw HostAppError("\(at).name: \(toolName) must be lowercase letters, digits and hyphens, starting with a letter, at most 32")
            }
            guard !tools.contains(where: { $0.name == toolName }) else {
                throw HostAppError("\(at).name: \(toolName) is already the name of another tool")
            }
            let command = try string(t, "command", at: "\(at).command")
            try checkCommand(command, at: "\(at).command")
            let about = try string(t, "about", at: "\(at).about")
            tools.append(Tool(name: toolName, command: command, about: about))
        }
        return HostApp(name: name, tools: tools, folder: folder, file: file, speaks: speaks)
    }

    private static func string(_ obj: [String: Any], _ key: String, at path: String) throws -> String {
        guard let v = obj[key] else { throw HostAppError("\(path): missing") }
        guard let s = v as? String, !s.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw HostAppError("\(path): must be a non-empty string")
        }
        return s
    }

    /// The file listing the Mac's shells, one path per line.
    static let shellsFile = "/etc/shells"

    private static func checkCommand(_ command: String, at path: String) throws {
        guard command.hasPrefix("/") else { throw HostAppError("\(path): must be an absolute path (no ~)") }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: command, isDirectory: &isDir), !isDir.boolValue,
              FileManager.default.isExecutableFile(atPath: command) else {
            throw HostAppError("\(path): \(command) is not an executable file")
        }
        // A lint for config authors, matching the rule "never a shell". It is not a security boundary: a named
        // program that runs code from its arguments (python3 -c) is allowed. The real guarantee is CommandRunner:
        // an argument list, never a shell.
        guard let text = try? String(contentsOfFile: shellsFile, encoding: .utf8) else {
            throw HostAppError("\(path): cannot read \(shellsFile) to check for a shell")
        }
        let resolved = URL(fileURLWithPath: command).resolvingSymlinksInPath().path
        let shells = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
        if shells.contains(where: { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path == resolved }) {
            throw HostAppError("\(path): \(command) is a shell (listed in \(shellsFile)); name a program, not a shell")
        }
    }

    /// The args parameter, the same for one tool or several.
    private static let argsParameter: [String: any Sendable] = [
        "type": "array", "items": ["type": "string"],
        "description": "The arguments after the command. Give each argument as its own string. A list of one "
            + "string is split into arguments the way a shell splits a command line, so quote an argument "
            + "that contains spaces.",
    ]

    /// The one model tool, run_app: the one place what the model reads about the app's programs is written, and
    /// the only place one program and several differ. With one program it reads exactly as before programs became
    /// a list; with several it names them and takes which one in `tool`.
    public var tool: ToolSpec {
        if tools.count == 1, let only = tools.first {
            return ToolSpec(name: Self.toolName, description: "Runs \(name)'s command-line tool. \(only.about)", parameters: [
                "type": "object",
                "properties": ["args": Self.argsParameter] as [String: any Sendable],
                "required": ["args"],
            ], config: file)
        }
        let about = tools.map { "\($0.name): \($0.about)" }.joined(separator: " ")
        return ToolSpec(name: Self.toolName,
                        description: "Runs one of \(name)'s command-line tools, named in tool. \(about)", parameters: [
            "type": "object",
            "properties": [
                "tool": [
                    "type": "string", "enum": tools.map(\.name), "description": "Which tool to run.",
                ] as [String: any Sendable],
                "args": Self.argsParameter,
            ] as [String: any Sendable],
            "required": ["tool", "args"],
        ], config: file)
    }

    /// What an attached app tells the model about a held command (docs/voice-layer-apps.md, "Commands that destroy
    /// something").
    public static let heldSentence = "When a command answers that it is held, do not run it again, and end the reply "
        + "with one short question that covers every held command; never say it was done."

    /// The system prompt of an attached app: its VOICE.md first, when it has one, then the base with the sentences
    /// the app adds (what it can run, and what to do with a held command). Voice Layer's own rules come last, so they
    /// hold whatever the VOICE.md says. The one place an app's prompt is built; every model's start goes through it.
    public func systemPrompt(_ base: String) -> String {
        let can = tools.count == 1
            ? "You can run \(name)'s command-line tool with \(Self.toolName); "
            : "You can run \(name)'s command-line tools with \(Self.toolName), naming the tool; "
        let rules = base + "\n\n" + can + "use it when the answer needs the app, "
            + "then answer in one to three spoken sentences from what it printed. " + Self.heldSentence
        return voiceText.map { $0 + "\n\n" + rules } ?? rules
    }

    /// What the model reads back for a call this app turns away unrun.
    public var badArguments: String {
        tools.count == 1
            ? "not run: call \(Self.toolName) with {\"args\": [strings]}"
            : "not run: call \(Self.toolName) with {\"tool\": one of \(tools.map(\.name).joined(separator: ", ")), \"args\": [strings]}"
    }

    /// What a call runs: {"tool": "…", "args": ["…", …]}. With several tools, tool must name one of them; with one,
    /// it may be left out or name that one. Nil when the call is not run_app, names no tool it may, or its arguments
    /// are not a list of strings. A list of one string is a command line, split as a shell splits one (ShellWords,
    /// no shell runs); two or more strings run as given; no args is no arguments.
    public func target(of call: ToolCall) -> (tool: Tool, args: [String])? {
        guard call.name == Self.toolName else { return nil }
        let text = call.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
        let obj: [String: Any]
        if text.isEmpty {
            obj = [:]
        } else {
            guard let o = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else { return nil }
            obj = o
        }
        let chosen: Tool
        switch obj["tool"] {
        case nil where tools.count == 1: chosen = tools[0]
        case let name as String:
            guard let t = tools.first(where: { $0.name == name }) else { return nil }
            chosen = t
        default: return nil
        }
        guard let args = obj["args"] else { return (chosen, []) }
        guard let list = args as? [String] else { return nil }
        return (chosen, list.count == 1 ? ShellWords.split(list[0]) ?? list : list)
    }
}

public struct HostAppError: LocalizedError, Equatable {
    public let reason: String
    public init(_ reason: String) { self.reason = reason }
    public var errorDescription: String? { reason }
}
