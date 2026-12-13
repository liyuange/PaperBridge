# PaperBridge · 纸桥

[Download for Mac](https://github.com/liyuange/PaperBridge/releases/latest) · [中文使用指南](docs/guide.zh-CN.md) · [Build](#build-on-a-mac) · [Pair your tablet](#pair-your-tablet) · [Security](SECURITY.md)

Send a PDF from your Mac to **reMarkable 2**, write on it, then bring the annotated PDF back over Wi-Fi. PaperBridge is a native macOS menu bar app. Transfers run over your local network without a Connect subscription.

You can also copy a book from **My files** into **KOReader** by title. For a PDF, choose the original or a copy with your handwritten notes.

![The Sync tab showing file 2 of 3 at 64 percent, the PDF drop area and recent transfers](docs/sync.png)

*The screenshots use sample documents and an example network address.*

**Language** · Use the globe menu at the bottom of the sidebar to switch between **English** and **简体中文**. You can switch before pairing or during a transfer. PaperBridge starts in Simplified Chinese if Chinese is the first language on your Mac, and in English otherwise. It remembers your choice.

## What gets copied

| Action | Source | Destination |
| --- | --- | --- |
| Send a PDF | `~/reMarkable/Inbox` | My files root on the tablet |
| Export saved handwriting | A previously sent PDF or a selection in My files | `~/reMarkable/Annotated` on the Mac |
| Send a book | `~/reMarkable/KOReader` | `/home/root/books` on the tablet |
| Copy an original | PDF or EPUB in My files | `/home/root/books/My files` |
| Copy a PDF with ink | Rendered PDF from My files | `/home/root/books/Annotated` |

The Mac keeps the original. Each changed export becomes a separate snapshot. Deletions do not propagate, and KOReader highlights do not merge back into My files. Content in My files may still sync through the tablet’s own cloud account.

## Install on a Mac

[Download the Apple Silicon DMG and its SHA-256 checksum](https://github.com/liyuange/PaperBridge/releases/latest). Quit any running copy with **⌘Q**. Open the disk image, drag **PaperBridge** into **Applications**, eject the image and open the installed copy. The DMG includes the sync engine and its Python runtime. No developer tools are required to run it.

This is an independent, ad hoc signed build without Apple notarization. macOS may block it on first launch. Check the source and checksum before opening it. You can also [build locally](#build-on-a-mac). An upgrade may prompt for Keychain access again.

### Requirements

- Apple Silicon Mac running macOS 14 or later with the built-in OpenSSH tools.
- reMarkable 2, a USB data cable for initial pairing, and a trusted private Wi-Fi network. The tablet needs wireless SSH. Native library functions also need its USB web interface to stay reachable.
- Optional [KOReader](https://github.com/koreader/koreader) installation and an existing directory at `/home/root/books`. The app does not install software on the tablet.

**Compatibility** · Development builds were tested on a reMarkable 2 running **3.29.1.0**. The native library interface and Wi-Fi availability during sleep can change with firmware. Other reMarkable models and Intel Macs are untested.

## Build on a Mac

The lightweight source build uses Swift and `/usr/bin/python3` (3.9+) from Xcode Command Line Tools. If the command line tools are missing, run `xcode-select --install` and complete the installer. Then run these commands in Terminal.

```sh
git clone https://github.com/liyuange/PaperBridge.git
cd PaperBridge
./build.sh
open build/PaperBridge.app
```

The script compiles Swift, renders the icon from source, bundles the Python engine and verifies the local signature. The app is ad hoc signed and has no Apple notarization. The generated app and local ZIP stay in `build/`. No package manager or hosted service is required.

## Pair your tablet

If you already use PaperBridge, keep your current pairing. On a new Mac the setup assistant opens automatically. You can reopen it under **Connection → USB Setup**.

1. **USB cable.** Unlock your reMarkable 2, connect it directly with a USB data cable and join the same private Wi-Fi on both devices. Click **Detect USB** if you connected the cable after launch.
2. **Identity.** Confirm that you recognize the connected tablet and check the displayed fingerprint. Stop if a previous fingerprint differs. Enter the tablet SSH password from **Settings → Help → Copyrights and licenses → GPLv3 Compliance**. Choose **Get Wi-Fi Address**. If wireless SSH is off, first tick **Enable wireless SSH on the tablet**, then **Enable and Get Address**. This persistent setting lets other devices on your network attempt a root login. Use it only on trusted networks.
3. **Wi-Fi.** With the cable still attached, enable **USB web interface** in the tablet’s Storage settings. Close any browser tab showing the USB library, unplug the cable and click **Verify over Wi-Fi**. PaperBridge checks the same host key and reads the library. The verification itself uploads nothing. The optional Keychain setting remembers the password on this Mac.

![USB Setup detects a directly connected reMarkable before asking for its password](docs/setup.png)

### If the address changes

Use **Connection → Find Tablet**. After a connectivity failure, PaperBridge can also look up the paired tablet’s local hostname automatically. It only tries a unique private IPv4 address and verifies the SSH identity, wireless address and library before updating the saved address. It never scans a subnet. You can turn this lookup off in Connection. If the tablet does not advertise its name, reconnect the cable and use **USB Setup**, or enter the new address manually. A changed host key stops the connection.

<details>
<summary>Manual pairing with Terminal</summary>

Choose **Manual Settings** in the assistant to enter an address directly.

1. Wake and unlock the tablet. Connect it directly to the Mac over USB. Find the **tablet SSH password** under **Settings → Help → Copyrights and licenses → GPLv3 Compliance**.
2. In Terminal, run `ssh -F /dev/null root@10.11.99.1`. Verify the connected device and host fingerprint before accepting the key. Enter the tablet password when prompted. After login, type `exit`. **Stop on any host key mismatch.** PaperBridge checks the USB key again over Wi-Fi.
3. Wireless SSH allows other devices on the network to attempt a root login. Only on a trusted private network, run the following commands from the Mac while USB is connected. Note the address after `inet` and before the slash.

   ```sh
   ssh -F /dev/null -o StrictHostKeyChecking=yes root@10.11.99.1 rm-ssh-over-wlan on
   ssh -F /dev/null -o StrictHostKeyChecking=yes root@10.11.99.1 'ip -4 addr show wlan0'
   ```

4. Enable **USB web interface** in the tablet's Storage settings. Check that [the USB library](http://10.11.99.1) loads, close that browser page, then unplug USB. Keep the tablet awake for the first transfer.
5. In **Connection**, enter the tablet's Wi-Fi IPv4 address and SSH password. Click **Connect**. The optional Keychain setting saves the password on this Mac. A successful Keychain read is reused during the current session. Quit with **⌘Q** to end the session.

</details>

### Turn off wireless SSH

Quitting PaperBridge leaves wireless SSH enabled. Reconnect the tablet directly over USB and use the same trust record you paired with.

```sh
pin="$HOME/Library/Application Support/rM2-PDF-Sync/tablet_known_hosts"
if [ -f "$pin" ]; then
    ssh -F /dev/null -o StrictHostKeyChecking=yes -o 'UserKnownHostsFile="~/Library/Application Support/rM2-PDF-Sync/tablet_known_hosts"' -o GlobalKnownHostsFile=/dev/null root@10.11.99.1 rm-ssh-over-wlan off
else
    ssh -F /dev/null -o StrictHostKeyChecking=yes root@10.11.99.1 rm-ssh-over-wlan off
fi
```

See the [community SSH guide](https://remarkable.guide/guide/access/ssh.html) and [reMarkable's file transfer documentation](https://support.remarkable.com/articles/Knowledge/Importing-and-exporting-files) for background.

## Send from Finder

1. Open the installed app once. In Finder, select up to 100 files with distinct names, right-click and choose **Send with PaperBridge…**. It may appear under **Services**. You can also use **Open With → PaperBridge** for a PDF or EPUB.
2. Review the filenames. PDFs default to **My files** and can also go to **KOReader**. A selection that includes other supported formats goes to **KOReader** as a group. Split the selection if you want different destinations.
3. Click **Send Selected**. Canceling the preview leaves the inboxes unchanged. Confirmation copies files to the corresponding Mac inbox and requests a transfer of just those files. The regular auto-sync schedule remains in effect if you enabled it.

The Finder service follows the macOS language. If it is missing, check **System Settings → Keyboard → Keyboard Shortcuts → Services**. A different file with the same name in an inbox is skipped. Rename the new file to keep both. If a Keychain prompt appears after upgrading, respond to it in macOS before sending.

The progress bar shows the current file and stage. For a known size it reports the share of bytes processed on the Mac. A spinner appears while the tablet renders an export or verifies an upload. Check the final result before retrying.

## Check for updates

Choose **PaperBridge → Check for Updates…** or scroll down in **Connection**. Daily checks are off by default. When enabled, the app queries GitHub once every 24 hours while running. **View Release** opens the official project release in your browser. You choose whether to download and install it.

## Try a round trip

1. Under **Sync**, drop a small PDF, then click **Send Now**. Native uploads are limited to 100 MB per PDF.
2. Open the PDF in My files, write on it and close it to save the ink.
3. In **Annotations**, click **Export Sent PDFs**, then **Open Folder**. To export an existing PDF from another folder, use **Browse Library**.

Automatic transfers are off on a fresh install. **Review the contents of both inboxes before sending or enabling automatic transfers.** Queues include existing files in the top level of each folder. Closing the window leaves the menu bar app running. With automatic sending enabled and the Mac awake, an offline queue retries when the tablet is reachable.

If the tablet may have received a PDF but the receipt was lost, the app holds that upload for review. Check My files before choosing **Review and Retry**.

### KOReader

Drop an ebook on the KOReader tab and choose **Send**. For an existing document, choose **My files → Load My files**, select titles and click **Copy to KOReader**. Check **Include handwriting** for a rendered PDF with ink. Cloud-only originals must first be downloaded on the tablet. PaperBridge transfers files without conversion or DRM removal.

![KOReader with Field Notes.pdf selected in My files and the option to include handwriting](docs/koreader.png)

### Sleep test

Unplug USB and leave the tablet awake. In **Sleep Test**, click **Start 75-Second Test**. Put the tablet to sleep once the countdown begins. By default the app reconnects and only reads the library. An optional checkbox sends a single new test PDF. Success applies to that moment. PaperBridge cannot wake a powered-off or disconnected tablet.

## Development

```sh
/usr/bin/python3 -I -B -m unittest discover -s tests -v
./build.sh
./tests/smoke.sh
```

The offline tests use simulated credentials, a temporary library and local fixtures. They exercise duplicate handling, lost upload receipts, file integrity, annotation exports, Keychain reuse, language switching, USB pairing, address discovery, Finder selections, progress messages and version comparisons. See [CONTRIBUTING.md](CONTRIBUTING.md) for the code map.

## License

[MIT](LICENSE) covers the PaperBridge source. The DMG includes a CPython runtime from [python-build-standalone](https://github.com/astral-sh/python-build-standalone) and a [PyInstaller](https://pyinstaller.org/) bootloader. Third-party notices are included in `Contents/Resources/Notices`. PaperBridge is an independent community project with no affiliation with reMarkable or KOReader. Both names belong to their respective owners.
