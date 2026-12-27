// voicebench: times one model over the fixed turn set.
//
//   voicebench openai --base-url http://127.0.0.1:8080/v1 --model <id> --runtime mlx \
//       --runtime-version 0.32.2 --quant 4bit --runs 3 --out ../raw/mlx-<name>.jsonl [--only s01-greeting]
//   voicebench apple --runs 3 --out ../raw/apple-foundation.jsonl [--only s01-greeting]
//   voicebench openai ... --conversations sequential|interleaved
//
// --conversations skips the single turns and plays only the conversations, one after another
// (sequential) or round robin by turn (interleaved: c01 turn 1, c02 turn 1, c01 turn 2, ...),
// each keeping its own history; every row then records that order.
//
// Per reply it records time to first token, to the end of the first full sentence
// (NLTokenizer, unit .sentence, the splitter level 1 uses), total time, reply tokens and
// decode rate. The first request of a process is marked "cold"; the rest are "warm".
// The voice's start time is added later by analyze.py, from raw/voice-start.jsonl.

import Foundation
import FoundationModels
import NaturalLanguage

// MARK: - Arguments

var args = Array(CommandLine.arguments.dropFirst())
guard let mode = args.first else {
    FileHandle.standardError.write("usage: voicebench openai|apple [options]\n".data(using: .utf8)!)
    exit(2)
}
args.removeFirst()
func opt(_ name: String, _ def: String? = nil) -> String? {
    if let i = args.firstIndex(of: "--" + name), i + 1 < args.count { return args[i + 1] }
    return def
}
let here = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
let experiments = URL(fileURLWithPath: opt("experiments", ".")!, relativeTo: here).standardized
let runs = Int(opt("runs", "3")!)!
let only = opt("only")
let outPath = opt("out")!
let order = opt("conversations")
if let order, order != "sequential", order != "interleaved" {
    FileHandle.standardError.write("--conversations takes sequential or interleaved\n".data(using: .utf8)!)
    exit(2)
}
let temperature = 0.7
let maxTokens = 120

// MARK: - Inputs

struct Turn: Decodable { let id: String; let text: String; let memory: Bool? }
struct Single: Decodable { let id: String; let kind: String; let text: String }
struct Conversation: Decodable { let id: String; let turns: [Turn] }
struct Prompts: Decodable { let single: [Single]; let conversations: [Conversation] }

let prompts = try JSONDecoder().decode(
    Prompts.self, from: Data(contentsOf: experiments.appendingPathComponent("prompts.json")))
let systemPrompt = try String(
    contentsOf: experiments.appendingPathComponent("system-prompt.txt"), encoding: .utf8
).trimmingCharacters(in: .whitespacesAndNewlines)

// MARK: - Timing

struct Timing {
    var ttft: Double?
    var firstSentence: Double?
    var total: Double = 0
    var tokens: Int = 0
    var text: String = ""
}

/// The time the first sentence is complete: the first moment the streamed text holds a
/// second sentence, or the end of the stream if it never does.
final class SentenceWatch {
    let start: Date
    var firstSentence: Double?
    let tokenizer = NLTokenizer(unit: .sentence)
    init(start: Date) { self.start = start }
    func update(_ text: String) {
        guard firstSentence == nil else { return }
        tokenizer.string = text
        var count = 0
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            if !text[range].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { count += 1 }
            return count < 2
        }
        if count >= 2 { firstSentence = Date().timeIntervalSince(start) }
    }
}

// MARK: - OpenAI-compatible streaming client

struct Message: Codable { let role: String; let content: String }

func streamOpenAI(baseURL: String, model: String, messages: [Message], key: String?) async throws -> Timing {
    var req = URLRequest(url: URL(string: baseURL + "/chat/completions")!)
    req.httpMethod = "POST"
    req.timeoutInterval = 300
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    if let key { req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
    let body: [String: Any] = [
        "model": model,
        "messages": messages.map { ["role": $0.role, "content": $0.content] },
        "stream": true,
        "stream_options": ["include_usage": true],
        "temperature": temperature,
        "max_tokens": maxTokens,
        // Thinking off: the wait matters more than reasoning.
        "chat_template_kwargs": ["enable_thinking": false],
    ]
    req.httpBody = try JSONSerialization.data(withJSONObject: body)
    let start = Date()
    let watch = SentenceWatch(start: start)
    var t = Timing()
    var chunks = 0
    var usageTokens: Int?
    let (bytes, response) = try await URLSession.shared.bytes(for: req)
    guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
        throw NSError(domain: "voicebench", code: (response as? HTTPURLResponse)?.statusCode ?? -1)
    }
    for try await line in bytes.lines {
        guard line.hasPrefix("data: ") else { continue }
        let payload = line.dropFirst(6)
        if payload == "[DONE]" { break }
        guard let obj = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any] else { continue }
        if let usage = obj["usage"] as? [String: Any], let n = usage["completion_tokens"] as? Int { usageTokens = n }
        guard let choices = obj["choices"] as? [[String: Any]], let first = choices.first,
              let delta = first["delta"] as? [String: Any],
              let content = delta["content"] as? String, !content.isEmpty else { continue }
        if t.ttft == nil { t.ttft = Date().timeIntervalSince(start) }
        chunks += 1
        t.text += content
        watch.update(t.text)
    }
    t.total = Date().timeIntervalSince(start)
    t.tokens = usageTokens ?? chunks
    t.firstSentence = watch.firstSentence ?? t.total
    return t
}

// MARK: - Apple Foundation Models

func streamApple(session: LanguageModelSession, prompt: String) async throws -> Timing {
    let start = Date()
    let watch = SentenceWatch(start: start)
    var t = Timing()
    let options = GenerationOptions(temperature: temperature, maximumResponseTokens: maxTokens)
    let stream = session.streamResponse(to: prompt, options: options)
    for try await snapshot in stream {
        let text = snapshot.content
        if t.ttft == nil, !text.isEmpty { t.ttft = Date().timeIntervalSince(start) }
        t.text = text
        watch.update(text)
    }
    t.total = Date().timeIntervalSince(start)
    t.firstSentence = watch.firstSentence ?? t.total
    // Reply tokens counted with the model's own tokenizer.
    t.tokens = (try? await SystemLanguageModel.default.tokenCount(for: Prompt(t.text))) ?? 0
    return t
}

// MARK: - Output

let out: FileHandle = {
    let url = URL(fileURLWithPath: outPath, relativeTo: here)
    if !FileManager.default.fileExists(atPath: url.path) {
        FileManager.default.createFile(atPath: url.path, contents: nil)
    }
    let h = try! FileHandle(forWritingTo: url)
    h.seekToEndOfFile()
    return h
}()

let runtime = mode == "apple" ? "apple" : opt("runtime", "openai")!
let runtimeVersion = mode == "apple" ? ProcessInfo.processInfo.operatingSystemVersionString : opt("runtime-version", "")!
let modelID = mode == "apple" ? "apple-foundation" : opt("model")!
let quant = mode == "apple" ? "apple-on-device" : opt("quant", "4bit")!
let date = ISO8601DateFormatter().string(from: Date())
var firstRequest = true

func record(promptID: String, convID: String?, turn: Int?, run: Int, t: Timing) {
    let phase = firstRequest ? "cold" : "warm"
    firstRequest = false
    let decode: Double? = {
        guard let ttft = t.ttft, t.tokens > 1, t.total > ttft else { return nil }
        return Double(t.tokens - 1) / (t.total - ttft)
    }()
    var row: [String: Any] = [
        "prompt_id": promptID, "run": run, "phase": phase, "reply": t.text,
        "ttft_s": t.ttft as Any, "first_sentence_s": t.firstSentence as Any, "total_s": t.total,
        "reply_tokens": t.tokens, "tokens_per_s": decode as Any,
        "runtime": runtime, "runtime_version": runtimeVersion, "model": modelID, "quant": quant,
        "temperature": temperature, "max_tokens": maxTokens, "date": date,
    ]
    if let convID { row["conversation_id"] = convID; row["turn"] = turn! }
    if let order { row["order"] = order }
    let data = try! JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])
    out.write(data + Data("\n".utf8))
    let fs = t.firstSentence.map { String(format: "%.2f", $0) } ?? "-"
    print("\(phase) run\(run) \(promptID): first sentence \(fs) s, \(t.tokens) tok, \(String(format: "%.2f", t.total)) s")
}

// MARK: - Main

if mode == "apple" {
    let model = SystemLanguageModel.default
    guard case .available = model.availability else {
        print("Apple Foundation Models unavailable: \(model.availability)")
        exit(3)
    }
}

/// One conversation in play: its own history (OpenAI-compatible) or session (Apple).
final class Live {
    let conversation: Conversation
    var history: [Message]
    let session: LanguageModelSession?
    init(_ c: Conversation, system: String, apple: Bool) {
        conversation = c
        history = [Message(role: "system", content: system)]
        session = apple ? LanguageModelSession(instructions: system) : nil
    }
}

func play(_ live: Live, turnIndex i: Int, run: Int) async throws {
    let turn = live.conversation.turns[i]
    let t: Timing
    if let session = live.session {
        t = try await streamApple(session: session, prompt: turn.text)
    } else {
        live.history.append(Message(role: "user", content: turn.text))
        t = try await streamOpenAI(baseURL: opt("base-url")!, model: modelID, messages: live.history,
                                   key: opt("key-env").flatMap { ProcessInfo.processInfo.environment[$0] })
        live.history.append(Message(role: "assistant", content: t.text))
    }
    record(promptID: turn.id, convID: live.conversation.id, turn: i + 1, run: run, t: t)
}

for run in 1...runs {
    if order == nil {
        for s in prompts.single where only == nil || only == s.id {
            let t: Timing
            if mode == "apple" {
                let session = LanguageModelSession(instructions: systemPrompt)
                t = try await streamApple(session: session, prompt: s.text)
            } else {
                t = try await streamOpenAI(baseURL: opt("base-url")!, model: modelID,
                                           messages: [Message(role: "system", content: systemPrompt),
                                                      Message(role: "user", content: s.text)],
                                           key: opt("key-env").flatMap { ProcessInfo.processInfo.environment[$0] })
            }
            record(promptID: s.id, convID: nil, turn: nil, run: run, t: t)
        }
        if only != nil { continue }
    }
    let lives = prompts.conversations.map { Live($0, system: systemPrompt, apple: mode == "apple") }
    if order == "interleaved" {
        let longest = lives.map { $0.conversation.turns.count }.max() ?? 0
        for i in 0..<longest {
            for live in lives where i < live.conversation.turns.count {
                try await play(live, turnIndex: i, run: run)
            }
        }
    } else {
        for live in lives {
            for i in live.conversation.turns.indices { try await play(live, turnIndex: i, run: run) }
        }
    }
}
try out.close()
