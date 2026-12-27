"""Strip argmax-oss-swift's CLI (the only user of swift-argument-parser) from the vendored manifests.

swift-argument-parser's command plugin fails to link against the Command Line Tools 6.3.3 PackagePlugin
library (undefined PackageManager.BuildParameters.init), and SwiftPM builds every plugin in the graph.
The WhisperKit library itself does not use argument-parser.
"""
import re
import sys
from pathlib import Path

for p in Path(sys.argv[1]).glob("Package*.swift"):
    s = p.read_text()
    s = re.sub(r',?\s*\.executable\(\s*name: "[^"]+",\s*targets: \["ArgmaxCLI"\]\s*\)', "", s)
    s = re.sub(r'\s*\.package\(url: "https://github.com/apple/swift-argument-parser.git"[^)]*\),', "", s)
    s = re.sub(r',?\s*\.executableTarget\(\s*name: "ArgmaxCLI",.*?BUILD_SERVER_CLI"\)\]\s*:\s*\[\]\)\s*\)', "", s, flags=re.S)
    assert "ArgumentParser" not in s and "argmax-cli" not in s, p
    p.write_text(s)
    print("patched", p.name)
