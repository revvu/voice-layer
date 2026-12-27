# Calling an app by a near-spelling of its name, on his clips

The name wake mode (`shipped.sh name`: Brindle and Clock both running, one clip per voice-check call) on his
40 padded clips, on the build before the near-spelling pass (base) and the build with it (branch).
`name_close.py` scores both with shipped.py's reader; `raw/name-close.jsonl` holds the numbers.
A clip wakes if any of its wake lines does; its app is its first wake's.

The pass rule, fixed before the runs: on each mic, no clip but the six named (q01, q03, n01, n02, p01, b01)
wakes on the branch, and every named clip the base caught, the branch catches for the same app. A named clip
lost on the branch is rerun once on both builds and judged on the rerun. Gains are reported, not required.

| Build | Mic | Right app on named (6) | Wrong app on named | Wakes on any other clip (14) | Rerun |
|---|---|---|---|---|---|
| base | airpods | 2 (q01, n02) | 0 (none) | 0 (none) | none |
| branch | airpods | 2 (q01, n02) | 0 (none) | 0 (none) | none |
| base | laptop | 3 (q03, n01, n02) | 0 (none) | 0 (none) | none |
| branch | laptop | 3 (q03, n01, n02) | 0 (none) | 0 (none) | none |

## The pass rule

- airpods: false wakes on the branch none; named lost none; named gained none: **meets**.
- laptop: false wakes on the branch none; named lost none; named gained none: **meets**.
