#!/bin/sh
# Runs every request on arm A (or the arm given) for each model named, one after another.
# Run from experiments/:  BRINDLE_CAL=/path/to/brindle-cal-adapter sh toolcalls/run_models.sh A model-id...
arm=$1; shift
for m in "$@"; do
  echo "== $m arm $arm $(date +%H:%M:%S)"
  uv run python toolcalls/run.py --model "$m" --arm "$arm" || echo "== $m FAILED"
done
