# Groceries: a small app that Voice Layer can run. README.md walks through it.
APP := .build/Groceries.app
INSTALLED := $(HOME)/Applications/Groceries.app
# Voice finds an app's files by its bundle identifier, the one in Info.plist.
APPS ?= $(HOME)/.config/voice-layer/apps
CONFIG := $(APPS)/com.example.groceries

.PHONY: app test install uninstall

app:
	swift build -c release
	rm -rf $(APP) && mkdir -p $(APP)/Contents/MacOS
	cp .build/release/Groceries .build/release/grocery-list $(APP)/Contents/MacOS/
	cp Info.plist $(APP)/Contents/
	codesign --force --sign - $(APP)/Contents/MacOS/grocery-list
	codesign --force --sign - $(APP)

# Runs the tool as Voice Layer does, on a list of its own.
test:
	swift build --product grocery-list
	sh test.sh .build/debug/grocery-list

# The config names the tool by its full path, which is known only here.
install: app
	mkdir -p "$(HOME)/Applications" "$(APPS)"
	rm -rf "$(INSTALLED)" && cp -R $(APP) "$(INSTALLED)"
	plutil -replace tools.0.command -string "$(INSTALLED)/Contents/MacOS/grocery-list" -o "$(CONFIG).json" voice-layer.json
	cp VOICE.md "$(CONFIG).md"
	open "$(INSTALLED)"

# Leaves the list itself, in ~/Library/Application Support/Groceries.
uninstall:
	rm -rf "$(INSTALLED)" "$(CONFIG).json" "$(CONFIG).md" "$(CONFIG)"
