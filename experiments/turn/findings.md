## Bottom line

**Is anyone speaking.**
The shipped loudness line (-45 dBFS) misses six of his sixteen laptop clips: two short ones, both quiet pause clips and two not-for-Voice remarks never start a turn.
Through AirPods it misses only the two short clips.
Every model-based detector finds all of them on both mics (except WebRTC mode 3, which misses one short clip, and Apple's 3 s window, which misses one or two), at 0.04 of real time or less on one core.
Silero at 0.7 (tuned) is the cleanest: every clip found on both mics, no false turn, and no turn at all on background media.
Silero at the app's 256 ms chunks also finds every clip, so the chunk size alone does not explain why the earlier Silero level rejected his speech; that row is an emulation (the highest of eight 32 ms scores), not FluidAudio's own model.
Silero run through sherpa-onnx, the runtime its Swift package shares, finds the same clips with the same false turns as the Python package at 0.5, once both use the same model file, with turns starting and ending about 0.05 s later.

**Has he finished.**
Every pause clip holds at least one pause longer than the app's 0.7 s rule: up to 1.74 s on the laptop and 3.64 s on AirPods.
So nearly every detector behind that rule cuts the pause clips, whichever hears best; TEN at 0.3 cuts none on the laptop only by holding every turn open longer (1.4 s median end).
Smart Turn on top of TEN, which asks a turn model at 0.2 s of silence and ends at 3 s whatever it says, is the only option that cuts no AirPods clip, ending a turn 0.60 s after his last word (median; the shortest of the Dec 4 options, before Smart Turn on Silero's 0.28 s); on the laptop it cuts one and once waits 3.75 s.
Smart Turn on Silero at 0.7 (5 Dec) cuts no laptop clip and ends turns sooner (0.27 s median), but cuts two AirPods pause clips: Smart Turn said "finished" in p03's 1.1 s pause, and p04's 3.6 s pause outlasts the 3 s fallback.
Neither pair meets his bar on both mics; Silero's is the nearer (the section "Recommended pair").

**Background media.**
On the laptop the shipped line starts a turn on b03's media and never ends it while the media plays: in the 30 s loop the turn stays open until the audio itself stops.
Silero at 0.7 starts no turn on it at all.

**Is it meant for Voice.**
None of the three wakes on more than one of his six named clips per mic, and none of them ever wakes on a remark not meant for Voice.
The limit is hearing the name, not deciding: the app's recogniser (Parakeet) wrote "Brindle" for only one of his five Brindle clips per mic, and the keyword spotter never hears it (it does hear Clock on both mics).
Jev's answer to "is this said to Voice Layer?" does separate his clips: up to 0.93 on for-Voice clips (10 of 12 at 0.5 or more on AirPods, 6 of 11 on the laptop) against at most 0.25 on remarks not meant for Voice.
But Jev also has to name an open app, and it answered "none" on all but two for-Voice clips per mic, so those turns were dropped.
Each Jev call took about 0.1 s and costs about two thousandths of a cent.
The section "Wake fixes" (5 Dec) measures the fixes: the name check first and then Jev's "said to Voice?" answer, with a turn that names no app going to the active app, sends 4 of 6 named laptop clips to the right app, with no false wake; a recogniser given the names adds at most one clip.

**The log.**
The last section explains why the laptop log showed no Voice line: the lines were most likely there, redacted.
