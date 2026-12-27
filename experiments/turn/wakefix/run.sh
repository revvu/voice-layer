#!/bin/bash
# The wake-fix recognisers on each mic's 20 whole clips, one engine at a time (Sources/wakefix/main.swift lists them).
# Run from experiments/turn after `make -C ../../app vendor` and `swift build -c release --package-path wakefix`; the
# 16 kHz copies are made by `uv run python wakefix.py clips`. Transcripts hold his words, so they stay in $OUT/wakefix/;
# wakefix.py turns them into numbers-only lines.
# Why custom: it only calls this bench's own wakefix binary over this bench's clips.
set -euo pipefail
OUT=${BENCH_OUT:-.out}
W=$OUT/wakefix
B=wakefix/.build/release/wakefix
ORDER=(z01 q01 q02 q03 n01 n02 n03 p01 p02 p03 p04 s01 s02 x01 x02 x03 x04 b01 b02 b03)
for e in parakeet parakeet-vocab apple apple-context dictation-context; do
  for mic in airpods laptop; do
    files=(); for c in "${ORDER[@]}"; do files+=("$W/clips16k/$mic/$c.wav"); done
    "$B" "$e" Brindle,Clock "${files[@]}" > "$W/$e-$mic.jsonl" 2> "$W/$e-$mic.err" || true
    echo "$e $mic: $(grep -c '{' "$W/$e-$mic.jsonl") lines" >&2
  done
done
