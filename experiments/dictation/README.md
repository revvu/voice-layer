# Dictation against OpenSuperWhisper, by word error

Does Voice Layer's on-device speech-to-text type dictation as well as OpenSuperWhisper, the dictation app the author uses today?
The same recordings go to OpenSuperWhisper's own transcription code (the reference) and to Voice Layer's speech models through `swift/sttbench`, and each side is scored by word error.
The rule below was written and committed before the first recording was transcribed; `RESULTS.md` quotes that commit.


## Sentences taken out after the run

The run scored 44 dictation lines.
Four product sentences named unpublished projects, so their lines and every side's transcripts of them were taken out.
One of the 60 read clips holds a word this repository leaves out, so it and its transcripts were taken out too.
`RESULTS.md` was generated again from the 40 dictation lines and 59 read clips that remain.

## The pass rule, written before the run

The line is 1 point: at most one more wrong word in every 100 than OpenSuperWhisper, about one more slip every five 20-word messages (today's model gets about 8 in 100 wrong on the earlier test).
Each difference comes with a range of how far it could move by chance, found by re-drawing the lines at random many times.
Build if some Voice model's whole range sits at or below the line on both scores; don't build if every model's range sits wholly above it on at least one score; anything else is too close and stops for your decision.
About 100 lines may give ranges wider than the line's margin; then the honest answer is too close, and measuring more is the remedy.
The rule first drafted at prep counted words only, with a fixed half-point band; this page adds the punctuation score and replaces the fixed band with the range, so chance alone cannot decide it.

The rule in numbers:

- Scores per clip with jiwer 4.0.0 (an experiments dependency): jiwer.process_words gives errors (substitutions + deletions + insertions) and reference word count n. A side's word error is sum(errors) / sum(n) over the clips scored, never a per-clip average.
- W: text normalised by norm(), copied verbatim from experiments/analyze.py line 105 into dictation/analyze.py with a comment naming the source line (analyze.py runs its whole analysis at import, so it cannot be imported, and voice-model-recommendations is changing that file). W is scored over all clips.
- P: case kept, punctuation split off as its own tokens, whitespace collapsed, built from jiwer transforms (Compose, Strip, RemoveMultipleSpaces, ReduceToListOfListOfWords) plus one regex that puts spaces around punctuation; a comment says why the stock transforms are not enough (they strip punctuation rather than keep it as tokens). P is scored over the dictation clips only, since LibriSpeech's reference text has no punctuation.
- Difference d_c = word error(candidate c) − word error(reference), in percentage points, for W and for P.
- Range: paired bootstrap by text line (a dictation line carries its four voices' clips together), 10,000 resamples, random.Random(20261202), pure Python; the range is the 2.5th to 97.5th percentile of d_c.
- c passes if hi_W ≤ 1.0 and hi_P ≤ 1.0; c fails if lo_W > 1.0 or lo_P > 1.0. Build if any c passes (the pick is the passing c with the lowest W, ties to the lower median latency); don't build if every c fails; otherwise too close.
- Clips scored: only those every side transcribed without an error line. If any side errors on more than 5% of clips, it is a Stop if.
- Write this rule, word for word, into experiments/dictation/README.md and commit it before the first transcription run; RESULTS.md quotes that commit's sha.
- Latency, reported only: seconds from the clip being handed over to the text returned, median and 90th percentile, warm (one discarded warm-up pass per engine), on the server's Mac.

## How to run

From `experiments/`:

1. `uv run python dictation/make_clips.py`: downloads LibriSpeech test-clean and renders the dictation lines into `dictation/audio/` (gitignored), writing `dictation/clips.json`.
2. `dictation/osw-ref/setup.sh`, then `swift build -c release` in `dictation/osw-ref/`: fetches OpenSuperWhisper v0.15.5 into `dictation/osw-ref/vendor/` (gitignored) and builds the reference bench without Xcode; the script's header says how.
3. `make -C swift/sttbench`: builds the speech-to-text bench, whose `parakeet` engine takes `--version v2|v3|ultra` and `--edge-steps`.
4. `dictation/run.sh`: runs every side, one after another, into `dictation/raw/*.jsonl`, and records the run in `dictation/raw/run.json`.
5. `uv run python dictation/analyze.py`: applies the rule and writes `RESULTS.md` and `dictation/raw/summary.json`.

Tests: `uv run --with pytest pytest dictation/test_analyze.py`.

Two departures from the task as written, both recorded in `RESULTS.md`: LibriSpeech test-clean has only 40 speakers, so the read clips are one from each speaker and a second from some of them; and the reference bench's native libraries are built without Xcode, which the server lacks.
