#!/usr/bin/env bash
# Fetch OpenSuperWhisper v0.15.5 and build what its core package needs, without Xcode.
#
# OpenSuperWhisperCore links two binary targets that are not in git (Binaries/OSWNative.xcframework and
# Binaries/SherpaOnnx.xcframework); its Scripts/build-native.sh builds them, but needs Xcode (cmake -G Xcode,
# xcodebuild -create-xcframework), and the server has only the Command Line Tools. This script does the same
# steps by hand: the same libwhisper/ configure, but with the Makefile generator and arm64 only, the same
# libtool merge and module map, and the xcframework Info.plist written directly. The transcription path the
# bench measures (FluidAudio) never calls whisper or llama; they only have to link.
#
# FluidAudio 0.18.3, which the core pins by URL, is reached through a SwiftPM mirror (osw-ref's
# .swiftpm/configuration/mirrors.json) to a local git repo whose NemoTextProcessing binary target points at a
# local copy: SwiftPM's download of that xcframework hangs on this server (see swift/sttbench/Makefile).
# None of this edits a tracked file of the OpenSuperWhisper checkout: `git -C vendor/OpenSuperWhisper diff v0.15.5`
# stays empty (Binaries/ is gitignored there).
#
# Run from experiments/dictation/osw-ref/. Everything lands in vendor/ (gitignored).
set -euo pipefail
cd "$(dirname "$0")"
HERE="$PWD"
V="$HERE/vendor"
OSW="$V/OpenSuperWhisper"
mkdir -p "$V"

if [ ! -d "$OSW" ]; then
  git -c advice.detachedHead=false clone -q --depth 1 --branch v0.15.5 https://github.com/my-monkeys/OpenSuperWhisper.git "$OSW"
  git -C "$OSW" submodule update --init --depth 1 libwhisper/whisper.cpp libwhisper/llama.cpp
fi

CMAKE=(uvx --from cmake==4.5.1 cmake)
WORK="$V/build-native"
OUT="$OSW/OpenSuperWhisperCore/Binaries"
mkdir -p "$WORK" "$OUT"

# --- OSWNative.xcframework: whisper + llama + one shared ggml (build-native.sh's build_slice, macOS arm64) ---
if [ ! -d "$OUT/OSWNative.xcframework" ]; then
  "${CMAKE[@]}" -S "$OSW/libwhisper" -B "$WORK/macos" -G "Unix Makefiles" -DCMAKE_BUILD_TYPE=Release \
    -DBUILD_SHARED_LIBS=OFF -DGGML_NATIVE=OFF -DGGML_OPENMP=OFF -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON \
    -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 > "$WORK/macos.log" 2>&1
  "${CMAKE[@]}" --build "$WORK/macos" --config Release --target whisper llama -j 8 >> "$WORK/macos.log" 2>&1
  libs=()
  for name in ggml ggml-base ggml-blas ggml-cpu ggml-metal llama whisper; do
    libs+=("$(find "$WORK/macos" -name "lib$name.a" -type f | head -1)")
  done
  libtool -static -no_warning_for_no_symbols -o "$WORK/libOSWNative.a" "${libs[@]}"

  X="$OUT/OSWNative.xcframework"
  H="$X/macos-arm64/Headers/OSWNative"
  mkdir -p "$H"
  cp "$WORK/libOSWNative.a" "$X/macos-arm64/"
  HEADERS="whisper.cpp/include/whisper.h llama.cpp/include/llama.h
    whisper.cpp/ggml/include/ggml.h whisper.cpp/ggml/include/ggml-alloc.h
    whisper.cpp/ggml/include/ggml-backend.h whisper.cpp/ggml/include/ggml-cpu.h
    whisper.cpp/ggml/include/ggml-metal.h whisper.cpp/ggml/include/ggml-blas.h
    whisper.cpp/ggml/include/ggml-opt.h whisper.cpp/ggml/include/gguf.h"
  {
    echo "module OSWNative {"
    for h in $HEADERS; do cp "$OSW/libwhisper/$h" "$H/"; echo "    header \"$(basename "$h")\""; done
    echo "    export *"
    echo "    link \"c++\""
    echo "    link framework \"Accelerate\""
    echo "    link framework \"Metal\""
    echo "    link framework \"Foundation\""
    echo "}"
  } > "$H/module.modulemap"
  python3 "$HERE/xcframework-plist.py" "$X" macos-arm64 libOSWNative.a
fi

# --- SherpaOnnx.xcframework: the vendored sherpa-onnx library, module map under Headers/sherpa_onnx/ ---
if [ ! -d "$OUT/SherpaOnnx.xcframework" ]; then
  "$OSW/Scripts/fetch-sherpa.sh"
  SHERPA="$OSW/vendor/sherpa-onnx.xcframework/macos-arm64_x86_64"
  X="$OUT/SherpaOnnx.xcframework"
  mkdir -p "$X/macos-arm64_x86_64/Headers/sherpa_onnx"
  cp "$SHERPA/libsherpa-onnx.a" "$X/macos-arm64_x86_64/"
  cp -R "$SHERPA/Headers/sherpa-onnx" "$X/macos-arm64_x86_64/Headers/"
  cat > "$X/macos-arm64_x86_64/Headers/sherpa_onnx/module.modulemap" <<'EOF'
module sherpa_onnx {
    header "../sherpa-onnx/c-api/c-api.h"
    link "c++"
    export *
}
EOF
  python3 "$HERE/xcframework-plist.py" "$X" macos-arm64_x86_64 libsherpa-onnx.a
fi

# --- FluidAudio 0.18.3 as a local git repo, its NemoTextProcessing binary target pointed at a local copy ---
FA="$V/FluidAudio-0.18.3"
if [ ! -d "$FA" ]; then
  git -c advice.detachedHead=false clone -q --depth 1 --branch v0.18.3 https://github.com/FluidInference/FluidAudio.git "$FA"
  url="$(perl -0ne 'print $1 if /url:\s*"([^"]+NemoTextProcessing[^"]*)"/' "$FA/Package.swift")"
  curl -fsSL -o "$V/nemo.zip" "$url"
  (cd "$V" && unzip -q -o nemo.zip -d "$FA" && rm nemo.zip)
  for f in "$FA"/Package*.swift; do
    perl -0pi -e 's/url:\s*"[^"]+NemoTextProcessing[^"]*",\s*checksum:\s*"[^"]+"/path: "NemoTextProcessing.xcframework"/' "$f"
  done
  git -C "$FA" add -A
  git -C "$FA" -c user.name=bench -c user.email=bench@localhost commit -qm "local NemoTextProcessing"
  git -C "$FA" tag -f 0.18.3
fi
# One log line, off unless OSWREF_LOG_SAMPLES is set: how many samples OpenSuperWhisper hands FluidAudio,
# which shows whether its edge padding ran (FluidAudio's transcription is otherwise unchanged).
F="$FA/Sources/FluidAudio/ASR/Parakeet/SlidingWindow/TDT/AsrManager.swift"
if ! grep -q OSWREF_LOG_SAMPLES "$F"; then
  perl -0pi -e 's/(        let shouldEmitProgress = audioSamples.count > ASRConstants.maxModelSamples\n)/        if ProcessInfo.processInfo.environment["OSWREF_LOG_SAMPLES"] != nil {\n            FileHandle.standardError.write(Data("oswref: FluidAudio AsrManager.transcribe received \\(audioSamples.count) samples\\n".utf8))\n        }\n$1/' "$F"
  grep -q OSWREF_LOG_SAMPLES "$F"
  git -C "$FA" -c user.name=bench -c user.email=bench@localhost commit -qam "log the sample count when OSWREF_LOG_SAMPLES is set"
  git -C "$FA" tag -f 0.18.3
fi
mkdir -p "$HERE/.swiftpm/configuration"
cat > "$HERE/.swiftpm/configuration/mirrors.json" <<EOF
{
  "object": [
    { "mirror": "$FA", "original": "https://github.com/FluidInference/FluidAudio.git" }
  ],
  "version": 1
}
EOF

echo "OpenSuperWhisper checkout diff against v0.15.5 (must be empty):"
git -C "$OSW" diff v0.15.5 --stat
echo "setup done"
