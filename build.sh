#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build swift-cache
out="$PWD/build/PaperBridge.app"
if [[ -L build || -L "$out" || -L build/PaperBridge-Mac.zip ]]; then
    echo 'Choose a local build directory without symbolic links.' >&2
    exit 1
fi
stage="$(mktemp -d /tmp/PaperBridge-build.XXXXXXXX)"
trap 'rm -rf "$stage"' EXIT
app="$stage/PaperBridge.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/Engine"
/usr/bin/swiftc -swift-version 5 -target arm64-apple-macos14.0 -module-cache-path "$PWD/swift-cache" src/*.swift -o "$app/Contents/MacOS/PaperBridge"
cp -X src/Info.plist "$app/Contents/"
for lang in en zh-Hans; do
    dest="$app/Contents/Resources/$lang.lproj"
    mkdir -p "$dest"
    cp -X "src/$lang.lproj/InfoPlist.strings" "$dest/"
    /usr/bin/plutil -lint "$dest/InfoPlist.strings"
done
/usr/bin/swiftc -swift-version 5 -module-cache-path "$PWD/swift-cache" art/icon.swift -o "$stage/icon"
"$stage/icon" "$stage"
cp -X "$stage/PaperBridge.icns" LICENSE "$app/Contents/Resources/"
cp -X src/{askpass_main,books,bridge_core,discovery,engine,handoff,ink,ko_tasks,return_pdf,shelf}.py src/askpass "$app/Contents/Resources/Engine/"
chmod 755 "$app/Contents/MacOS/PaperBridge" "$app/Contents/Resources/Engine/askpass"
/usr/bin/plutil -lint "$app/Contents/Info.plist"
/usr/bin/codesign --force --sign - --timestamp=none --identifier local.paperbridge.rm2 "$app"
/usr/bin/codesign --verify --deep --strict --verbose=2 "$app"
/usr/bin/ditto -c -k --norsrc --noextattr --keepParent "$app" "$stage/PaperBridge-Mac.zip"
# Replace the generated bundle as a unit to avoid carrying over stale resources.
if [[ -e "$out" ]]; then mv "$out" "$stage/previous"; fi
if ! /usr/bin/ditto --norsrc --noextattr "$app" "$out" ||
   ! /usr/bin/codesign --verify --deep --verbose=2 "$out"; then
    if [[ -e "$out" ]]; then mv "$out" "$stage/incomplete"; fi
    if [[ -e "$stage/previous" ]]; then mv "$stage/previous" "$out"; fi
    exit 1
fi
mv "$stage/PaperBridge-Mac.zip" build/
