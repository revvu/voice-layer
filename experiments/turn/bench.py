"""The bench: every option over his padded clips, one numbers-only line per option per clip in raw/.

Run from experiments/turn after common.py has made the padded copies and label.py has written labels.json:
  uv run python bench.py [detectors] [smartturn] [kws]   the detectors, Smart Turn on each pair in PAIRS, the keyword
                                                         spotter (default all three)
Writes raw/detectors.jsonl, raw/smart-turn.jsonl and raw/kws.jsonl; report.py turns raw/ into RESULTS.md.
`smartturn` alone recomputes the two base detectors' frames in memory and leaves raw/detectors.jsonl as it is.
Each option runs at its documented defaults, then at most one setting tuned on these same clips (marked tuned).
Why no library covers it: no benchmark runs these packages over one person's clips through one end rule; the loop is
thin glue, and the Smart Turn loop is written out because Pipecat's analyzer needs Pipecat's pipeline around it.
"""

from __future__ import annotations

import json
import time
from pathlib import Path

import numpy as np

import common
import detectors as D
import endrule
from score import Seg, held_open, score_clip, summarise

RAW = common.HERE / "raw"
SR = 16000
GRIDS = {
    "level": [-60, -57, -54, -51, -48, -45, -42],
    "silero": [round(t, 1) for t in np.arange(0.1, 0.91, 0.1)],
    "silero-256ms": [round(t, 1) for t in np.arange(0.1, 0.91, 0.1)],
    "ten": [round(t, 1) for t in np.arange(0.1, 0.91, 0.1)],
}


def clips():
    for mic in common.MICS:
        for cid in common.ORDER:
            x, sr = common.read(common.padded_path(mic, cid))
            yield mic, cid, common.at16k(x, sr)
        x, sr = common.read(common.loop_path(mic))
        yield mic, "b03-loop30", common.at16k(x, sr)


def to_segs(segments) -> list[Seg]:
    return [Seg(s.start, s.end_silence, s.end) for s in segments]


def voiced(scores, th, name):
    return ((s > th if name == "level" else s >= th, a, b) for s, a, b in scores)


def evaluate(name, th, scored, labels):
    """scored: {(mic, id): frames}. Returns per-clip lines and the tuning objective."""
    lines, errors, delays = [], 0, []
    for (mic, cid), frames in scored.items():
        segs = to_segs(endrule.segments(voiced(frames, th, name)))
        line = {"mic": mic, "id": cid, "segments": [[round(s.start, 3), s.end_voice and round(s.end_voice, 3),
                                                     s.end and round(s.end, 3)] for s in segs]}
        if cid == "b03-loop30":
            line["held_open_s"] = held_open(segs, common.LOOP_S)
            line["never_ended"] = any(s.end is None for s in segs)
            errors += len(segs)
        elif labels[(mic, cid)].get("fixed"):  # his speech is there but could not be located: not scored
            line["unscored"] = True
        else:
            c = score_clip(labels[(mic, cid)], segs)
            line.update(c.__dict__)
            errors += (c.found is False) + c.false_turns + c.early_cuts + c.never_ended
            if c.end_delay is not None:
                delays.append(c.end_delay)
        lines.append(line)
    return lines, (errors, float(np.median(delays)) if delays else 99.0)


def run_detectors(labels):
    RAW.mkdir(exist_ok=True)
    data = list(clips())
    audio_s = sum(len(x) for _, _, x in data) / SR
    rows, best = [], None
    for name, (fn, default) in D.DETECTORS.items():
        t0 = time.perf_counter()
        try:
            scored = {(mic, cid): fn(x) for mic, cid, x in data}
        except Exception as e:  # one attempt each: a failure is a row with the error
            rows.append({"option": name, "error": f"{type(e).__name__}: {e}"[:400]})
            print(name, "error", e, flush=True)
            continue
        rtf = round((time.perf_counter() - t0) / audio_s, 4)
        settings = [(default, False)]
        if name in GRIDS:
            tuned = min(GRIDS[name], key=lambda th: evaluate(name, th, scored, labels)[1])
            if tuned != default:
                settings.append((tuned, True))
        for th, is_tuned in settings:
            lines, obj = evaluate(name, th, scored, labels)
            for line in lines:
                rows.append({"option": name, "threshold": th, "tuned": is_tuned, "rtf": rtf, **line})
            print(name, th, "tuned" if is_tuned else "default", "errors", obj[0], "median end", obj[1], "rtf", rtf, flush=True)
            if best is None or obj < best[0]:
                best = (obj, name, th, scored)
    with open(RAW / "detectors.jsonl", "w") as f:
        for r in rows:
            f.write(json.dumps(r) + "\n")
    return best, data, audio_s


# --- Smart Turn v3 on top of a base detector (PAIRS) -----------------------------------------------------------------

SMART_TURN_REVISION = "f766f81d3c"  # pipecat-ai/smart-turn-v3 on Hugging Face, Smart Turn v3.2 (main on 5 Dec 2026)
PAIRS = [("silero", 0.7), ("ten", 0.3)]  # the base detector under Smart Turn, at its tested setting
SHORT = 0.2  # Pipecat's VAD stop_secs when a turn model decides
FALLBACK = 3.0  # Pipecat's LocalSmartTurnAnalyzerV3 stop_secs: silence that ends the turn whatever the model says


class SmartTurn:
    """pipecat-ai/smart-turn v3.2 (BSD-2-Clause), as its own inference.py runs it: the last 8 s, Whisper features."""

    def __init__(self):
        import onnxruntime as ort
        from huggingface_hub import hf_hub_download
        from transformers import WhisperFeatureExtractor
        path = hf_hub_download("pipecat-ai/smart-turn-v3", "smart-turn-v3.2-cpu.onnx", revision=SMART_TURN_REVISION)
        so = ort.SessionOptions()
        so.inter_op_num_threads = 1
        self.session = ort.InferenceSession(path, sess_options=so)
        self.fe = WhisperFeatureExtractor(chunk_length=8)
        self.calls, self.seconds = 0, 0.0

    def complete(self, audio: np.ndarray) -> float:
        t0 = time.perf_counter()
        n = 8 * SR
        audio = audio[-n:] if len(audio) > n else np.pad(audio, (n - len(audio), 0))
        f = self.fe(audio, sampling_rate=SR, return_tensors="np", padding="max_length", max_length=n,
                    truncation=True, do_normalize=True).input_features.astype(np.float32)
        p = float(self.session.run(None, {"input_features": f})[0][0].item())
        self.calls += 1
        self.seconds += time.perf_counter() - t0
        return p


def smart_turn_segments(frames, x16, model: SmartTurn, stats: dict | None = None) -> list[Seg]:
    """Turns start by the app's rule; at 0.2 s of silence Smart Turn is asked whether the turn is over, once per
    silence; yes ends it there, no waits, and 3 s of silence ends it anyway.
    stats, if given, counts the asks, the "no" answers and the turns the fallback ended rather than a yes."""
    timer = endrule.TurnTimer(pause=SHORT)
    out, cur, sil, asked = [], None, None, False
    st = stats if stats is not None else {}
    for k in ("calls", "no", "fallback_ends"):
        st.setdefault(k, 0)
    for voice, s, e in frames:
        if cur is None:
            ev = timer.frame(voice, s, e)
            if ev and ev.kind == "started":
                cur, sil, asked = Seg(ev.at, None, None), None, False
            continue
        if voice:
            sil, asked = None, False
            continue
        sil = s if sil is None else sil
        end = False
        if not asked and e - sil >= SHORT - endrule.EPS:
            asked = True
            end = model.complete(x16[int(cur.start * SR):int(e * SR)]) > 0.5
            st["calls"] += 1
            st["no"] += not end
        if end or e - sil >= FALLBACK - endrule.EPS:
            st["fallback_ends"] += not end
            cur.end_voice, cur.end = sil, e
            out.append(cur)
            cur, timer = None, endrule.TurnTimer(pause=SHORT)
    if cur is not None:
        out.append(cur)
    return out


def run_smart_turn(name, th, scored, data, audio_s, labels):
    """Smart Turn on one base detector at one threshold: one line per clip. scored: {(mic, id): frames}."""
    try:
        model = SmartTurn()
    except Exception as e:
        return [{"option": f"smart-turn+{name}", "error": f"{type(e).__name__}: {e}"[:400]}]
    rows = []
    for mic, cid, x in data:
        stats = {}
        segs = smart_turn_segments(list(voiced(scored[(mic, cid)], th, name)), x, model, stats)
        line = {"option": f"smart-turn+{name}", "base": name, "threshold": th, "tuned": False, "mic": mic, "id": cid,
                "segments": [[round(s.start, 3), s.end_voice and round(s.end_voice, 3), s.end and round(s.end, 3)]
                             for s in segs], **stats}
        if cid == "b03-loop30":
            line["held_open_s"] = held_open(segs, common.LOOP_S)
            line["never_ended"] = any(s.end is None for s in segs)
        elif labels[(mic, cid)].get("fixed"):
            line["unscored"] = True
        else:
            line.update(score_clip(labels[(mic, cid)], segs).__dict__)
        rows.append(line)
    per_call = model.seconds / max(model.calls, 1)
    for r in rows:
        r["rtf"] = round(model.seconds / audio_s, 4)
        r["ms_per_call"] = round(per_call * 1000, 1)
    print("smart-turn on", name, th, "calls", model.calls, "ms/call", round(per_call * 1000, 1), flush=True)
    return rows


def run_smart_turn_pairs(labels, data=None):
    """Smart Turn on each base detector in PAIRS, over the same clips; each base's frames are computed here, in memory."""
    data = data or list(clips())
    audio_s = sum(len(x) for _, _, x in data) / SR
    rows = []
    for name, th in PAIRS:
        fn = D.DETECTORS[name][0]
        scored = {(mic, cid): fn(x) for mic, cid, x in data}
        rows += run_smart_turn(name, th, scored, data, audio_s, labels)
    RAW.mkdir(exist_ok=True)
    with open(RAW / "smart-turn.jsonl", "w") as f:
        for r in rows:
            f.write(json.dumps(r) + "\n")


# --- Keyword spotter (is it meant for Voice) -----------------------------------------------------------------------

KWS_DIR = D.MODELS / "sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01"
KEYWORDS = {"BRINDLE": "brindle", "CLOCK": "clock"}


def run_kws(labels):
    import sherpa_onnx
    toks = sherpa_onnx.text2token(list(KEYWORDS), tokens=str(KWS_DIR / "tokens.txt"), tokens_type="bpe",
                                  bpe_model=str(KWS_DIR / "bpe.model"))
    kwfile = common.OUT / "kws-keywords.txt"
    kwfile.write_text("".join(" ".join(t) + f" @{w}\n" for t, w in zip(toks, KEYWORDS)))
    rows = []
    data = [(mic, cid, x) for mic, cid, x in clips() if cid != "b03-loop30"]
    audio_s = sum(len(x) for _, _, x in data) / SR
    for th, is_tuned in [(0.25, False)] + [(t, True) for t in (0.1, 0.15, 0.2, 0.3, 0.35, 0.4)]:
        kws = sherpa_onnx.KeywordSpotter(
            tokens=str(KWS_DIR / "tokens.txt"), encoder=str(KWS_DIR / "encoder-epoch-12-avg-2-chunk-16-left-64.onnx"),
            decoder=str(KWS_DIR / "decoder-epoch-12-avg-2-chunk-16-left-64.onnx"),
            joiner=str(KWS_DIR / "joiner-epoch-12-avg-2-chunk-16-left-64.onnx"), keywords_file=str(kwfile),
            num_threads=1, keywords_threshold=th)
        t0 = time.perf_counter()
        for mic, cid, x in data:
            st, hits, n = kws.create_stream(), [], 1600
            for i in range(0, len(x), n):
                st.accept_waveform(SR, x[i:i + n])
                while kws.is_ready(st):
                    kws.decode_stream(st)
                    r = kws.get_result(st)
                    if r:
                        hits.append([r.strip(), round(min(i + n, len(x)) / SR, 2)])
                        kws.reset_stream(st)
            rows.append({"option": "sherpa-kws", "threshold": th, "tuned": is_tuned, "mic": mic, "id": cid, "hits": hits})
        rtf = round((time.perf_counter() - t0) / audio_s, 4)
        for r in rows:
            if r["threshold"] == th:
                r["rtf"] = rtf
        print("kws", th, sum(bool(r["hits"]) for r in rows if r["threshold"] == th), "clips with a hit", flush=True)
    def objective(th):  # right wakes on named clips minus wakes anywhere else
        mine = [r for r in rows if r["threshold"] == th]
        right = sum(any(h[0].lower() == common.NAMED_APP[r["id"]] for h in r["hits"]) for r in mine if r["id"] in common.NAMED)
        wrong = sum(bool(r["hits"]) for r in mine if r["id"] not in common.NAMED)
        return right - wrong
    tried = {th: objective(th) for th in sorted({r["threshold"] for r in rows})}
    best = max((th for th in tried if th != 0.25), key=lambda th: (tried[th], -abs(th - 0.25)))
    keep = {0.25} | ({best} if tried[best] > tried[0.25] else set())
    print("kws objective by threshold", tried, "kept", sorted(keep), flush=True)
    rows = [r for r in rows if r["threshold"] in keep]
    with open(RAW / "kws.jsonl", "w") as f:
        for r in rows:
            f.write(json.dumps(r) + "\n")


if __name__ == "__main__":
    import sys
    parts = sys.argv[1:] or ["detectors", "smartturn", "kws"]
    labels = common.labels()
    data = None
    if "detectors" in parts:
        _, data, _ = run_detectors(labels)
    if "smartturn" in parts:
        run_smart_turn_pairs(labels, data)
    if "kws" in parts:
        run_kws(labels)
