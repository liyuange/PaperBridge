#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# -eq 0 ]]; then
    ./build.sh
    ./packaging/runtime.sh
    ./packaging/freeze.sh
elif [[ "$1" != "--prepared" ]]; then
    exit 2
fi
stage="$(mktemp -d /tmp/pb-release.XXXXXXXX)"
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/volume"
ditto -x -k build/PaperBridge-Mac.zip "$stage/volume"
app="$stage/volume/PaperBridge.app"
resources="$app/Contents/Resources"
mv "$resources/Engine" "$stage/sources"
ditto --norsrc --noextattr build/dist/pb-engine "$resources/Engine"
ditto --norsrc --noextattr build/portable/python/licenses "$resources/Notices"
cp -X build/release-env/lib/python3.13/site-packages/pyinstaller-*.dist-info/licenses/COPYING.txt "$resources/Notices/PyInstaller.txt"
cp -X packaging/Readme.txt "$stage/volume/Readme.txt"
ln -s /Applications "$stage/volume/Applications"
/usr/bin/codesign --force --sign - --timestamp=none --identifier local.paperbridge.rm2 "$app"
/usr/bin/codesign --verify --deep --strict --verbose=2 "$app"
/usr/bin/python3 -I -B tests/packaged.py "$app"
version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
name="PaperBridge-$version-arm64.dmg"
# No filesystem mount required for either the builder or the checksum.
hdiutil makehybrid -hfs -hfs-volume-name PaperBridge -o "$stage/volume.dmg" "$stage/volume"
hdiutil convert "$stage/volume.dmg" -format UDZO -o "$stage/$name"
hdiutil verify "$stage/$name"
if [[ -n "$stage" && -n "$name" ]]; then
    ditto -c -k --norsrc --noextattr --keepParent "$app" "$stage/standalone.zip"
    mv "$stage/standalone.zip" build/standalone.zip
    mv "$stage/$name" "build/$name"
fi
(cd build && shasum -a 256 "$name" > "$name.sha256" && cat "$name.sha256")
