#!/bin/bash
# Use a pinned, relocatable macOS runtime, independent of the builder's SDK.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
url='https://github.com/astral-sh/python-build-standalone/releases/download/20261211/cpython-3.13.18%2B20261211-aarch64-apple-darwin-pgo%2Blto-full.tar.zst'
digest=7fd2e4d0fee46ba2d4d4d26aae9259fb3934a6da412c6e8bb4978eec3fea486b
archive=build/portable.tar.zst
if [[ ! -f "$archive" ]]; then
    curl --proto '=https' --proto-redir '=https' --fail --location --retry 2 -sS "$url" -o "$archive.part"
    mv "$archive.part" "$archive"
fi
echo "$digest  $archive" | shasum -a 256 --check
mkdir -p build/portable
zstd -dqf "$archive" -o build/portable.tar
tar -xf build/portable.tar -C build/portable python/install python/licenses python/PYTHON.json
build/portable/python/install/bin/python3 -I -m venv --clear build/release-env
build/release-env/bin/python3 -I -m pip install --disable-pip-version-check --only-binary=:all: --no-cache-dir -r packaging/requirements.txt
