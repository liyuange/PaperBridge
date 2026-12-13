# Contributing to PaperBridge

Start with [the setup guide](README.md) to see which parts depend on a specific tablet or firmware. The test suite runs on a Mac without a tablet, account or network connection.

## Before opening a pull request

1. Reproduce the issue with a synthetic document or add a failing test under `tests/`.
2. Keep tablet commands narrowly scoped. Preserve strict host verification, explicit destinations and the rule that an uncertain upload needs human review.
3. Run the three checks below on Apple Silicon. Note your macOS and Swift versions in the pull request.
4. Describe any device test separately, including the model, firmware and whether USB was connected. If the change only has offline coverage, say so.

```sh
/usr/bin/python3 -I -B -m unittest discover -s tests -v
./build.sh
./tests/smoke.sh
```

## Standalone release

On an Apple Silicon Mac with Xcode Command Line Tools and `zstd`, run `./packaging/dmg.sh` followed by `./tests/mount.sh`. The first command builds the app and downloads a checksum-pinned CPython distribution with its licenses. PyInstaller runs in a separate build environment. Source builds via `./build.sh` use the system Python instead.

The second command requires Disk Arbitration. It mounts the image read-only, checks the Applications link, copies the bundle to a temporary directory, ejects the image, verifies the signature and runs offline tests against the copy. Only ship a tested image and its matching SHA-256 file. Check the release against a fresh Mac and a real tablet when available.

## Languages and screenshots

Keep English and Simplified Chinese text together in the Swift views and store. For transfer events, send a stable code and the original filename from Python and add both translations in `src/Language.swift`. This lets existing activity entries change languages without modifying document titles.

Run `./tests/preview.sh` on a Mac to render all five pages and all three USB setup steps in both languages with sample data. Use `build/en-sync.png` and `build/en-books.png` for `docs/sync.png` and `docs/koreader.png`. The renderer opens no tablet connection and never starts the sync timer.

## Where to work

| Area | Files |
| --- | --- |
| Window, menu bar, connection settings and session | `src/main.swift`, `src/Views.swift`, `src/Store.swift` |
| Language preferences, activity messages and system prompts | `src/Language.swift`, `src/*.lproj/InfoPlist.strings` |
| Finder selection, progress messages and response decoding | `src/Transfers.swift`, `src/progress.py` |
| Optional GitHub release checks | `src/Updates.swift` |
| USB pairing and local hostname lookup | `src/discovery.py` |
| Request routing, SSH handoff and PDF imports | `src/engine.py`, `src/handoff.py`, `src/askpass`, `src/bridge_core.py` |
| Annotated PDF snapshots | `src/return_pdf.py` |
| KOReader jobs, original document packages and rendered copies | `src/ko_tasks.py`, `src/books.py`, `src/shelf.py`, `src/ink.py` |
| Generated app icon | `art/icon.swift` |

Use fictional addresses, names and content in fixtures. Never attach passwords, host keys, SSH logs, real documents, state databases or screenshots of the tablet's license page. For ordinary bug reports include the visible error, the smallest reproduction and expected result. For security concerns see [SECURITY.md](SECURITY.md).
