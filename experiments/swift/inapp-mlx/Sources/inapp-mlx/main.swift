// Generates 20 tokens from Llama 3.2 1B (MLX 4-bit) in-process and prints tokens per second as one JSON line.
import Foundation
import HuggingFace
import MLXHuggingFace
import MLXLLM
import MLXLMCommon
import Tokenizers

let t0 = Date()
let model = try await #huggingFaceLoadModelContainer(
    configuration: ModelConfiguration(id: "mlx-community/Llama-3.2-1B-Instruct-4bit"))
let loadS = Date().timeIntervalSince(t0)
let session = ChatSession(model, generateParameters: GenerateParameters(maxTokens: 20, temperature: 0))
let start = Date()
var first = 0.0
var pieces = 0
var text = ""
for try await piece in session.streamResponse(to: "Hey, good morning! How's it going?") {
    if pieces == 0 { first = Date().timeIntervalSince(start) }
    pieces += 1
    text += piece
}
let total = Date().timeIntervalSince(start)
let row: [String: Any] = ["runtime": "in-process mlx-swift-lm 3.33.0", "model": "mlx-community/Llama-3.2-1B-Instruct-4bit",
                          "load_s": loadS, "ttft_s": first, "pieces": pieces, "tokens_per_s": Double(pieces - 1) / (total - first), "text": text]
print(String(data: try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]), encoding: .utf8)!)
