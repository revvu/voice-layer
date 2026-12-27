#!/usr/bin/env bash
# Run every side of the dictation experiment over dictation/clips.json, one after another (so no two share the
# machine and the latencies stay clean), and record what the run was in raw/run.json.
#
# Run from experiments/, after make_clips.py, osw-ref/setup.sh, `swift build -c release` in osw-ref/ and
# `make -C swift/sttbench`. Then: uv run python dictation/analyze.py
set -euo pipefail
cd "$(dirname "$0")/.."
RAW=dictation/raw
mkdir -p "$RAW"
CLIPS=(--clips dictation/clips.json --audio dictation/audio)
STT=swift/sttbench/.build/sttbench.app/Contents/MacOS/sttbench
OSWREF=dictation/osw-ref/.build/release/oswref
OSW=dictation/osw-ref/vendor/OpenSuperWhisper

# OpenSuperWhisper's settings on this machine, read now; fluidaudio and v3 when the domain is gone.
ENGINE=$(defaults read ru.starmel.OpenSuperWhisper selectedEngine 2>/dev/null || true)
MODEL=$(defaults read ru.starmel.OpenSuperWhisper fluidAudioModelVersion 2>/dev/null || true)
SETTINGS=found
if [ -z "$ENGINE" ]; then ENGINE=fluidaudio; MODEL=v3; SETTINGS=assumed; fi
if [ "$ENGINE" != fluidaudio ]; then echo "OpenSuperWhisper's settings select $ENGINE: a Stop if" >&2; exit 2; fi

# The edge-step check: one clip through the reference with FluidAudio's sample-count log on.
FIRST=$(python3 -c 'import json; c=[c for c in json.load(open("dictation/clips.json"))["clips"] if c["kind"]=="dictation"][0]; print(c["id"], c["file"])')
read -r CHECK_ID CHECK_FILE <<<"$FIRST"
CHECK_N=$(python3 -c "import wave; print(wave.open('dictation/audio/$CHECK_FILE').getnframes())")
CHECK_LOG=$(OSWREF_LOG_SAMPLES=1 "$OSWREF" "${CLIPS[@]}" --engine "$ENGINE" --model "$MODEL" --settings "$SETTINGS" \
  --only "$CHECK_ID" --out /dev/null 2>&1 | grep 'oswref: FluidAudio' | tail -1)

for side in osw v2-steps v3-steps ultra-steps v3-nosteps; do rm -f "$RAW/$side.jsonl"; done
"$OSWREF" "${CLIPS[@]}" --engine "$ENGINE" --model "$MODEL" --settings "$SETTINGS" --out "$RAW/osw.jsonl"
"$STT" parakeet "${CLIPS[@]}" --version v2 --edge-steps --side v2-steps --out "$RAW/v2-steps.jsonl"
"$STT" parakeet "${CLIPS[@]}" --version v3 --edge-steps --side v3-steps --out "$RAW/v3-steps.jsonl"
"$STT" parakeet "${CLIPS[@]}" --version ultra --edge-steps --side ultra-steps --out "$RAW/ultra-steps.jsonl"
"$STT" parakeet "${CLIPS[@]}" --version v3 --side v3-nosteps --out "$RAW/v3-nosteps.jsonl"

# FluidAudio keeps each model in its repo name minus "-coreml" (ModelNames.swift, folderName), in both 0.18.3 and 0.18.4.
M="$HOME/Library/Application Support/FluidAudio/Models"
mb() { du -sm "$M/$1" | cut -f1; }
RULE=$(git log --format='%H %cI' --diff-filter=A -- dictation/README.md | tail -1)
DIFF=$(git -C "$OSW" diff v0.15.5 --stat | wc -l | tr -d ' ')
python3 - "$RAW/run.json" <<EOF
import json, sys
check_n, log = $CHECK_N, """$CHECK_LOG"""
got = int(log.split("received ")[1].split()[0]) if "received" in log else None
expected = check_n + int(0.3 * 16000) + int(0.8 * 16000)
steps = ("confirmed on the file path: for clip $CHECK_ID ({} samples in the file) OpenSuperWhisper handed FluidAudio {} samples, "
         "the file plus 0.3 s and 0.8 s of silence ({} expected)".format(check_n, got, expected) if got == expected else
         "NOT confirmed: clip $CHECK_ID has {} samples, FluidAudio received {} (padding would give {}); log: {!r}".format(check_n, got, expected, log))
clips = json.load(open("dictation/clips.json"))
read = [c for c in clips["clips"] if c["kind"] == "read"]
speakers = len({c["voice"] for c in read})
run = {
  "rule_commit": "${RULE% *}", "rule_commit_time": "${RULE#* }",
  "reference": "OpenSuperWhisper v0.15.5's own TranscriptionService, unpatched (git diff of the checkout against the tag: {} lines)".format($DIFF),
  "osw_version": "OpenSuperWhisper v0.15.5 (tag v0.15.5, commit 9d35500), its TranscriptionService.shared.transcribeAudio(url:settings:) on each clip's file",
  "osw_settings": "OpenSuperWhisper settings $SETTINGS: engine $ENGINE, model $MODEL ($( [ $SETTINGS = found ] && echo 'read from this server with defaults read ru.starmel.OpenSuperWhisper at the run: leftovers from an old install, not his laptop' || echo 'the domain was gone')); custom dictionary, boosting, AI clean-up and remote fallback off",
  "osw_fluidaudio": "OpenSuperWhisper side: FluidAudio 0.18.3, its core's pin, through a local SwiftPM mirror whose only changes are a local NemoTextProcessing binary and one sample-count log line that is off unless OSWREF_LOG_SAMPLES is set",
  "voice_fluidaudio": "Voice side: FluidAudio 0.18.4, the version swift/sttbench and the app vendor; the gap is not measured on its own, but Voice's v3 with the copied edge steps against the reference (same model, same steps, the other FluidAudio) shows it, in RESULTS.md's same-text count",
  "edge_steps_check": "Edge steps " + steps,
  "native_build": "OpenSuperWhisper's two native binaries (whisper and llama, sherpa-onnx) were built by osw-ref/setup.sh without Xcode (Makefile generator, arm64 only); the transcription path measured never calls them",
  "clips_note": "Clips: {} LibriSpeech test-clean utterances (read speech, 5 to 20 s; one from each of its {} speakers and a second from {} of them, since test-clean has only {}) and {} dictation lines each spoken by four Mac voices, trimmed tight with no silence around them".format(len(read), speakers, len(read) - speakers, speakers, clips["dictation_lines"]),
  "voices_note": "The dictation clips are synthetic Mac voices (Samantha, Daniel, Karen, Moira) and the read clips are other people: his own voice is untested, and his own try once built is the real judgement",
  "model_mb": {"osw": $(mb parakeet-tdt-0.6b-v3), "v2-steps": $(mb parakeet-tdt-0.6b-v2), "v3-steps": $(mb parakeet-tdt-0.6b-v3),
               "ultra-steps": $(mb parakeet-ultra), "v3-nosteps": $(mb parakeet-tdt-0.6b-v3)},
}
open(sys.argv[1], "w").write(json.dumps(run, indent=1, ensure_ascii=False) + "\n")
print(run["edge_steps_check"])
EOF
