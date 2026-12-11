# Clony

🇬🇧 English · [🇮🇹 Italiano](README.it.md) · [Website](https://marsaldev.github.io/Clony/)

[![Build](https://github.com/marsaldev/Clony/actions/workflows/build.yml/badge.svg)](https://github.com/marsaldev/Clony/actions/workflows/build.yml)
![macOS 15+](https://img.shields.io/badge/macOS-15%2B-000000?logo=apple&logoColor=white)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
![Languages](https://img.shields.io/badge/languages-IT%20%C2%B7%20EN%20%C2%B7%20FR%20%C2%B7%20ES%20%C2%B7%20DE-blue)

A macOS app that keeps pairs of folders synchronized in both directions. The folders can live on your Mac, on external drives or on network shares (NAS).

## License

Clony is source-available under the [PolyForm Noncommercial License 1.0.0](LICENSE): you can use, study and modify it for personal and other non-commercial purposes. Commercial use requires a separate license from the author.

## Download

Get the latest notarized build from [GitHub Releases](https://github.com/marsaldev/Clony/releases), unzip it and move `Clony.app` to `/Applications`. Requires macOS 15 or later.

## Build and run

You need macOS 15 or later and the Swift tools (the Command Line Tools are enough).

```sh
./scripts/build-app.sh
open build/Clony.app
```

To launch at login, move the app to `/Applications` before turning the option on.

The version lives in the `VERSION` file. The icon is an Icon Composer file (`Resources/AppIcon.icon`); after editing it, regenerate `Resources/Assets.car` and `Resources/AppIcon.icns` with `./scripts/build-icon.sh`, which requires Xcode 26 or later.

## Interface

- **Menu bar**: the status of every pair at a glance, "Sync all", and a shortcut to open the window.
- **Main window** (from the menu bar: "Open Clony…"):
  - a sidebar with the pairs and their status;
  - a detail page for each pair, with the two folders, where they live (Mac, external drive, NAS), whether they are available, the actions you can take, and the history listing the files copied or trashed;
  - **Activity**: the full history, filterable to problems only;
  - **Settings**: launch at login, how often to check, and how conflicts are handled.

While the window is open Clony appears in the Dock and in Cmd-Tab; once it is closed, only the menu bar item remains. On first launch, with no pairs yet, the window opens by itself.

## Sync rules

| Situation | Result |
|---|---|
| File new or modified on one side | Copied to the other side |
| File deleted on one side and unchanged on the other | Moved to the **Trash** on the other side too |
| File deleted on one side but modified on the other | The modification wins: the file is copied back |
| File deleted on one side, but the other volume has no Trash (typical of network shares) | Not deleted: it shows up among the items **to decide**, and you choose whether to copy it back or delete it permanently |
| File modified on both sides | The newest wins; the other version stays on both sides as `name (conflicted copy <date>).ext`. With the "Ask what to do with conflicts" option (Settings) you pick which one to keep; the other version is still kept as a conflicted copy |

On the first sync of a pair the contents of the two folders are **merged**, and nothing is deleted.

## External drives and NAS

For each folder Clony records the volume it lives on:

- **External drives** are identified by the filesystem UUID. The drive is found again even if macOS mounts it under another name (e.g. `/Volumes/Backup 1`).
- **Network shares** are identified by server and share name (e.g. `smb://nas.local/Photos`), even if mounted with a different user.

When a folder is not available:

| State | What happens | What you can do |
|---|---|---|
| Drive not connected / NAS unreachable | The pair is paused. Changes made meanwhile on the other folder are synced when it comes back, deletions included. | Connect the drive. For a NAS there is a **Connect** button that mounts the share through Finder. |
| Folder not found (volume present, folder missing) | Paused | **Locate…** to point to where it was moved |
| Folder not recognized (the `.clony` file is missing) | Paused | **Use this folder** if it is the right one, or **Locate…** |

Also:

- Syncing resumes by itself when a volume is mounted. For shares that become reachable again without a new mount, the periodic check takes over.
- When a drive is about to be ejected, the sync in progress is interrupted so it does not block the eject.
- Every pair has its own work queue: a NAS that does not respond does not block the other pairs.
- A mount point left empty in `/Volumes` after an abrupt disconnection is not mistaken for the emptied drive.
- After **Locate…** or **Use this folder**, the next sync merges the contents without deleting anything.

### The `.clony` file

Every synced folder contains a small hidden `.clony` file. If it is missing, Clony does not touch the folder. This protects against the folder being recreated empty, or replaced, and the sync propagating the "deletion" of everything to the other side. The file itself is not synced. When a pair is removed the file is deleted, unless the folder is used by another pair.

## Other safeguards

- Nothing is permanently deleted without your confirmation: deletions go to the Trash and, where there is no Trash, you decide file by file.
- If a sync would trash 10 or more items, and more than half of the synced ones, Clony stops and asks for confirmation.
- If a subfolder cannot be read, the sync stops instead of mistaking unreadable content for deleted content.
- Files are written atomically: first to a temporary file, then renamed.

`.DS_Store`, AppleDouble `._*` files, Office/LibreOffice lock files and the volumes' system folders are ignored.

## Data

Configuration, state and history are in `~/Library/Application Support/Clony/`. To try the app without touching them:

```sh
CLONY_SUPPORT_DIR=/tmp/clony-test build/Clony.app/Contents/MacOS/Clony
```

## CLI

The same engine is available from the command line:

```sh
swift run clony-cli ~/FolderA ~/FolderB --state /tmp/state.json --dry-run
```

## Project layout

- `Sources/ClonyCore`:
  - `SyncEngine`: the sync engine
  - `Scanner`: reads the folders
  - `FolderLocation`: recognizes drives and shares
  - `FolderWatcher`: watches for changes
- `Sources/Clony`: the SwiftUI app (menu bar and main window)
- `Sources/clony-cli`: the command-line interface

Note: with only the Command Line Tools, if the default SDK is newer than the compiler, the SwiftUI macros (`@State`) are not found. In that case `scripts/build-app.sh` uses the macOS 26 SDK. With a manual `swift build`: `SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk swift build`.

Code comments and the UI source strings are in Italian; the app is translated into English, French, Spanish and German.
