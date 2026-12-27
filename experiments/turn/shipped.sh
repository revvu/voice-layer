#!/bin/bash
# The shipped app path on the padded clips, through voice-check (built with `make -C app app`). Run from the repo root
# after `uv run --project experiments/turn python experiments/turn/common.py` has made the padded copies:
#   experiments/turn/shipped.sh            all runs: converse, wake name, wake jev, per mic
#   experiments/turn/shipped.sh converse   one kind only (converse, name, jev or jev-front)
#   experiments/turn/shipped.sh jev-front  the jev setting with each app in front in turn (Brindle, then Clock), under
#                                          $OUT/app-wake/<app>/jev-<mic>/, scored by app_wake.py; not part of "all runs"
# voice-check's own JSON lines hold his words (transcripts), so they go to $OUT/shipped/, never into the repo;
# shipped.py turns them into numbers-only lines under raw/. Jev's key goes to voice-check in its environment, read
# with `security` as experiments/wake/run.sh does, never into a file or the output.
# Why custom: it only calls the app's own harness, voice-check, with this bench's clips and apps.
set -euo pipefail
OUT=${BENCH_OUT:-experiments/turn/.out}
VC=app/.build/Voice.app/Contents/MacOS/voice-check
ORDER=(z01 q01 q02 q03 n01 n02 n03 p01 p02 p03 p04 s01 s02 x01 x02 x03 x04 b01 b02 b03)
apps=$OUT/shipped/apps
mkdir -p "$apps" "$OUT/shipped/claude"
# Two open apps named as in his clips: Brindle (the list sample, renamed) and Clock (the clock sample).
samples=$(cd app/samples && pwd)
sed -e 's/"name": "List"/"name": "Brindle"/' -e "s#\$SAMPLES#$samples#g" app/samples/list/voice-layer.json > "$apps/com.example.brindle.json"
cp app/samples/clock/voice-layer.json "$apps/com.example.clock.json"
kinds=${1:-converse name jev}
for kind in $kinds; do
  for mic in laptop airpods; do
    files=()
    for c in "${ORDER[@]}"; do files+=("$OUT/padded/$mic/$c.wav"); done
    dest=$OUT/shipped/$kind-$mic.jsonl
    case $kind in
      converse)
        files+=("$OUT/padded/$mic/b03-loop30.wav")
        "$VC" --converse "${files[@]}" --level 2 --model claude-haiku-5-5 --claude-dir "$OUT/shipped/claude" > "$dest" ;;
      name|jev|jev-front)
        # One clip per voice-check call, then the same mic's room clip (no speech) twice: voice-check queues the next clip
        # as soon as the first wake line arrives, so in one long run a clip with two segments pushes every later
        # decision onto a later clip (on the AirPods the backlog reached 50 s). Alone, every wake line in a file is
        # this clip's; the last trailer deciding nothing shows none was left pending.
        if [ "$kind" != name ]; then
          TYPESAFE_API_KEY=$(security find-generic-password -s Voice -a typesafe -w)
          export TYPESAFE_API_KEY
        fi
        if [ "$kind" = jev-front ]; then
          # The app in front set at the start of each call (--front), as the bench scored each fix with each app in front.
          runs=("com.example.brindle:$OUT/app-wake/brindle/jev-$mic" "com.example.clock:$OUT/app-wake/clock/jev-$mic")
        else
          runs=(":$OUT/shipped/$kind-$mic")
        fi
        for run in "${runs[@]}"; do
          front=${run%%:*} dir=${run#*:}
          mkdir -p "$dir"
          for c in "${ORDER[@]}"; do
            "$VC" --converse "$OUT/padded/$mic/$c.wav" "$OUT/padded/$mic/z01.wav" "$OUT/padded/$mic/z01.wav" --level 2 --wake "${kind%-front}" \
              --apps-folder "$apps" --running com.example.brindle --running com.example.clock ${front:+--front "$front"} \
              --model claude-haiku-5-5 --claude-dir "$OUT/shipped/claude" > "$dir/$c.jsonl"
          done
        done
        dest=$dir/q01.jsonl ;;
    esac
    echo "$kind $mic: $(wc -l < "$dest") lines" >&2
  done
done
