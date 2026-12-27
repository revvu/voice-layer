// Generates 20 tokens from a small GGUF in-process and prints tokens per second as one JSON line.
//   inapp-llama <model.gguf> [n_tokens]
import Foundation
import llama

let path = CommandLine.arguments[1]
let nGen = CommandLine.arguments.count > 2 ? Int(CommandLine.arguments[2])! : 20
llama_backend_init()
var mp = llama_model_default_params()
mp.n_gpu_layers = 99
let t0 = Date()
guard let model = llama_model_load_from_file(path, mp) else { print("{\"error\":\"model load failed\"}"); exit(1) }
var cp = llama_context_default_params()
cp.n_ctx = 2048
let ctx = llama_init_from_model(model, cp)!
let loadS = Date().timeIntervalSince(t0)
let vocab = llama_model_get_vocab(model)!
let prompt = "<|start_header_id|>user<|end_header_id|>\n\nHey, good morning! How's it going?<|eot_id|><|start_header_id|>assistant<|end_header_id|>\n\n"
var tokens = [llama_token](repeating: 0, count: 512)
let n = llama_tokenize(vocab, prompt, Int32(prompt.utf8.count), &tokens, 512, true, true)
tokens = Array(tokens[0..<Int(n)])
let sampler = llama_sampler_chain_init(llama_sampler_chain_default_params())!
llama_sampler_chain_add(sampler, llama_sampler_init_greedy())
let start = Date()
var firstTokenS = 0.0
var text = ""
var batch = llama_batch_get_one(&tokens, Int32(tokens.count))
var generated = 0
var tok: llama_token = 0
while generated < nGen {
    guard llama_decode(ctx, batch) == 0 else { print("{\"error\":\"decode failed\"}"); exit(1) }
    tok = llama_sampler_sample(sampler, ctx, -1)
    if generated == 0 { firstTokenS = Date().timeIntervalSince(start) }
    generated += 1
    if llama_vocab_is_eog(vocab, tok) { break }
    var buf = [CChar](repeating: 0, count: 64)
    let len = llama_token_to_piece(vocab, tok, &buf, 64, 0, false)
    text += String(decoding: buf[0..<Int(len)].map { UInt8(bitPattern: $0) }, as: UTF8.self)
    batch = llama_batch_get_one(&tok, 1)
}
let total = Date().timeIntervalSince(start)
let tps = Double(generated - 1) / (total - firstTokenS)
let row: [String: Any] = ["runtime": "in-process llama.cpp b12818 xcframework", "model": (path as NSString).lastPathComponent,
                          "load_s": loadS, "ttft_s": firstTokenS, "tokens": generated, "tokens_per_s": tps, "text": text]
print(String(data: try! JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]), encoding: .utf8)!)
// Free in order: leaving the Metal device to static destructors aborts at exit (ggml_metal_device_free).
llama_sampler_free(sampler)
llama_free(ctx)
llama_model_free(model)
llama_backend_free()
