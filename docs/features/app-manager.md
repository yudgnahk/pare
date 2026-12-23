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

Everything goes to the Trash (`FileManager.trashItem`). Leftovers are keyed by bundle ID; matches by
name or updater suffix are weaker, so they are listed with a reason and never preselected:

| Location | Pattern |
|---|---|
| `~/Library/Application Support`, `Caches`, `Containers`, `WebKit`, `HTTPStorages`, `Application Scripts` | `{bundleID}/` |
| `~/Library/Preferences` | `{bundleID}.plist`, `{bundleID}.*.plist` |
| `~/Library/Logs` | `{bundleID}/` |
| `~/Library/Cookies` | `{bundleID}.binarycookies` |
| `~/Library/Saved Application State` | `{bundleID}.savedState/` |
| `~/Library/LaunchAgents`, `/Library/LaunchAgents`, `/Library/LaunchDaemons` | `*{bundleID}*.plist` |
| `~/Library/Group Containers` | `*.{bundleID}/`, listed separately, never preselected |
| `~/Library/Application Support`, `Caches`, `Logs` | `{app name}/`, exact spelling, never preselected |
| `~/Library/Caches` | `{bundleID}.ShipIt/`, `{app name}-updater/`, never preselected |
| `~/Library` folders in `KnownOwners+Apps.swift` | known apps only (e.g. `Application Support/Google/Chrome`): shown only, with Show in Finder, unless already listed by name |
| `/Library/Application Support`, `Caches`, `Preferences` | `{bundleID}`, `{bundleID}.plist`: shown only, Pare never asks for admin rights |

A name counts only when it is not generic, not from a shared suite (`ScanPolicy.appSuiteVendors`), not a macOS
folder, and no other installed app has it as its name, as the first words of its name or in its bundle ID. Other apps come from the app folders plus
Spotlight (`SystemAppIdentities`); when either can't answer, nothing is matched by name. `uninstall` repeats the
check for every name match.

Group Containers are shared across an app suite (`ScanPolicy.isGroupContainer`), so they get a
"Shared Data" warning: remove only when uninstalling every related app.

## Uninstall choices

One sheet handles one or several apps (`UninstallBatch`, `UninstallBatchRunner`, `AppUninstallSheet`).

- **Keep data** (default) ticks caches, logs and saved state.
- **Remove found data** also ticks Application Support, Containers, Preferences, WebKit, HTTP storage, Cookies
  and Application Scripts. HTTP storage counts as data because it can hold sign-in cookies.
- Group Containers, launch agents and names that only start with the bundle ID always need their own
  tick. Report-only items can't be ticked.
- Ticking a leftover by hand turns the choice into "Custom"; "All apps" resets every app.
- Apps are uninstalled one after another, each with its own checks and History record. A refused app
  never stops the rest.
- Two copies of one app in a batch: both bundles go, their shared data stays.
- The result says "N items kept" and lists every leftover that stayed, ticked or not, with its reason. The sheet then
  stays open. "Try Again" checks leftovers again and keeps the ticks.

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
