# PaperBridge · 纸桥

[中文使用指南](docs/guide.zh-CN.md) · [Build](#build-on-a-mac) · [Pair your tablet](#pair-your-tablet) · [Security](SECURITY.md)

Send a PDF from your Mac to **reMarkable 2**, write on it, then bring the annotated PDF back over Wi-Fi. PaperBridge is a native macOS menu bar app. Transfers run over your local network without a Connect subscription. The app interface is currently in Simplified Chinese.

You can also copy a book from **My files** into **KOReader** by title. For a PDF, choose the original or a copy with your handwritten notes.

![PaperBridge’s KOReader tab showing a sample document selected for copying](docs/koreader.png)

*Demo library with fictional titles and an example address.*

## What gets copied

| Action | Source | Destination |
| --- | --- | --- |
| Send a PDF | `~/reMarkable/Inbox` | My files root on the tablet |
| Export saved handwriting | A previously sent PDF or a selection in My files | `~/reMarkable/Annotated` on the Mac |
| Send a book | `~/reMarkable/KOReader` | `/home/root/books` on the tablet |
| Copy an original | PDF or EPUB in My files | `/home/root/books/My files` |
| Copy a PDF with ink | Rendered PDF from My files | `/home/root/books/Annotated` |

The Mac keeps the original. Each changed export becomes a separate snapshot. Deletions do not propagate, and KOReader highlights do not merge back into My files. Content in My files may still sync through the tablet’s own cloud account.

## Requirements

- Apple Silicon Mac running macOS 14 or later, with Xcode Command Line Tools, `/usr/bin/python3` (3.9+) and OpenSSH. All Python modules use the standard library.
- reMarkable 2, a USB data cable for initial pairing, and a trusted private Wi-Fi network. The tablet needs wireless SSH. Native library functions also need its USB web interface to stay reachable.
- Optional [KOReader](https://github.com/koreader/koreader) installation and an existing directory at `/home/root/books`. The app does not install software on the tablet.

**Compatibility** · Development builds were tested on a reMarkable 2 running **3.29.1.0**. The native library interface and Wi-Fi availability during sleep can change with firmware. Other reMarkable models and Intel Macs are untested.

## Build on a Mac

If the command line tools are missing, run `xcode-select --install` and complete the installer. Then run these commands in Terminal.

```sh
git clone https://github.com/liyuange/PaperBridge.git
cd PaperBridge
./build.sh
open build/PaperBridge.app
```

The script compiles Swift, renders the icon from source, bundles the Python engine and verifies the local signature. The app is ad hoc signed and has no Apple notarization. The generated app and local ZIP stay in `build/`. No package manager or hosted service is required.

## Pair your tablet

1. Wake and unlock the tablet. Connect it directly to the Mac over USB. Find the **tablet SSH password** under **Settings → Help → Copyrights and licenses → GPLv3 Compliance**.
2. In Terminal, run `ssh -F /dev/null root@10.11.99.1`. Verify the connected device and host fingerprint before accepting the key. Enter the tablet password when prompted. After login, type `exit`. **Stop on any host key mismatch.** PaperBridge checks the USB key again over Wi-Fi.
3. Wireless SSH allows other devices on the network to attempt a root login. Only on a trusted private network, run the following commands from the Mac while USB is connected. Note the address after `inet` and before the slash.

   ```sh
   ssh -F /dev/null -o StrictHostKeyChecking=yes root@10.11.99.1 rm-ssh-over-wlan on
   ssh -F /dev/null -o StrictHostKeyChecking=yes root@10.11.99.1 'ip -4 addr show wlan0'
   ```

4. Enable **USB web interface** in the tablet's Storage settings. Check that [the USB library](http://10.11.99.1) loads, close that browser page, then unplug USB. Keep the tablet awake for the first transfer.
5. In **连接设置** (Connection), enter the tablet's Wi-Fi IPv4 address and SSH password. Click **连接平板** (Connect). The optional Keychain setting saves the password on this Mac. A successful Keychain read is reused during the current session. Quit with **⌘Q** to end the session.

To switch off wireless SSH later, reconnect over USB and run `ssh -F /dev/null -o StrictHostKeyChecking=yes root@10.11.99.1 rm-ssh-over-wlan off`. Quitting PaperBridge does not change the tablet’s network settings. See the [community SSH guide](https://remarkable.guide/guide/access/ssh.html) and [reMarkable's file transfer documentation](https://support.remarkable.com/articles/Knowledge/Importing-and-exporting-files) for background.

## Try a round trip

1. Under **同步中心** (Sync), drop a small PDF, then click **立即发送** (Send now). Native uploads are limited to 100 MB per PDF.
2. Open the PDF in My files, write on it and close it to save the ink.
3. In **批注回传** (Annotations), click **回传已发送文件** (Export sent PDFs), then **打开回传目录** (Open folder). To export an existing PDF from another folder, use **读取书库** (Browse library).

Automatic transfers are off on a fresh install. **Review the contents of both inboxes before sending or enabling automatic transfers.** Queues include existing files in the top level of each folder. Closing the window leaves the menu bar app running. With automatic sending enabled and the Mac awake, an offline queue retries when the tablet is reachable.

If the tablet may have received a PDF but the receipt was lost, the app holds that upload for review. Check My files before choosing **核对后重试** (Retry after checking).

### KOReader

Drop an ebook on the KOReader tab and choose **发送** (Send). For an existing document, choose **My files → 读取 My files**, select titles and click **复制到 KOReader**. Check **带上手写批注** for a rendered PDF with ink. Cloud-only originals must first be downloaded on the tablet. PaperBridge transfers files without conversion or DRM removal.

### Sleep test

**休眠测试** starts a 75-second check. Unplug USB, start the test with the tablet awake, then put it to sleep once the countdown begins. By default the app reconnects and only reads the library. An optional checkbox sends a single new test PDF. Success applies to that moment. PaperBridge cannot wake a powered-off or disconnected tablet.

## Development

```sh
/usr/bin/python3 -I -B -m unittest discover -s tests -v
./build.sh
./tests/smoke.sh
```

The offline tests use simulated credentials, a temporary library and local fixtures. They exercise duplicate handling, lost upload receipts, file integrity, annotation exports and Keychain reuse. See [CONTRIBUTING.md](CONTRIBUTING.md) for the code map.

## License

[MIT](LICENSE). PaperBridge is an independent community project with no affiliation with reMarkable or KOReader. Both names belong to their respective owners.
