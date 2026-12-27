### What the wake fixes show

- B1 alone fixes most of the "none" problem: Jev's "none" no longer drops a turn that it scored as said to Voice.
  On AirPods it sends 5 of the 6 named clips to the right app when Brindle is active, but only 1 when Clock is, since four of them name Brindle and Jev named no app; on the laptop it sends 2 (Brindle active) or 1 (Clock active).
  It never wakes on a remark not meant for Voice or on media alone.
- Its laptop misses are mostly not decisions: three clips (p04, s01, s02) never became a segment under the shipped loudness line, and the rest (q03, n01, p01, b01, b02) got low first answers, 0.14 to 0.44.
- Whole clips change the recogniser's picture: plain Parakeet writes the name first on 4 of 6 laptop named clips and 2 of 6 AirPods ones, where the Dec 4 segments gave 1 and 2.
  So part of "the recogniser rarely writes Brindle" was the loudness line cutting or missing his turns, which a detector that finds every clip (both Smart Turn pairs above) removes.
- A1, FluidAudio's custom vocabulary, adds one named clip over plain Parakeet (AirPods q01) and rewrites one or two other clips' words into a name mid-sentence (never first, so the name check ignores them), for a 99 MB second model and about half again the recogniser's time.
- A2, Apple's SpeechTranscriber given the names, writes exactly what it writes without them, as Apple's documentation suggests: its contextual strings are documented for DictationTranscriber. DictationTranscriber itself, given the names, returned no words on any clip run from a file here (one attempt).
- The name check first and B1 for the rest (the combined rows) is the best on his clips: the laptop's right app on named clips goes from 1 (Dec 4) to 4 of 6 whichever app is active, with no false wake. With A1 it is 3 rather than 2 on AirPods when Clock is active; otherwise A0 and A1 give the same rows.
- B2, telling Jev which app is active, raised none of the low answers past 0.5 on his laptop clips and lost p01, so it gains nothing here.
- B1's zero false wakes on the laptop rest partly on the shipped loudness line: it never turned x02 or x04 into a segment, so Jev was never asked.
  Given x02's whole-clip transcript (B2's calls), Jev scored it 0.5 as the app sends it, exactly the threshold, and 0.68 with the active-app line; so once a detector hands B1 every clip, x02 would wake it falsely.

### Recommended default

**The name check first, then B1, with the recogniser the app already has (A0 + B1).**
A turn that opens with an app's name goes to that app, and that app becomes the active one; any other turn goes to Voice when Jev scores it as said to Voice, to the app Jev names, else to the active app.
It is the combined rule with nothing new to download: on his clips it matches A1 + B1 on every row but one AirPods clip, and B2 and A2 add nothing.
It leans on whole turns, which the new detector (Silero under Smart Turn, voice-turn-build) gives; under the shipped loudness line fewer names land.
A1 stays the next step if names still go unheard in use: one switch in FluidAudio, 99 MB, measured here.
Twelve named clips is a small sample: a one-clip difference between rows is within noise.
Its false wakes need checking on whole turns: x02, a laptop remark not meant for Voice, reaches Jev's threshold once it is a turn (above).
