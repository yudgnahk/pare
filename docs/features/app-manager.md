# App Manager

Lists installed apps with size, install date and last use; uninstalls with leftovers; checks for
updates. Code: `Sources/PareCore/AppManager/`, `StaleAppVersionRule`.

## Discovery and metadata

- Depth-1 walk of `/Applications`, `/System/Applications` and `~/Applications`, plus an
  `NSMetadataQuery` for app bundles elsewhere (e.g. Setapp).
- Size uses `totalFileAllocatedSizeKey` over the whole bundle (`kMDItemFSSize` is single-file only).
- Last used is `kMDItemLastUsedDate`; missing means "Never". MAS apps have `Contents/_MASReceipt/receipt`.
- Apps under `/System/` are SIP-protected (`ScanPolicy.isSystemApp`): shown, never removable.

## Uninstall leftovers

Everything goes to the Trash (`FileManager.trashItem`). Leftovers are keyed by bundle ID, never by
name alone:

| Location | Pattern |
|---|---|
| `~/Library/Application Support`, `Caches`, `Containers`, `WebKit`, `HTTPStorages`, `Application Scripts` | `{bundleID}/` |
| `~/Library/Preferences` | `{bundleID}.plist`, `{bundleID}.*.plist` |
| `~/Library/Logs` | `{bundleID}/` |
| `~/Library/Cookies` | `{bundleID}.binarycookies` |
| `~/Library/Saved Application State` | `{bundleID}.savedState/` |
| `~/Library/LaunchAgents`, `/Library/LaunchAgents`, `/Library/LaunchDaemons` | `*{bundleID}*.plist` |
| `~/Library/Group Containers` | `*.{bundleID}/`, listed separately, never preselected |

Group Containers are shared across an app suite (`ScanPolicy.isGroupContainer`), so they get a
"Shared Data" warning: remove only when uninstalling every related app.

## Uninstall choices

One sheet handles one or several apps (`UninstallBatch`, `UninstallBatchRunner`, `AppUninstallSheet`).

- **Keep data** (default) ticks caches, logs, saved state and HTTP storage.
- **Remove everything** also ticks Application Support, Containers, Preferences, WebKit, Cookies and
  Application Scripts.
- Group Containers, launch agents and names that only start with the bundle ID always need their own
  tick. Report-only items can't be ticked.
- Ticking a leftover by hand turns the choice into "Custom"; "All apps" resets every app.
- Apps are uninstalled one after another, each with its own checks and History record. A refused app
  never stops the rest.
- Two copies of one app in a batch: both bundles go, their shared data stays.

Homebrew-managed apps are detected from the caskroom receipt (`HomebrewCaskroom`).

## Stale app versions — `StaleAppVersionRule`

Groups bundles in `/Applications` and `~/Applications` by `CFBundleIdentifier` and reports every copy whose build number is
below the newest. A copy is `.safe` when `ScanPolicy.oldAppCopyRefusal` finds a complete copy that is newer by both version
numbers and nothing runs from the old one. The newer copy must also be proven to run on this Mac: minimum macOS, CPU
type and an intact signature. Otherwise it is `.advanced` (report only) with the reason, and cleanup refuses it. Apple's apps
always stay report-only: keeping an older Xcode next to a new one is often intentional. Bundles without an ID, equal or missing
build numbers, symlinks and `/System/Applications` are skipped. See `docs/architecture/cleanup-safety.md`.

## Update checks — `OutdatedChecker`

Sparkle (`SUFeedURL` appcast) and Mac App Store (iTunes lookup, batches of 25) run in parallel with a
network timeout. The app is never launched to check.
