"""Write an xcframework's Info.plist for one macOS library slice (what xcodebuild -create-xcframework writes).

Usage: xcframework-plist.py <xcframework dir> <library identifier> <library file name>
The identifier names the architectures: macos-arm64 or macos-arm64_x86_64.
"""
import plistlib
import sys
from pathlib import Path

xcf, ident, lib = sys.argv[1:4]
archs = ident.removeprefix("macos-").split("_x86_64")[0].split("_")
if ident.endswith("x86_64"):
    archs.append("x86_64")
plist = {
    "AvailableLibraries": [{
        "LibraryIdentifier": ident,
        "LibraryPath": lib,
        "HeadersPath": "Headers",
        "SupportedArchitectures": archs,
        "SupportedPlatform": "macos",
    }],
    "CFBundlePackageType": "XFWK",
    "XCFrameworkFormatVersion": "1.0",
}
(Path(xcf) / "Info.plist").write_bytes(plistlib.dumps(plist))
