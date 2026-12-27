# One model server, several conversations

Can one local model server hold several conversations at once, as per-app instances need, without a copy of the model each?

**Answer: yes.** Two conversations alive at once added 0.066 GB to the 3.03 GB the server holds after loading the model (2.2%, against a bar of 10%), and a turn that followed the other conversation started its reply in 0.062 s, the same as a turn that followed its own (bar: 0.5 s).

Every figure below is recomputed from `raw/` by `uv run python shared-server/run.py --summary`.

## What the server's code says

mlx-lm 0.32.2, the version `uv.lock` pins, read in the installed package (`mlx_lm/server.py`, `mlx_lm/models/cache.py`):

- The server is a `ThreadingHTTPServer` with one `ModelProvider`, which loads one model at start (`load_default`) and answers every request from it.
  Each request carries its conversation's whole history, so nothing about a conversation lives in the server except a cache.
- That cache is `LRUPromptCache`: the server keeps the model's working memory (its KV cache) for recent prompts so a continued conversation need not be reread.
  `--prompt-cache-size` (default 10) counts cache entries, not conversations: one request can insert up to three (a system, a user and an assistant segment, `server.py` around lines 690-750 and 960-1010), so fewer than 10 conversations may stay cached.
- Gemma 4's sliding-window layers use a `RotatingKVCache` with a 512-token window (`gemma4_text.py` around 685; the model's `config.json` says `"sliding_window": 512`).
  Such a cache can be trimmed only while it holds fewer tokens than its window (`is_trimmable`, `cache.py` around line 544), which limits reuse of long histories.
- When a model is batchable (no draft model, and every cache layer can merge; true for Gemma 4 E2B), requests arriving at the same moment go through `BatchGenerator` (`--decode-concurrency` 32, `--prompt-concurrency` 8).
  Not measured here: Voice runs one turn at a time across all apps.

## The runs

- Machine: MacBookPro18,3 (M1 Pro), 17.2 GB (16 GiB).
  One other model server was listening during the runs: the leftover mlx_lm.server on port 8080 (pid 52654), left untouched, which adds some noise.
- Model: `mlx-community/gemma-4-e2b-it-4bit`, Voice's default (`models.json`), loaded offline (`HF_HUB_OFFLINE=1`).
- Client: voicebench with `--conversations sequential|interleaved`, playing `prompts.json`'s two four-turn conversations, each with its own history.
  Run 1 plays them one after another; run 2 round robin by turn, so every turn after the first follows the other conversation.
- 3 repeats of each run, each on a fresh server on a free port.
  The server is started with the experiments' own Python (`python -m mlx_lm.server`), so the measured pid is the server itself, not `uv`.
- Memory: the server's physical footprint (`footprint`), which counts the model held in GPU memory; `ps` resident size is recorded beside it in `raw/memory.jsonl`.
  Sampled once the footprint stops growing after start, and after every reply.
- Request settings are voicebench's, for comparison with the earlier benches: streaming, `enable_thinking: false`, temperature 0.7, max_tokens 120.
  Voice itself sends max_tokens 300 and no temperature (`app/Sources/VoiceCore/OpenAIStyleClient.swift`), which changes how long a reply runs, not the time to its first token.

## Memory

Footprint after load: median 3.028 GB over 6 runs (3.023 to 3.035).

| Run | Order | Repeat | After load (GB) | After last reply (GB) | Growth (GB) |
|---|---|---|---|---|---|
| 1 | sequential | 1 | 3.030 | 3.090 | +0.060 |
| 1 | sequential | 2 | 3.033 | 3.097 | +0.063 |
| 1 | sequential | 3 | 3.026 | 3.089 | +0.063 |
| 2 | interleaved | 1 | 3.023 | 3.089 | +0.066 |
| 2 | interleaved | 2 | 3.024 | 3.090 | +0.066 |
| 2 | interleaved | 3 | 3.035 | 3.100 | +0.066 |

Median growth: run 1 (one conversation at a time) +0.063 GB, 2.1% of the loaded size; run 2 (two alive at once) +0.066 GB, 2.2%.
The peak equals the final sample in every run: the growth comes with the first reply, byte for byte flat after it, in both orders.
So the second conversation's working memory fits inside what the server set aside for the first; it is too small to see at this length.

## Switching

Time to the first token on turns 2 to 4 of each conversation, 18 replies per run.
In run 1 each of those turns follows the same conversation's turn; in run 2 each follows the other conversation's.
Turn 1 starts a new conversation in both runs (and the very first request of a server is the cold one), so it is left out.

| Order | Median first token (s) | Min | Max |
|---|---|---|---|
| sequential (after its own turn) | 0.062 | 0.061 | 0.112 |
| interleaved (after the other's turn) | 0.062 | 0.061 | 0.063 |

By turn, median of 6: sequential 0.169, 0.064, 0.062, 0.062 s; interleaved 0.152, 0.061, 0.062, 0.063 s.

## What it does not cover

- Two conversations with short histories (four turns, replies of at most 120 tokens) stay inside the prompt cache.
  With many apps alive, older conversations fall out of it, and the next turn of one rereads its history; for histories this short that costs about what a first turn does here (0.15 to 0.17 s), still far under the 0.5 s bar, but it was not measured.
- Two requests at the same moment (batching), other runtimes, and other models.
