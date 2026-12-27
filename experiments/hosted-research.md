# Hosted LLM options for Voice: free or about $1/month

Researched 2026-11-27 from public pages only; no account was created and no keyed API was called.
Every figure below is **researched, not measured**.
"unknown" means no source could be found; nothing is guessed.

## Usage assumption and arithmetic

30 minutes of talk a day, one exchange every 20 s: 90 exchanges/day, 2,700/month.
Each request: system prompt ~70 tokens + history ~600 tokens = 670 input tokens; reply ~60 output tokens.

- Input: 2,700 × 670 = **1.809M tokens/month** (the brief's "~1.6M" is 2,700 × 600 and leaves out the system prompt).
- Output: 2,700 × 60 = **0.162M tokens/month**.
- Per day: 90 requests, ~60.3K input + 5.4K output = ~65.7K tokens.
- Peak per minute: 3 requests, ~2.2K tokens.
- Cost = in-price × 1.809 + out-price × 0.162.

Reasoning models (gpt-oss, Qwen 3.8, Gemma 4, Gemini 3.x Flash-Lite, Nemotron, LFM3) bill hidden reasoning tokens as output.
Each extra 100 reasoning tokens per turn adds 0.27M output tokens/month; that overhead is shown as "+R" where it matters.
Prompt caching (offered by Groq, Cerebras, Gemini) would cut the input cost further; it is not counted here.

## How to read the speed columns

Speed and TTFT come from Artificial Analysis (AA) provider pages, parsed from the data embedded in each page.
AA averages each endpoint over the past 5 days; the only explicit date on the pages is "updated Nov 26, 2026".
Three TTFT figures are given where they exist:

- **1k**: AA's 1K-input-token workload, the closest to our ~670-token request.
- **multi-turn**: AA's multi-turn workload.
- **first answer**: time to the first *answer* token, including reasoning, at AA's default reasoning setting (gpt-oss is benchmarked at "High"; Gemini 3.5 Flash-Lite at "minimal").
  For reasoning models this is the number that matters for speaking the first sentence, unless reasoning is turned down.

## Table

| Provider | Model id / slug | Base URL (OpenAI-compatible) | Price in / out per 1M | Free-tier limits | Published speed + TTFT (source, date) | Est. $/month | Free tier covers it? |
|---|---|---|---|---|---|---|---|
| OpenRouter (free) | `google/gemma-4-26b-a4b-it:free` (MoE, 3.8B active; reasoning optional) | `https://openrouter.ai/api/v1` | $0 / $0 | 20 RPM; 50 req/day if < 10 credits ever bought, 1,000/day if ≥ 10 | Free route is served by Google AI Studio. AA, Google AI Studio endpoint: 142 tok/s and TTFT 0.38 s (1k); first answer 29.3 s with reasoning on (AA, read 2026-11-27) | $0 | Only after a one-time ≥ $10 credit purchase: 90/day > 50/day; 1,000/day covers it. 3/min < 20 RPM. |
| OpenRouter (free) | `nvidia/nemotron-3.5-lightning:free` (MoE, 3B active) | same | $0 / $0 | same as above | Free route is served by Nvidia, not measured by AA. Other hosts on AA: 255–614 tok/s, TTFT 0.14–0.58 s (1k), first answer 6–19 s (reasoning) (AA, read 2026-11-27) | $0 | Same rule as above. |
| OpenRouter (free) | `liquid/lfm-3-1.7b:free` (1.7B, "reasons before it answers"; listing says prompts and outputs may be retained) | same | $0 / $0 | same as above | unknown (no AA page found) | $0 | Same rule as above. |
| OpenRouter (free, larger) | `google/gemma-4-31b-it:free`, `nvidia/nemotron-3.5-super-vl:free`, `nvidia/nemotron-3-nano-omni-30b-a3b-reasoning:free` | same | $0 / $0 | same as above | Gemma 4 31B on Google AI Studio: 36 tok/s, TTFT 0.91 s (1k), first answer 33 s (AA, read 2026-11-27); others unknown | $0 | Same rule; too slow or heavy for 2 s. |
| OpenRouter (paid) | `mistralai/mistral-nemo` (12B, no reasoning) | same | $0.029 / $0.03 (cheapest host $0.0166 / $0.0216, Io Net) | n/a (paid) | unknown (no AA page found) | 0.029×1.809 + 0.03×0.162 = **$0.06** | n/a |
| OpenRouter (paid) | `qwen/qwen3.7-flash` (served by Alibaba only) | same | $0.03 / $0.13 | n/a | unknown (no AA page found) | 0.03×1.809 + 0.13×0.162 = **$0.08** (+R) | n/a |
| OpenRouter (paid) | `meta-llama/llama-3.1-8b-instruct` (no reasoning; hosts include Groq at $0.05/$0.08, DeepInfra $0.02/$0.04) | same | $0.05 / $0.08 | n/a | AA: Groq 632 tok/s, TTFT 0.20 s (1k); Novita 150 tok/s, TTFT 0.18 s (1k) (AA, read 2026-11-27) | 0.05×1.809 + 0.08×0.162 = **$0.10** | n/a |
| OpenRouter (paid) | `google/gemma-3-4b-it` (no reasoning) | same | $0.05 / $0.10 | n/a | unknown | 0.05×1.809 + 0.10×0.162 = **$0.11** | n/a |
| OpenRouter (paid) | `liquid/lfm-3-1.7b` | same | $0.08 / $0.20 | n/a | unknown | 0.08×1.809 + 0.20×0.162 = **$0.18** (+R) | n/a |
| Groq (free plan) | `openai/gpt-oss-20b` (reasoning; set `reasoning_effort` low) | `https://api.groq.com/openai/v1` | $0.075 / $0.30 | 30 RPM, 1K RPD, 8K TPM, 200K TPD | Groq: 1,000 tok/s (Groq models page). AA: 883 tok/s, TTFT 0.18 s (1k), 0.29 s multi-turn; first answer 7.7 s at High reasoning (AA, read 2026-11-27) | 0.075×1.809 + 0.30×0.162 = **$0.18** (+R ≈ $0.08 per 100 reasoning tok/turn) | **Yes**: 90/day < 1K RPD; ~66K tok/day < 200K TPD; ~2.2K tok/min < 8K TPM. |
| Groq (free plan) | `openai/gpt-oss-120b` | same | $0.15 / $0.60 | 30 RPM, 1K RPD, 8K TPM, 200K TPD | Groq: 500 tok/s. AA: 461 tok/s, TTFT 0.20 s (1k); first answer 4.4 s at High (AA, read 2026-11-27) | 0.15×1.809 + 0.60×0.162 = **$0.37** (+R) | **Yes**, same arithmetic. |
| Groq (free plan, preview) | `qwen/qwen3.8-27b` | same | $0.80 / $4.00 | 30 RPM, 1K RPD, 8K TPM, 200K TPD | Groq: 450 tok/s. AA: Groq not listed for this model (read 2026-11-27) | 0.80×1.809 + 4.00×0.162 = **$2.10** (+R) | **Yes** on limits; paid price is over budget. |
| Groq | `llama-3.1-8b-instant` | same | "Contact Sales" on Groq's models page (marked Enterprise); Groq's endpoint on OpenRouter charges $0.05 / $0.08 | Not in Groq's free-plan rate-limit table: **unknown / appears not available on free plan** | Groq: 560 tok/s. AA (Groq): 632 tok/s, TTFT 0.20 s (1k), 0.37 s multi-turn (AA, read 2026-11-27) | Via OpenRouter→Groq: **$0.10** | Not on Groq free plan; reachable via OpenRouter paid. |
| Cerebras (free trial) | `gpt-oss-120b` | `https://api.cerebras.ai/v1` | $0.35 / $0.75 (AA and OpenRouter's Cerebras endpoint; Cerebras pricing page did not render) | No permanent free tier. $5 trial credit, expires 30 days after grant, needs a payment method. Trial: 5 RPM, 30K uncached TPM, 90K total TPM, 1M TPH, 1M TPD | Cerebras: ~3,000 tok/s (models page). AA: 1,817 tok/s, TTFT 0.25 s (1k); first answer 1.80 s at High (AA, read 2026-11-27) | 0.35×1.809 + 0.75×0.162 = **$0.76** (+R) | First month only (5 RPM ≥ 3/min; $5 > $0.76); then paid. |
| Cerebras (free trial) | `qwen-3.8-27b` | same | $0.99 / $1.49 (third-party trackers; not confirmed on a Cerebras page) | Same $5 / 30-day trial. Trial: 300 RPM, 150K uncached TPM, 750K total TPM (temporarily raised), no hourly/daily caps | Cerebras: ~1,850 tok/s (models page). AA: Cerebras not listed for this model (read 2026-11-27) | 0.99×1.809 + 1.49×0.162 = **$2.03** (+R) | First month only; paid price is over budget. |
| Google Gemini | `gemini-2.5-flash-lite` (thinking off by default; `reasoning_effort: "none"` works on 2.5 models) | `https://generativelanguage.googleapis.com/v1beta/openai/` | $0.10 / $0.40 | "Free of charge" on free tier; RPM/RPD **unknown** (Google's rate-limits page now says to view them in AI Studio) | AA (AI Studio): 319 tok/s, TTFT 12.2 s (1k), 20.4 s headline (AA, read 2026-11-27; these TTFTs look anomalous) | 0.10×1.809 + 0.40×0.162 = **$0.25** | unknown (limits not published). No shutdown date announced. |
| Google Gemini | `gemini-3.1-flash-lite` (reasoning cannot be turned off on Gemini 3) | same | $0.25 / $1.50 | Free of charge; RPM/RPD **unknown** | AA: 346 tok/s, TTFT 3.85 s (1k), 2.54 s multi-turn (AA, read 2026-11-27) | 0.25×1.809 + 1.50×0.162 = **$0.70** (+R ≈ $0.41 per 100 reasoning tok/turn) | unknown. Shutdown earliest 2027-05-07. |
| Google Gemini | `gemini-3.5-flash-lite` (current Flash-Lite, released 2026-07-21; reasoning, default "minimal") | same | $0.30 / $2.50 | Free of charge; official RPM/RPD **unknown**; one third-party guide says 10 RPM, 250K TPM, 500 RPD (unverified) | AA: 363 tok/s, TTFT 5.68 s (1k), 1.18 s multi-turn, 4.67 s headline (AA, read 2026-11-27) | 0.30×1.809 + 2.50×0.162 = **$0.95** (+R ≈ $0.68 per 100 reasoning tok/turn) | Likely yes if the third-party 10 RPM / 500 RPD holds (90/day, 3/min); officially unknown. |

## What this suggests (researched, not measured)

- Only Groq's free plan is a documented, permanent free tier that covers this usage on its own: `openai/gpt-oss-20b` at 30 RPM / 1K RPD / 200K TPD, with AA's 1k-workload TTFT of 0.18 s.
  It is a reasoning model; the 2 s target depends on a low `reasoning_effort`, which AA did not measure.
- OpenRouter `:free` covers it only after a one-time purchase of at least 10 credits (raises 50/day to 1,000/day); free models change often and some retain prompts.
- The cheapest paid non-reasoning small models cost about $0.06–$0.11/month (Mistral Nemo, Llama 3.1 8B, Gemma 3 4B via OpenRouter); Llama 3.1 8B on Groq's hardware via OpenRouter has AA TTFT 0.20 s.
- Gemini Flash-Lite 3.x shows AA TTFTs of 1.2–5.7 s with reasoning on, which misses the 2 s target at default settings; 2.5 Flash-Lite is cheapest but AA's TTFT readings for it look anomalous.
- Cerebras is the fastest (AA: 1,817 tok/s, first answer 1.80 s even at High reasoning on gpt-oss-120b) but has no lasting free tier; at $0.76/month gpt-oss-120b stays inside the budget.

## Sources (all read 2026-11-27; page dates given where shown)

- OpenRouter models API (slugs, prices, free list): https://openrouter.ai/api/v1/models — undated (live data); `created` timestamps in the data.
- OpenRouter per-model endpoints (host prices, e.g. Groq for Llama 3.1 8B, Cerebras for gpt-oss-120b): https://openrouter.ai/api/v1/models/{slug}/endpoints — undated (live data).
- OpenRouter rate limits (20 RPM; 50 vs 1,000 per day; 10-credit threshold): https://openrouter.ai/docs/api-reference/limits — undated.
- OpenRouter FAQ (free models, 10-credit threshold): https://openrouter.ai/docs/faq — undated.
- OpenRouter quickstart (base URL `https://openrouter.ai/api/v1`): https://openrouter.ai/docs/quickstart — undated.
- Groq rate limits (free-plan table, default tab "Free Plan Limits"): https://console.groq.com/docs/rate-limits — undated. Note: the page's prose calls the table "base limits for the Developer plan", but the models page lists Developer limits as 1K RPM / 250K TPM, so the 30 RPM table is the free plan.
- Groq models (ids, speed, price, Developer-plan limits, Llama 3.1 8B "Contact Sales"/Enterprise): https://console.groq.com/docs/models — undated.
- Groq OpenAI compatibility (base URL): https://console.groq.com/docs/openai — undated.
- Cerebras rate limits and free-trial FAQ ($5, 30 days, no permanent free tier): https://inference-docs.cerebras.ai/support/rate-limits — undated.
- Cerebras models overview (ids, ~3,000 and ~1,850 tok/s): https://inference-docs.cerebras.ai/models/overview — undated.
- Cerebras pricing page (trial terms; per-token table did not render): https://www.cerebras.ai/pricing — undated.
- Cerebras OpenAI compatibility (base URL): https://inference-docs.cerebras.ai/resources/openai — undated.
- Cerebras Qwen 3.8 27B price, third-party: https://alphasignal.ai/news/cerebras-runs-alibaba-s-qwen-3-8-27b-at-1-850-tokens-per-second (undated in search result) and https://markaicode.com/pricing/cerebras-pricing/ (title says November 2026; reportedly checked 2026-11-16).
- Gemini pricing (ids, free-of-charge status, paid prices): https://aistudio.google.com/docs/pricing (redirect from https://ai.google.dev/gemini-api/docs/pricing) — undated.
- Gemini rate limits (says limits are viewed in AI Studio; no free-tier numbers for Flash-Lite): https://aistudio.google.com/docs/rate-limits (redirect from https://ai.google.dev/gemini-api/docs/rate-limits) — undated.
- Gemini deprecations (release and shutdown dates): https://aistudio.google.com/docs/deprecations — undated.
- Gemini OpenAI compatibility (base URL, `reasoning_effort`): https://aistudio.google.com/docs/openai — undated.
- Gemini 3.5 Flash-Lite free tier 10 RPM / 500 RPD, third-party and unverified: https://www.scriptbyai.com/gemini-api-free-tier-limits/ — seen only in a search snippet; page did not load; date unknown.
- Artificial Analysis provider pages (speed, TTFT; metrics averaged over past 5 days, "updated Nov 26, 2026"):
  - https://artificialanalysis.ai/models/gpt-oss-20b/providers
  - https://artificialanalysis.ai/models/gpt-oss-120b/providers
  - https://artificialanalysis.ai/models/qwen3-8-27b/providers
  - https://artificialanalysis.ai/models/llama-3-1-instruct-8b/providers
  - https://artificialanalysis.ai/models/gemma-4-26b-a4b/providers
  - https://artificialanalysis.ai/models/gemma-4-31b/providers
  - https://artificialanalysis.ai/models/nemotron-3-5-lightning/providers
  - https://artificialanalysis.ai/models/gemini-3-5-flash-lite/providers
  - https://artificialanalysis.ai/models/gemini-3-1-flash-lite/providers
  - https://artificialanalysis.ai/models/gemini-2-5-flash-lite/providers
- No AA page found for Mistral Nemo, Qwen 3.7 Flash, Gemma 3 4B or LFM3 1.7B.
