# Security

## Reporting a problem

Report it privately: on this repository's **Security** tab, choose **Report a vulnerability**.
Please do not open a public issue for it.
Say which commit you built, what you did and what happened, and leave out keys, tokens and private speech.

Fixes go into the newest version only, and there is no promise of when.

## An app's tools run as you

Voice Layer lets a model run command-line programs on your Mac.
Know what that means before you add an app:

- The tools run with your own permissions: whatever you can read, change or delete, they can. There is no sandbox around them.
- The model may run only the programs named in the app's file, with any arguments it chooses. No shell runs, and a file that names a shell is refused.
- That refusal catches a mistake; it is not a wall. A program that runs code it is given, such as `python3`, lets the model do anything you can.
- A tool can hold a command that destroys something until you say yes ([how](docs/voice-layer-apps.md#commands-that-destroy-something)). Voice Layer asks only when the tool holds it; it cannot tell by itself.
- What a tool prints goes to the model. Text in it that somebody else wrote, such as an email, can try to steer the model.

So add only files whose programs you trust with every argument, and keep `~/.config/voice-layer/apps` writable by you alone.

## Who can reach Voice

- **The attach socket**, `~/Library/Application Support/voice-layer/voice.sock`, is for your user alone (mode 0600). Any program running as you can use it to start a take from the microphone and read its words while Voice is running.
- **voice-serve**, the optional [server](docs/voice-serve.md), listens on the Mac itself only and has no sign-in. It refuses turns that web pages send. Never expose it to the internet.
- **Your keys**, if you add any, are in the login Keychain. Voice never reads your Claude or ChatGPT sign-in; Claude Code and Codex keep those.

[docs/privacy.md](docs/privacy.md) lists what is kept and what is sent.

## In scope

- A model running a program the app's file does not name, or skipping the question for a held command.
- One app's conversation reaching another app's tools.
- Another user of the Mac, a web page or a machine on the network reaching the socket or voice-serve.
- Speech, words or keys kept or sent anywhere the privacy page does not say.

Problems in agent-link, Claude Code, Codex or a model go to their own makers.
