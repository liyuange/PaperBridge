# Security and privacy

PaperBridge connects to one reMarkable 2 with the tablet's **root** SSH account. Only run a build you trust. Use a private Wi-Fi network. Disconnecting the app or forgetting a password does not switch off wireless SSH on the tablet.

## Trust boundaries

- The first trust decision happens over a direct USB connection. Wi-Fi connections use OpenSSH with strict verification against the USB host key. Stop on a changed key and investigate before pairing again.
- USB Setup checks the vendor, direct route and local USB interface. The first handshake collects a public key in a private temporary directory with authentication disabled. It rechecks the user-confirmed fingerprint before allowing password authentication. A successful USB setup saves the public key in `~/Library/Application Support/rM2-PDF-Sync/tablet_known_hosts`. Existing Terminal pairings continue to work. Forget Password keeps the public key to prevent accidental replacement.
- Discovery queries a single local hostname. It does not trust a DNS response for authentication, probe a range of addresses or retry a lost upload. Automatic lookup can be disabled. A host mismatch requires manual investigation.
- The native library service is reached through an SSH tunnel with a temporary Unix socket on the Mac. Keep the USB library browser closed during imports. Firmware changes may affect this interface.
- The native app can save a device password in the local macOS Keychain. It also holds a session copy in memory until quit, disconnect or authentication failure. Closing the window keeps the app running. A subprocess receives a request on stdin. A one-use helper answers the SSH password prompt through private pipes.
- Finder and Open With requests display a preview. Confirming copies the selection to the corresponding local inbox. The earlier automatic sync preference still applies to all files in that inbox. File names, sizes and transfer events travel over a private local pipe.
- Update checks are manual by default. Opting in adds a daily HTTPS request to the public GitHub releases API. GitHub receives the Mac’s public IP and normal HTTP request metadata. The checker sends no documents, tablet address, credentials or transfer history. It rejects redirects and opens only a validated version tag on this repository when you choose to view it. It never installs code.
- Originals, return copies and the local SQLite ledger can contain sensitive content and titles. The ledger in `~/Library/Application Support/rM2-PDF-Sync/` includes document IDs, filenames, hashes and transfer status. Protect these folders and any backups. Erasing the ledger also removes duplicate detection history.
- A transfer to My files can sync through the tablet’s own account settings. Check those settings before sending confidential material. PaperBridge has no analytics or hosted sync backend.
- KOReader writes are limited to the existing `/home/root/books` directory and its `My files` and `Annotated` subdirectories. PaperBridge does not install a reader or modify the firmware.

## Reporting

For a suspected credential leak, unintended upload or file overwrite, stop automatic transfers and quit the app. If a credential was exposed, secure the affected device before investigating. Do not post secrets or private documents on GitHub.

Use **Security → Report a vulnerability** if available. Otherwise open an issue requesting a private contact channel with no technical details. Include reproduction steps with fictional data only when a private channel is available.
