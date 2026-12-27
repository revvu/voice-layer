#!/bin/bash
# The wake-mode clip run, hands-free into voice-check at level 2. Run from the repo root:
#   experiments/wake/run.sh APPS_DIR CLAUDE_DIR > experiments/wake/raw/run.jsonl              (wakeMode name)
#   WAKE=jev experiments/wake/run.sh APPS_DIR CLAUDE_DIR > experiments/wake/raw/run-jev.jsonl  (wakeMode jev)
# name: the 30 clips interleaved (addressed, not addressed, chatter), Kestrel open.
# jev: the same 30, then the 12 unnamed clips, with Kestrel and Heron open; Jev is called live with his TypeSafe key
# from the Keychain (service Voice, account typesafe).
# APPS_DIR holds com.example.kestrel.json (app/samples/list/voice-layer.json with "name" "Kestrel" and $SAMPLES
# written in, docs/voice-layer-apps.md) and, for jev, com.example.heron.json (app/samples/clock/voice-layer.json
# with "name" "Heron").
set -euo pipefail
apps=$1 claude=$2
wake=${WAKE:-name}
A=experiments/wake/audio
files=()
for i in 01 02 03 04 05 06 07 08 09 10; do files+=("$A/a$i-heart.wav" "$A/n$i-heart.wav" "$A/c$i-puck.wav"); done
running=(--running com.example.kestrel)
if [ "$wake" = jev ]; then
  for i in 01 02 03 04 05 06 07 08 09 10 11 12; do files+=("$A/u$i-heart.wav"); done
  running+=(--running com.example.heron)
  # voice-check's own Keychain read asks a prompt nobody answers on the server; `security` may read the item, so
  # the key goes to voice-check in its environment, never into a file or the output.
  TYPESAFE_API_KEY=$(security find-generic-password -s Voice -a typesafe -w)
  export TYPESAFE_API_KEY
fi
exec app/.build/Voice.app/Contents/MacOS/voice-check --converse "${files[@]}" --level 2 --wake "$wake" \
  --apps-folder "$apps" "${running[@]}" --model "${MODEL:-claude-haiku-5-5}" --claude-dir "$claude"
