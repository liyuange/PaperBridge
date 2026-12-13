#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export PYINSTALLER_CONFIG_DIR="$PWD/build/pyi-cache"
export MACOSX_DEPLOYMENT_TARGET=14.0
export PYTHONHASHSEED=0
build/release-env/bin/python3 -I -m PyInstaller --noconfirm --clean \
    --onedir --noupx --name pb-engine --target-arch arm64 --log-level WARN \
    --specpath build --distpath build/dist --workpath build/frozen \
    --exclude-module tkinter --exclude-module pydoc --exclude-module unittest \
    --exclude-module setuptools --exclude-module pip --exclude-module test \
    src/engine.py
