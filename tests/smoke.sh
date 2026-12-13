#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p swift-cache
sandbox="$(mktemp -d /tmp/PBSmoke.XXXXXXXX)"
trap 'rm -rf "$sandbox"' EXIT
test -s build/PaperBridge-Mac.zip || ./build.sh
ditto -x -k build/PaperBridge-Mac.zip "$sandbox"
app="$sandbox/PaperBridge.app"
codesign --verify --deep --strict --verbose=2 "$app"
test -x "$app/Contents/MacOS/PaperBridge"
test -x "$app/Contents/Resources/Engine/askpass"
test -s "$app/Contents/Resources/PaperBridge.icns"
cmp LICENSE "$app/Contents/Resources/LICENSE"
cmp src/Info.plist "$app/Contents/Info.plist"
for lang in en zh-Hans; do
    cmp "src/$lang.lproj/ServicesMenu.strings" "$app/Contents/Resources/$lang.lproj/ServicesMenu.strings"
    cmp "src/$lang.lproj/InfoPlist.strings" "$app/Contents/Resources/$lang.lproj/InfoPlist.strings"
done
for source in src/*.py src/askpass; do
    cmp "$source" "$app/Contents/Resources/Engine/$(basename "$source")"
done
/usr/bin/swiftc -swift-version 5 -target arm64-apple-macos14.0 -module-cache-path "$PWD/swift-cache" src/Language.swift src/Transfers.swift src/Updates.swift src/Store.swift tests/Smoke.swift -o "$app/Contents/MacOS/Smoke"
"$app/Contents/MacOS/Smoke"
