#!/bin/bash
# Run on macOS with Disk Arbitration. Never launch or pair a GUI in CI.
set -euo pipefail
cd "$(dirname "$0")/.."
stage="$(mktemp -d /tmp/pb-mount.XXXXXXXX)"
mount="$stage/mounted"
mkdir "$mount" "$stage/installed"
cleanup() {
    if [[ -e "$mount/PaperBridge.app" ]]; then
        hdiutil detach "$mount" || return
    fi
    rm -rf "$stage"
}
trap cleanup EXIT
version="$(plutil -extract CFBundleShortVersionString raw src/Info.plist)"
name="PaperBridge-$version-arm64.dmg"
(cd build && shasum -a 256 --check "$name.sha256")
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$mount" "build/$name"
test "$(readlink "$mount/Applications")" = /Applications
test -s "$mount/Readme.txt"
app="$stage/installed/PaperBridge.app"
ditto --norsrc --noextattr "$mount/PaperBridge.app" "$app"
hdiutil detach "$mount"
codesign --verify --deep --strict --verbose=2 "$app"
cmp "$app/Contents/Info.plist" src/Info.plist
/usr/bin/python3 -I -B tests/packaged.py "$app"
/usr/bin/swiftc -swift-version 5 -target arm64-apple-macos14.0 -module-cache-path "$PWD/swift-cache" src/Language.swift src/Transfers.swift src/Updates.swift src/Store.swift tests/Smoke.swift -o "$app/Contents/MacOS/Smoke"
"$app/Contents/MacOS/Smoke"
