# The app's own wake path on his clips

The jev setting as built (an app's name first, then Jev's "said to Voice?" at 0.56 or more, then the app Jev
names, else the app in front), run through voice-check on his 40 padded clips: one run per mic with Brindle in
front and one with Clock in front, one clip per call, Jev called live. `shipped.sh jev-front` runs it;
`app_wake.py` scores it with wake.py's scorer; `raw/app-wake.jsonl` holds the numbers.
A clip wakes if any of its wake lines does; its app is its first wake's. A wake to the plain conversation would
count as wrong on a named clip.

The line is 0.56, the author's pick on Dec 7. The first run, at 0.5 (commit 504bcc0), woke on x02, a remark to
someone else, in all four runs (Jev scored it 0.51 to 0.55, naming no app), and met the named bar in three of
four (laptop with Clock in front: 3 of 6, bar 4). 0.56 is the lowest line that drops x02 in every run.

## Beside the bench

| Row | Mic | App in front | Right app on named (6) | Wrong app on named | Missed named | Wakes on unnamed for-Voice (8) | False wakes, not for Voice (4) | False wakes, no speech (2) | Pending |
|---|---|---|---|---|---|---|---|---|---|
| bench A0 + B1 | airpods | Brindle | 5 (q01, n01, n02, p01, b01) | | | 5 (q02, n03, p02, p03, b02) | 0 (none) | 0 (none) | |
| **the app (this run)** | airpods | Brindle | 5 (q01, q03, n01, n02, b01) | 0 (none) | p01 | 6 (q02, n03, p02, p03, s02, b02) | 0 (none) | 0 (none) | none |
| bench A0 + B1 | airpods | Clock | 2 (n01, n02) | | | 5 (q02, n03, p02, p03, b02) | 0 (none) | 0 (none) | |
| **the app (this run)** | airpods | Clock | 2 (q01, n02) | 4 (q03, n01, p01, b01) | none | 6 (q02, n03, p02, p03, s02, b02) | 0 (none) | 0 (none) | none |
| bench A0 + B1 | laptop | Brindle | 4 (q01, q03, n01, n02) | | | 4 (q02, n03, p02, p03) | 0 (none) | 0 (none) | |
| **the app (this run)** | laptop | Brindle | 4 (q03, n01, n02, p01) | 0 (none) | q01, b01 | 5 (q02, n03, p02, p03, b02) | 0 (none) | 0 (none) | none |
| bench A0 + B1 | laptop | Clock | 4 (q01, q03, n01, n02) | | | 4 (q02, n03, p02, p03) | 0 (none) | 0 (none) | |
| **the app (this run)** | laptop | Clock | 3 (q03, n01, n02) | 1 (p01) | q01, b01 | 5 (q02, n03, p02, p03, b02) | 0 (none) | 0 (none) | none |
| Dec 4 shipped name check | airpods | neither | 1 | | | 0; drops these by design | 0 (none) | 0 (none) | |
| Dec 4 shipped name check | laptop | neither | 1 | | | 0; drops these by design | 0 (none) | 0 (none) | |

## The bar

- airpods, Brindle in front: right app on named 5, bar 5; false wakes none: **meets**.
- airpods, Clock in front: right app on named 2, bar 2; false wakes none: **meets**.
- laptop, Brindle in front: right app on named 4, bar 4; false wakes none: **meets**.
- laptop, Clock in front: right app on named 3, bar 4; false wakes none: **misses**.

## Per clip: named, and said to someone else

Name check hit: the turn opened with an app's name (route `name`, no Jev call). Jev's score: its "said to
Voice?" answers, one per segment it was asked about. Went to: the app of the clip's first wake.

| Clip | Mic | App in front | Name check hit | Jev's score | Went to | Route |
|---|---|---|---|---|---|---|
| q01 (names Brindle) | airpods | Brindle | yes | not asked | brindle | name |
| q01 (names Brindle) | airpods | Clock | yes | not asked | brindle | name |
| q01 (names Brindle) | laptop | Brindle | no | not asked | no wake |  |
| q01 (names Brindle) | laptop | Clock | no | not asked | no wake |  |
| q03 (names Brindle) | airpods | Brindle | no | 0.61 | brindle | front |
| q03 (names Brindle) | airpods | Clock | no | 0.61 | clock | front |
| q03 (names Brindle) | laptop | Brindle | yes | not asked | brindle | name |
| q03 (names Brindle) | laptop | Clock | yes | not asked | brindle | name |
| n01 (names Brindle) | airpods | Brindle | no | 0.82 | brindle | front |
| n01 (names Brindle) | airpods | Clock | no | 0.79 | clock | front |
| n01 (names Brindle) | laptop | Brindle | yes | not asked | brindle | name |
| n01 (names Brindle) | laptop | Clock | yes | not asked | brindle | name |
| n02 (names Clock) | airpods | Brindle | yes | not asked | clock | name |
| n02 (names Clock) | airpods | Clock | yes | not asked | clock | name |
| n02 (names Clock) | laptop | Brindle | yes | not asked | clock | name |
| n02 (names Clock) | laptop | Clock | yes | not asked | clock | name |
| p01 (names Brindle) | airpods | Brindle | no | 0.19 | no wake |  |
| p01 (names Brindle) | airpods | Clock | no | 0.57 | clock | front |
| p01 (names Brindle) | laptop | Brindle | no | 0.60 | brindle | front |
| p01 (names Brindle) | laptop | Clock | no | 0.56 | clock | front |
| b01 (names Brindle) | airpods | Brindle | no | 0.57 | brindle | front |
| b01 (names Brindle) | airpods | Clock | no | 0.56 | clock | front |
| b01 (names Brindle) | laptop | Brindle | no | 0.44 | no wake |  |
| b01 (names Brindle) | laptop | Clock | no | 0.44 | no wake |  |
| x01 | airpods | Brindle | no | 0.18, 0.25 | no wake |  |
| x01 | airpods | Clock | no | 0.12 | no wake |  |
| x01 | laptop | Brindle | no | 0.10 | no wake |  |
| x01 | laptop | Clock | no | 0.10 | no wake |  |
| x02 | airpods | Brindle | no | 0.55 | no wake |  |
| x02 | airpods | Clock | no | 0.52 | no wake |  |
| x02 | laptop | Brindle | no | 0.53 | no wake |  |
| x02 | laptop | Clock | no | 0.52 | no wake |  |
| x03 | airpods | Brindle | no | 0.05 | no wake |  |
| x03 | airpods | Clock | no | 0.06 | no wake |  |
| x03 | laptop | Brindle | no | 0.06 | no wake |  |
| x03 | laptop | Clock | no | 0.07 | no wake |  |
| x04 | airpods | Brindle | no | 0.05 | no wake |  |
| x04 | airpods | Clock | no | 0.05 | no wake |  |
| x04 | laptop | Brindle | no | 0.05 | no wake |  |
| x04 | laptop | Clock | no | 0.05 | no wake |  |

## Highest "said to Voice?" score on the remarks to someone else

| Clip | Laptop | AirPods |
|---|---|---|
| x01 | 0.10 | 0.25 |
| x02 | 0.53 | 0.55 |
| x03 | 0.07 | 0.06 |
| x04 | 0.05 | 0.05 |
