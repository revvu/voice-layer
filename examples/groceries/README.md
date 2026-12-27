# Groceries

A grocery list you can type to, talk to and hand to a model: the smallest whole app for Voice Layer.
Copy it to start your own.

<img src="../../docs/images/groceries.png" width="320" alt="The Groceries window: milk, eggs, sourdough bread and coffee, each with a remove button, above a pill reading Ask Groceries with a microphone button.">

## Try it

```sh
make install
```

It builds the app, copies it to `~/Applications`, writes the app's two files into `~/.config/voice-layer/apps` and opens the window.
Typing works by itself; the two ways of talking need [Voice](../../docs/quick-start.md) running.

- **Type** "milk, eggs, bread" in the pill and press Return.
- **Tap the microphone in the pill** and say the same. The words come straight to the app, with no model and no reply.
- **Tap Control-Option-V** with the window in front and say "What's on my list?" or "Remove the eggs". The model you picked runs the app's tool and answers aloud, and asks before it removes anything.

The last way needs a model that can work a tool: Claude Opus did best of those measured.

`make uninstall` removes the app and its files, and leaves your list in `~/Library/Application Support/Groceries`.

## How it is made

| Part | What to notice |
| --- | --- |
| [`GroceryList.swift`](Sources/GroceryList/GroceryList.swift) | The list, a text file. The window and the tool share it, so the tool can do whatever the window can. |
| [`grocery-list`](Sources/grocery-list/main.swift) | The tool: `show`, `add ITEM...` and `remove ITEM...`. Several items fit in one call, because a turn runs at most three. |
| [`GroceriesApp.swift`](Sources/Groceries/GroceriesApp.swift) | The window, with `VoicePill` in it. It watches the list's folder, so what the tool does shows at once. |
| [`voice-layer.json`](voice-layer.json) | What Voice reads: the app's name, its tool and what the tool does. `make install` fills in the tool's full path. |
| [`VOICE.md`](VOICE.md) | What the model should know about this app, in plain words. |
| [`test.sh`](test.sh) | Runs the tool as Voice does, held removal included: `make test`. |

A removal cannot be undone, so the tool holds it.
Run by Voice, `remove eggs` changes nothing, prints what it would remove and exits 10; Voice asks you, and runs it again after your yes.
In a terminal it removes at once.
You can see both without Voice, on a list of their own:

```sh
export GROCERIES_FILE=/tmp/groceries.txt
.build/debug/grocery-list add milk eggs                             # Added milk, eggs.
VOICE_LAYER_CONFIRM=ask .build/debug/grocery-list remove eggs       # remove eggs   (exit status 10)
.build/debug/grocery-list show                                      # milk and eggs, both still there
.build/debug/grocery-list remove eggs                               # Removed eggs.
```

(`make test` builds that copy of the tool.)

## Make it yours

1. Copy this folder and change the names, the bundle identifier in `Info.plist` and in the `Makefile`, and the list for your own data.
2. In `Package.swift`, add Voice Layer [by its address](../../docs/voice-layer-apps.md#adding-the-swift-library) in place of the path.
3. Describe each command your tool takes in `about`, in a few words: the model knows nothing else about it.

[Building an app for Voice Layer](../../docs/voice-layer-apps.md) is the full guide.
