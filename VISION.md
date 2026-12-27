# Vision

`Voice Layer` exists so that its author can talk to any app he builds, or just talk, and hear an answer within a few seconds.
It is built for its author, for use and for play, and it is free for anyone to reuse under the MIT license, with no promise to answer an issue or accept a change.
It turns his speech into a model's reply in the Mac's own voice, and into commands run through an app's command-line tools.
It owns exactly one thing: voice on his devices - device speech in, a swappable model, device voice out - with the model's one reach outward through an app's command-line tools.

## The loop is the product

Speech to text and the voice out run on the device; speech is never sent to a hosted recogniser.
The model is the one part that is swapped; the rest of the loop stays the same when it changes.
A reply starts within a few seconds of him stopping, and speed is weighed ahead of polish.
He judges it by how conversational it feels, not by numbers on a screen.
It starts on the model that works: today that is Claude through his own subscription sign-in, accepted for his own use.
Models that run on the laptop and free hosted tiers stay in the picker; a paid API stays near a dollar a month, only with a key he provides, kept in the Keychain.

## An app is reached only through its command-line tools

Voice Layer acts on an app only by running the command-line tools named in that app's config, with whatever arguments the model chooses.
It runs no shell and never reaches into an app's code, files or screen; reading the screen through accessibility is a low-bandwidth way in and is refused.
Instead, an app that wants voice makes its command-line tools its main interface: powerful enough to do anything, and to read back exactly the information the model asks for.
The app's window is for him to read.
A usage guide tells anyone building an app for Voice Layer how to shape that interface.
Putting voice on an app means adding one config file; nothing is built into the app.
What Voice Layer is for inside an app is the app's to say, in a VOICE.md the app installs beside its config; without one, Voice Layer adds nothing of its own.
Voice Layer never edits it; only the app's makers do.
Commands run without asking, except destructive ones, which get one spoken confirmation for the whole batch ("Remove everything on Friday: lunch, gym and the dentist?"), never one question per item.
A failed command is reported as failed; a reply never claims a change that did not happen.

## One Voice Layer, one conversation per app

One Voice Layer runs on the Mac all the time, in the menu bar, with one hotkey, one microphone and one model choice shared by every app.
The active app changes for exactly two reasons: he brings an app to the front, or he says an app's name ("Brindle, plan my day").
Whichever happened last wins, and the listening pill shows which app is active.
Each app speaks in its own voice, picked at random from voices no other app uses and changeable by him, so he can tell apps apart by ear.
An app with no config gets plain conversation.
Each app gets its own conversation, started fresh when the app launches and ended when it quits; a conversation never calls another app's tools or carries one app's context into another.
Each app has a working folder inside Voice Layer's folder, next to its config, on that device.
Files left in the folder outlive a conversation; whole transcripts are not kept or replayed.
Memory, if it comes, is deliberate notes in that folder, built when there is a need.

## He picks the model; measurements recommend

The model is one global choice he makes in the picker; no app picks its own, and the layer never switches it for him.
The picker labels one model recommended for conversation and one recommended for work, meaning running an app's tools.
Recommendations come from measured runs on real turns: speed, a blind judge's rating for talk, and tool-call accuracy on real commands.
Each run's pass rule is written down before the run.
Today's open models are not yet strong enough to work an app's tools, so work runs on Claude; that follows the measurements and moves when they do.

## Talking stays simple

A press is the input: tap to talk, tap again to send, no press and hold.
A button press is a high-signal way to mark a turn; hands-free listening and interruption are not pursued further, because background noise and unreliable interruption cost more than they give.
Dictation, speech typed into whatever field is focused, gets its own hotkey once experiments show it matches OpenSuperWhisper; it may use a larger, more accurate speech model than the conversation loop.
Screens are drawn in Paper first and built to match.

## Scope

Voice Layer is not an assistant that watches the screen, clicks, or drives apps through accessibility.
It is not a hosted service, and not a supported product: others are free to use it, change it and build on it, and nobody is promised an answer, a fix or a release.
It does not overfit to any project: every app is a host reached through its own command-line tools, with no special handling.
The Mac comes first; the iPhone is a later direction, and its design may differ, for example a Voice Layer instance on his own server that the phone sends its voice to.
No key, token or secret is ever committed.

A change aligns when it makes the loop faster or more conversational, lets him swap models more freely, makes another app reachable through one config file and its command-line tools, or makes those tools richer, with any claim about a model measured on real turns.
A change should be resisted when it gives the model a way into an app other than its tools, builds voice into an app, picks the model for him, lets one app's conversation reach another app, replays whole transcripts, special-cases one host, or claims a model works without a measured run.
