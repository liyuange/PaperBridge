#!/bin/bash
# Render fictional demo data without opening a connection or reading the Keychain.
set -euo pipefail
cd "$(dirname "$0")/.."
test -s build/PaperBridge.app/Contents/Resources/PaperBridge.icns || ./build.sh
/usr/bin/swiftc -swift-version 5 -target arm64-apple-macos14.0 -module-cache-path "$PWD/swift-cache" \
    src/Language.swift src/Transfers.swift src/Updates.swift src/Store.swift src/Views.swift tests/Render.swift -o build/Preview
./build/Preview
