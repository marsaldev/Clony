# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

Clony is a macOS (15+) app that keeps pairs of folders synchronized in both directions. Folders may live on the boot disk, external drives or network shares (NAS). The app has a menu bar extra plus a full window. Code comments are in **Italian**: keep new ones in Italian. The README is in English (`README.md`) with an Italian copy (`README.it.md`): keep them in step. The public website is in `docs/` (GitHub Pages, English and `docs/it/`). UI strings are written in Italian in the code and translated into English, French, Spanish and German (see Localization).

## Build and run

The SwiftPM package uses tools 6.0 in **Swift 5 language mode** (`swiftLanguageModes: [.v5]`), so strict concurrency is off.

```sh
./scripts/build-app.sh          # release build → build/Clony.app (Info.plist with LSUIElement; signed with the Developer ID certificate + hardened runtime if present, else ad-hoc)
open build/Clony.app
```

If you build by hand on a machine with only Command Line Tools, you may need to pin the SDK. When the default SDK is newer than the compiler (here SDK 27 vs Swift 6.4), SwiftUI macros such as `@State` fail with "plugin for module 'SwiftUIMacros' not found". `build-app.sh` handles this automatically.

```sh
SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk swift build
```

The version lives in `VERSION`; `CFBundleVersion` is the git commit count. The app icon source is `Resources/AppIcon.icon` (Icon Composer bundle with SVG layers). `./scripts/build-icon.sh` compiles it with Xcode's `actool` into `Resources/Assets.car` + `Resources/AppIcon.icns`, which are committed so `build-app.sh` works with only the Command Line Tools.

`./scripts/notarize.sh` notarizes `build/Clony.app` with the keychain profile `clony` (an App Store Connect API key stored via `xcrun notarytool store-credentials`), staples it and writes `build/Clony-<version>.zip`. It can take more than 10 minutes, so run it in the background.

Releases are published to GitHub (`marsaldev/Clony`) with the project skill `/release [patch|minor|major|X.Y.Z]` (`.claude/skills/release/SKILL.md`).

The real user instance may be running from `build/Clony.app` and syncing real data. Before restarting it, check that it is idle (`ps -o %cpu`), and quit it with `osascript -e 'quit app id "dev.marcosalvatore.Clony"'`.

## Localization

The keys are the Italian strings used in the code: `Text("…")` and other SwiftUI literals, plus `String(localized:)` for everything that becomes a `String`. That includes `Presentation`, log messages, and errors and summaries in `ClonyCore`.
- A `String` passed to `Text` is shown verbatim and is **not** translated. Pass `LocalizedStringKey`, or localize it first.
- Translations live in `Resources/Localization/<lang>.lproj/Localizable.strings`. `it.lproj` has no entries, because the keys are already Italian.
- Strings with a number (`%lld`) need singular/plural forms in `Localizable.stringsdict` for **every** language, Italian included.
- When a translation reorders arguments, use positional specifiers (`%1$@`, `%2$@`).

`CFBundleDevelopmentRegion` is `en`, so English is the fallback when the system language is not translated. The in-app language picker (`AppLanguage`) writes `AppleLanguages` in the app's own defaults domain, which is the same thing as System Settings › Language & Region › Applications, and takes effect on relaunch.
- A test instance started with `CLONY_SUPPORT_DIR` still shares that defaults domain with the real app.
- To try a language without changing anything, pass `-AppleLanguages "(fr)"` on the command line.

`build-app.sh` builds with `-emit-localized-strings` and runs `scripts/check-strings.swift`. The build fails if any language is missing a string used in the code, and the script lists translations that are no longer used. Activity entries and `lastSummary` are stored already translated, so they stay in the language that was active when they were written.

## Testing

There is no test target. Exercise the engine through the CLI, which wraps the same `SyncEngine`:

```sh
swift run clony-cli <dirA> <dirB> --state <state.json> [--dry-run] [--force]
```

To test the app without touching the real configuration in `~/Library/Application Support/Clony/`, run a second instance with a separate support dir:

```sh
CLONY_SUPPORT_DIR=/path/to/tmp build/Clony.app/Contents/MacOS/Clony
```

Seed it with a `pairs.json`; the legacy `{id, pathA, pathB, enabled}` form is accepted and migrated. To simulate external drives, use a disk image. `hdiutil attach -mountpoint <other path>` tests re-finding a volume by UUID under a different mount point.

## Architecture

### `Sources/ClonyCore`: no UI, shared by the app and the CLI

**`SyncEngine`** (`SyncEngine.swift`) does a snapshot-based three-way sync.
- The snapshot (`state/<pairID>.json`) stores **per-side** `FileMeta` (size + mtime) as of the last sync. Comparing each side to its own snapshot entry is what tells "created on A" apart from "deleted on B". Cross-side equality allows 2 s of tolerance (`looksIdentical`) for FAT/exFAT.
- After executing the plan, the snapshot is **rebuilt from a fresh scan**, not derived from the plan. Paths that differ across sides get no entry, so the next run treats them as new and resolves them without deleting. Paths whose action failed keep their old entry.
- No snapshot means a pure merge with no deletions. `SyncEngine.resetSnapshot` is used deliberately for this after a folder is relocated or re-trusted.
- Conflicts: the newer version wins. The loser is renamed to `name (copia in conflitto <timestamp>).ext` (the label follows the app language) and copied to both sides. With the setting `askOnConflict` (Settings, UserDefaults, off by default; `SyncOptions.askOnConflict`) a conflict instead becomes a `PendingDecision` of kind `.conflict`, and the user picks `.keep(side)` through `resolve`. The other version is still saved as a conflict copy, so nothing is lost.
- Directory deletions are collapsed into one trash operation only if every descendant is also being deleted. Otherwise the directory is kept.

**Safety invariants. Preserve these in any change.**
- Deletions always go to the Trash (`trashItem`), never permanent removal. The engine first checks that the volume has a Trash (`canTrash`). Network shares usually don't: the item is not deleted and not reported as an error, it becomes a `PendingDecision` in `SyncReport.pendingDecisions` (old snapshot entry kept, so the proposal stays stable). Only `SyncEngine.resolve` acts on it, after the user picks `.restore` (copy back to the other side) or `.deletePermanently` (confirmed in the UI). Never delete permanently anywhere else.
- Any scan error aborts the sync, because an unreadable subtree would look deleted.
- `massDeletion` guard: at least 10 deletions and more than half of the synced items requires `allowMassDeletion`.
- Writes are atomic: copy to `.clony-tmp-*`, then `rename(2)`.
- `CancellationFlag` is checked during scans and between actions.

**`Scanner`** walks the tree and owns the ignore list: `.DS_Store`, `._*`, Office/LibreOffice lock files, the temp prefix, and the `.clony` marker. `FolderWatcher` reuses `isIgnored` to drop FSEvents caused only by those files.

**`FolderLocation`** records where a folder lives so it can be found again safely.
- External disks are identified by filesystem UUID. Network shares are identified by `volumeURLForRemounting` host + share path, ignoring the user. UUIDs of network volumes are deliberately not stored.
- Each folder contains a `.clony` marker file. If the marker is missing, the folder resolves to `.notRecognized` and is not synced. This guards against a recreated empty folder, or a stale `/Volumes/X` mount point, propagating "delete everything".
- `resolve()` does filesystem I/O that can hang on dead SMB mounts: **never call it on the main thread**.

### `Sources/Clony`: SwiftUI app

**`AppModel`** (`@MainActor ObservableObject`) is the single source of truth.

Flow of a sync (`run` → per-pair `DispatchQueue` → `finish` on main):
1. Resolve both `FolderLocation`s.
2. Only if both are available, run the engine.
3. If the run had problems, re-resolve, since the disk may have vanished mid-sync.
4. In `finish`, map the result to `PairState.Phase`.

`PairState.decisions` holds the pending decisions (in memory, regenerated on each run); a non-empty list counts as `needsAttention` and `PairDetailView` shows it as `DecisionsCard`. `clony-cli --resolve restore|delete|keep-a|keep-b` (with `--ask-conflicts`) exercises `resolve`.

A side that is not mounted gives `.waiting`, a normal state and not an error. Anything that `needsAttention` (folder missing or not recognized, an error, or a pending confirmation) is shown in orange.

There is one queue per pair, so a hung NAS doesn't block other pairs.

FSEvents watchers exist only while both sides are available. Otherwise these take over:
- `NSWorkspace` mount, unmount and rename notifications → debounced `checkAll()`
- `willUnmount` → cancel syncs touching that volume, so ejecting isn't blocked
- a periodic timer (`periodicMinutes`)

**Persistence** (`Storage` in `Models.swift`): `pairs.json`, `activity.json` and `state/*.json` in Application Support, with dates in ISO 8601. `SyncPair` has a custom `Codable` implementation that migrates the v0.1 `pathA`/`pathB` format by calling `FolderLocation.capture`, which writes markers.

**Scenes** (`ClonyApp.swift`): a `Window` (id `main`) plus a `MenuBarExtra`.
- The app is `LSUIElement`. `MainWindow` switches the activation policy to `.regular` on appear and back to `.accessory` on disappear.
- `defaultLaunchBehavior` presents the window at launch only when there are no pairs.
- Navigation goes through `model.selection` (`SidebarItem`), and the menu bar opens the window with `openWindow(id:)`.

**`Presentation.swift`** centralizes status text, colors and SF Symbols shared by the menu bar and the window. Add new states there rather than in the views.
