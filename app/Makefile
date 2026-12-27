# Voice: build, install and test with the Command Line Tools alone (no Xcode), as Reading for Nerds does.
APP := .build/Voice.app
# A stable signing identity keeps the microphone and speech grants across rebuilds; ad hoc resets them.
SIGN ?= $(or $(shell security find-identity -p codesigning -v | awk -F'"' '/Apple Development/ {print $$2; exit}'),-)
# No secure timestamp: it only matters for notarized apps handed to others, and asking Apple for one needs the network.
# Expanded where a recipe signs, never when make reads this file: targets that sign nothing read no identity.
CODESIGN = codesign --force --timestamp=none --sign "$(SIGN)"
# Swift Testing under the Command Line Tools needs its framework and library paths spelled out.
F := /Library/Developer/CommandLineTools/Library/Developer/Frameworks
L := /Library/Developer/CommandLineTools/Library/Developer/usr/lib
TESTING_FLAGS := -Xswiftc -F$(F) -Xlinker -F$(F) -Xlinker -rpath -Xlinker $(F) -Xlinker -rpath -Xlinker $(L)
FLUID := vendor/FluidAudio
# ONNX Runtime 1.32.0 (MIT) runs Silero VAD and Smart Turn through its C API. Its GitHub repo has been gone since
# Nov 2026, so the prebuilt macOS library comes from Microsoft's official NuGet package, pinned by SHA-256.
ORT := vendor/onnxruntime
ORT_NUPKG := https://api.nuget.org/v3-flatcontainer/microsoft.ml.onnxruntime/1.32.0/microsoft.ml.onnxruntime.1.32.0.nupkg
ORT_SHA := a9150bc2992cbbb6722070da9910e1ffa989a8bfc67bdd5bb8e745ca755641db
# The two models, pinned by revision and SHA-256; nothing downloads at run time and no .onnx file is committed.
MODELS := vendor/models
SILERO_URL := https://raw.githubusercontent.com/snakers4/silero-vad/63d4a2a7bfce8cd9bb39ed8fa0afcb5236d73e01/src/silero_vad/data/silero_vad.onnx
SILERO_SHA := f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31
SMART_TURN_URL := https://huggingface.co/pipecat-ai/smart-turn-v3/resolve/f766f81d3cfdf7737ac64aad813d91bbfd56bf93/smart-turn-v3.2-cpu.onnx
SMART_TURN_SHA := 2bb026316b14a660486a75b1733cd3fbab8c2fd0314dc9af7be49f8cca967e4f

.PHONY: app install cli-install server-install test vendor

# Products are built one at a time: a whole-package build also compiles swift-argument-parser's manual
# plugin, which fails to link against the Command Line Tools' PackagePlugin.
app: vendor .build/AppIcon.icns
	swift build -c release --product Voice
	swift build -c release --product voice-check
	swift build -c release --product voice-tools
	swift build -c release --product voice-serve
	rm -rf $(APP) && mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources $(APP)/Contents/Frameworks
	cp .build/release/Voice .build/release/voice-check .build/release/voice-tools .build/release/voice-serve $(APP)/Contents/MacOS/
	cp Info.plist $(APP)/Contents/
	cp ../experiments/models.json ../experiments/system-prompt.txt $(APP)/Contents/Resources/
	cp $(MODELS)/silero_vad.onnx $(MODELS)/smart-turn-v3.2-cpu.onnx $(APP)/Contents/Resources/
	cp $(ORT)/lib/libonnxruntime.1.dylib $(APP)/Contents/Frameworks/
	# Microsoft's signature on this library holds two times 181 seconds apart, and codesign --force stops on them
	# ("timestamps differ by 181 seconds - check your system clock"), so that signature comes off first.
	codesign --remove-signature $(APP)/Contents/Frameworks/libonnxruntime.1.dylib
	$(CODESIGN) $(APP)/Contents/Frameworks/libonnxruntime.1.dylib
	cp .build/AppIcon.icns $(APP)/Contents/Resources/
	$(CODESIGN) $(APP)/Contents/MacOS/voice-check
	$(CODESIGN) $(APP)/Contents/MacOS/voice-tools
	$(CODESIGN) $(APP)/Contents/MacOS/voice-serve
	$(CODESIGN) $(APP)
	test -f $(APP)/Contents/Resources/AppIcon.icns
	[ "$$(plutil -extract CFBundleIconFile raw $(APP)/Contents/Info.plist)" = AppIcon ]

# The app icon is board V20's 1024 export (design/README.md), scaled to the images of an .icns with
# Apple's own sips and iconutil; the two checks that end the app target fail a build without it.
# The 16 and 32 px images at 1x are left out: iconutil stores those two in an older format that the
# Mac reads back with a yellow strip along the bottom of a square that is opaque to its edges (macOS
# 26.5). Without them the Mac scales the 32 and 64 px images down, which it draws cleanly.
.build/AppIcon.icns: Icon/AppIcon.png
	rm -rf .build/AppIcon.iconset && mkdir -p .build/AppIcon.iconset
	for s in 16 32 128 256 512; do \
		if [ $$s -ge 128 ]; then sips -z $$s $$s $< --out .build/AppIcon.iconset/icon_$${s}x$${s}.png >/dev/null || exit 1; fi; \
		sips -z $$((s * 2)) $$((s * 2)) $< --out .build/AppIcon.iconset/icon_$${s}x$${s}@2x.png >/dev/null || exit 1; \
	done
	iconutil -c icns .build/AppIcon.iconset -o $@
	rm -rf .build/AppIcon.iconset

install:
	@if [ "$$(sw_vers -productVersion | cut -d. -f1)" -lt 26 ]; then \
		echo "Voice needs macOS 26 or later; this Mac runs macOS $$(sw_vers -productVersion)."; exit 1; fi
	$(MAKE) app
	pkill -x Voice || true
	rm -rf ~/Applications/Voice.app
	mkdir -p ~/Applications
	cp -R $(APP) ~/Applications/
	# Downloads FluidAudio's voice models (about 1.5 GB the first time) and loads each as Voice, so the Neural
	# Engine's first compile lands in Voice's own cache now, not at launch or in a first reply. A failure stops here.
	~/Applications/Voice.app/Contents/MacOS/Voice --prepare-voices
	$(MAKE) cli-install
	open ~/Applications/Voice.app

# The voice command an attached app runs (docs/voice-layer-apps.md, "Attach an app"), on the PATH as BIN/voice.
# Built as voice-cli: Voice's own binary would share the name voice on a case-insensitive disk. It holds no grant
# (Voice.app owns the microphone), so the linker's ad hoc signature is enough and no identity is read. The package
# names the vendored FluidAudio, so it is fetched first; the models and ONNX Runtime are not needed.
BIN ?= $(HOME)/.local/bin
cli-install: $(FLUID)/Package.swift
	swift build -c release --product voice-cli
	mkdir -p "$(BIN)"
	cp .build/release/voice-cli "$(BIN)/voice"

# The headless Voice Layer on a server (docs/voice-serve.md): the app bundle without the voices or a window, and a
# LaunchAgent that keeps voice-serve running on loopback. Reaching it from another device is the installer's choice.
SERVE_PORT ?= 7350
SERVE_AGENT := $(HOME)/Library/LaunchAgents/com.revvu.voice-serve.plist
server-install:
	@if [ "$$(sw_vers -productVersion | cut -d. -f1)" -lt 26 ]; then \
		echo "Voice needs macOS 26 or later; this Mac runs macOS $$(sw_vers -productVersion)."; exit 1; fi
	$(MAKE) app
	launchctl bootout gui/$$(id -u)/com.revvu.voice-serve 2>/dev/null || true
	rm -rf ~/Applications/Voice.app
	mkdir -p ~/Applications ~/Library/LaunchAgents ~/Library/Logs
	cp -R $(APP) ~/Applications/
	sed -e "s|@HOME@|$(HOME)|g" -e "s|@PORT@|$(SERVE_PORT)|g" voice-serve.plist > $(SERVE_AGENT)
	plutil -lint $(SERVE_AGENT)
	launchctl bootstrap gui/$$(id -u) $(SERVE_AGENT)
	launchctl kickstart -k gui/$$(id -u)/com.revvu.voice-serve

# The test product is built on its own for the same reason as the app, then swift test runs it.
# voice-tools is built too: ToolServerTests runs it as Claude Code does; voice-cli too: VoiceCommandTests runs it;
# and voice-serve: VoiceServeTests sends it requests.
test: vendor
	swift build --product voice-tools
	swift build --product voice-cli
	swift build --product voice-serve
	swift build --product VoicePackageTests $(TESTING_FLAGS)
	swift test --skip-build $(TESTING_FLAGS)

# FluidAudio 0.18.4 is vendored: SwiftPM's download of its prebuilt NemoTextProcessing.xcframework hangs,
# so the xcframework is fetched with curl and the manifest points at the local copy.
vendor: $(FLUID)/Package.swift $(ORT)/lib/libonnxruntime.1.dylib $(MODELS)/silero_vad.onnx $(MODELS)/smart-turn-v3.2-cpu.onnx

$(FLUID)/Package.swift:
	rm -rf $(FLUID) && mkdir -p vendor
	git -c advice.detachedHead=false clone -q --depth 1 --branch v0.18.4 https://github.com/FluidInference/FluidAudio.git $(FLUID)
	curl -fsSL -o vendor/nemo.zip https://github.com/FluidInference/text-processing-rs/releases/download/v0.3.4/NemoTextProcessing.xcframework.zip
	cd vendor && unzip -q -o nemo.zip -d FluidAudio && rm nemo.zip
	for f in $(FLUID)/Package*.swift; do perl -0pi -e 's/url:\s*"[^"]+NemoTextProcessing[^"]*",\s*checksum:\s*"[^"]+"/path: "NemoTextProcessing.xcframework"/' "$$f"; done

# The NuGet package holds the library (install name @rpath/libonnxruntime.1.dylib) and the C headers; Package.swift
# links against this copy and the app bundle carries it in Contents/Frameworks.
$(ORT)/lib/libonnxruntime.1.dylib:
	rm -rf $(ORT) && mkdir -p $(ORT)/lib $(ORT)/include
	curl -fsSL -o vendor/ort.nupkg $(ORT_NUPKG)
	echo "$(ORT_SHA)  vendor/ort.nupkg" | shasum -a 256 -c -
	unzip -q -o -j vendor/ort.nupkg runtimes/osx-arm64/native/libonnxruntime.dylib -d $(ORT)/lib
	unzip -q -o -j vendor/ort.nupkg 'build/native/include/*' LICENSE -d $(ORT)/include
	rm vendor/ort.nupkg
	mv $(ORT)/lib/libonnxruntime.dylib $(ORT)/lib/libonnxruntime.1.dylib
	ln -s libonnxruntime.1.dylib $(ORT)/lib/libonnxruntime.dylib

$(MODELS)/silero_vad.onnx:
	mkdir -p $(MODELS)
	curl -fsSL -o $@.part $(SILERO_URL)
	echo "$(SILERO_SHA)  $@.part" | shasum -a 256 -c -
	mv $@.part $@

$(MODELS)/smart-turn-v3.2-cpu.onnx:
	mkdir -p $(MODELS)
	curl -fsSL -o $@.part $(SMART_TURN_URL)
	echo "$(SMART_TURN_SHA)  $@.part" | shasum -a 256 -c -
	mv $@.part $@
