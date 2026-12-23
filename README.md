# PuTTYMac

A native macOS SSH client that understands PuTTY saved sessions and iTerm2
profiles, with a PuTTY-style host list and a SwiftTerm-based terminal.

The repository contains source code, sample fixtures, tests and synthetic
screenshots. It does not contain hosts, keys, passphrases, clipboard history or
other user data.

## Download

Prebuilt release builds are available at
[GitHub Releases](https://github.com/tespio/puttymac/releases).

## Features

- Import PuTTY `.reg` session exports without deleting existing hosts.
- Import iTerm2 saved profiles, including profiles that keep the SSH command in
  `Command` or `Initial Text`.
- Preserve iTerm2 local/remote/dynamic forward flags (`-L`, `-R`, `-D`).
- Add, edit, duplicate and delete hosts; organize hosts into persistent groups.
- Multi-select hosts to move or delete in bulk.
- Private `ssh-agent` per app, with PPK conversion and OpenSSH key loading.
- Optional saved passphrases in the macOS login Keychain.
- Open the same host in multiple windows or native macOS tabs.
- Right-click a terminal to duplicate the session in that window, open another
  host in that tab group, or access clipboard history.
- Middle-click clipboard history, with up to 50 local text entries.
- Terminal themes, font selection (bundled Hack), and window background opacity.
- Context menu directly on a terminal session.

## Screenshots

Host list, groups, and host details using synthetic `example.com` sessions:

![PuTTYMac host list and host detail](docs/screenshots/main.png)

Theme, font and background-opacity settings:

![PuTTYMac theme, font and opacity settings](docs/screenshots/settings.png)

## Requirements

- macOS 14 or newer.
- Apple Silicon (the bundled PuTTYgen binary and current builds are arm64).
- Xcode command-line tools with Swift 6.
- `/usr/bin/ssh`, `/usr/bin/ssh-add` and `/usr/bin/ssh-keygen`.
- Internet access on the first build so SwiftPM can fetch SwiftTerm.

The app is not sandboxed: it must execute SSH, read key folders and create a
Unix socket for its private agent.

## Build

```bash
cd PuTTYMac
./scripts/build-app.sh
```

The script builds with SwiftPM and creates `dist/PuTTYMac.app`. It uses
workspace-local caches and ad-hoc signs the result. Because the app has no
Developer ID signature, right-click it and choose **Open** the first time.

Run the parser tests with:

```bash
cd PuTTYMac
swift test --disable-sandbox
```

Alternatively open `PuTTYMac/Package.swift` in Xcode.

## Install

Drag `PuTTYMac.app` to `/Applications`, or download the latest DMG, PKG or ZIP
from [GitHub Releases](https://github.com/tespio/puttymac/releases). The
artifacts are not committed to the repository.

## Import

- **PuTTY `.reg`**: sidebar **Import → PuTTY .reg…**
- **iTerm2**: sidebar **Import → iTerm2 Profiles**

iTerm2 stores profiles, not every terminal that was opened once. Profiles that
do not start an SSH command (local shells, `mosh`, custom scripts) are skipped.
Repeated iTerm2 imports skip sessions already present by host, port, username
and port-forwarding configuration.

## Data and privacy

All user data is local to the macOS account:

| Data | Location |
| --- | --- |
| Hosts | `~/Library/Application Support/PuTTYMac/sessions.json` |
| Collapsed groups | `~/Library/Application Support/PuTTYMac/collapsed-groups.json` |
| Clipboard history | `~/Library/Application Support/PuTTYMac/clipboard-history.json` |
| Agent socket | `~/Library/Application Support/PuTTYMac/agent.sock` |
| Saved key passphrases | macOS login Keychain (`WhenUnlocked`) |

Clipboard history is stored with `0600` permissions and can be cleared from the
terminal’s clipboard-history menu. The app does not upload host data, keys or
terminal contents.

## Known limitations

- Only SSH transport is implemented.
- The bundled PuTTYgen and current release build are arm64 only.
- The app is ad-hoc signed, not notarized, because no Developer ID certificate
  is included.
- iTerm2 import can only infer a host when an `ssh` invocation is present.
- SOCKS4/SOCKS5, Telnet-command and local-command proxy modes are not fully
  wired into every UI path; standard HTTP CONNECT and SSH configuration work.

## Repository layout

- `PuTTYMac/` — SwiftPM package, app sources, resources, scripts and tests.
- `fixtures/` — synthetic `.reg` parser examples.
- `tools/` — standalone PuTTY `.reg` inspection script.
- `docs/screenshots/` — screenshots generated from synthetic example hosts.

## Credits and licenses

PuTTYMac’s own source is MIT licensed; see [`LICENSE`](LICENSE). Bundled and
linked third-party components are listed in
[`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md), including SwiftTerm, the
PuTTYgen binary and the bundled Hack font. Third-party license texts are kept
in `PuTTYMac/Sources/PuTTYMac/Resources/`.
