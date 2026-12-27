# Build sttbench into a signed .app bundle: Apple's recognisers refuse a bare binary.
# Both Swift dependencies are vendored (vendor/ is gitignored; `make` fetches them), because on the server
# SwiftPM's download of FluidAudio's prebuilt NemoTextProcessing.xcframework hangs, and WhisperKit's CLI
# pulls in swift-argument-parser, whose plugin fails to link with the Command Line Tools 6.3.3.
APP = .build/sttbench.app
all: vendor/FluidAudio vendor/argmax-oss-swift
	swift build -c release
	mkdir -p $(APP)/Contents/MacOS
	cp .build/release/sttbench $(APP)/Contents/MacOS/sttbench
	cp Info.plist $(APP)/Contents/Info.plist
	codesign --force --sign - $(APP)

vendor/FluidAudio:
	mkdir -p vendor
	git -c advice.detachedHead=false clone -q --depth 1 --branch v0.18.4 https://github.com/FluidInference/FluidAudio.git vendor/FluidAudio
	curl -fsSL -o vendor/nemo.zip https://github.com/FluidInference/text-processing-rs/releases/download/v0.3.4/NemoTextProcessing.xcframework.zip
	cd vendor && unzip -q -o nemo.zip -d FluidAudio && rm nemo.zip
	for f in vendor/FluidAudio/Package*.swift; do perl -0pi -e 's/url:\s*"[^"]+NemoTextProcessing[^"]*",\s*checksum:\s*"[^"]+"/path: "NemoTextProcessing.xcframework"/' "$$f"; done

vendor/argmax-oss-swift:
	mkdir -p vendor
	git -c advice.detachedHead=false clone -q --depth 1 --branch v1.1.1 https://github.com/argmaxinc/argmax-oss-swift.git vendor/argmax-oss-swift
	rm -f vendor/argmax-oss-swift/Package.resolved
	python3 vendor-patch-argmax.py vendor/argmax-oss-swift
