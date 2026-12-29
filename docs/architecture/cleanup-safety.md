# Cleanup safety: how `CleanupEngine` decides

`CleanupEngine.clean` re-checks every finding at cleanup time, whatever the scan said. The first
gate that refuses wins. Order matters: an early refusal must never be undone by a later allow-list.

| Call | Takes |
|---|---|
| `quickClean` | `.safe` only |
| `deepClean` | `.safe` and `.review`, needs `confirmed: true`, never a possible only copy |
| `clean` | exactly the findings given; the only way to a possible only copy |

The app calls only `clean`, with the ticked findings: Quick Clean and Deep Clean are gone from it, and `quickClean` and
`deepClean` stay in the engine.

The Trash is the default. The app passes `deletesCachesPermanently: true` through `CleanupRouter`, for Smart Scan and the Disk
Analyzer tray, which deletes the caches of step 9 for good.

Before any item, an exclusion list that exists but cannot be read stops the whole run with an error
(`CleanupError.exclusionsUnreadable`); a missing list means no exclusions. A scan with an unreadable list leaves nothing
`.safe`.

## Gate order (per item)

A path with a `.` or `..` component is refused first: the gates resolve it on paper, the disk through symlinks.

1. **User exclusions** (`ExclusionList.blocksRemoval`). Exclusions added after the scan still apply.
2. **Docker VM data** (`isDockerNeverDeletePath`): `Docker.raw` and `…/data/vms/…`. See `docs/features/docker-safety.md`.
3. **Never-clean** (`isNeverCleanPath`, `ScanPolicy+NeverClean.swift`): Go build and module caches (plus the `go env`
   locations and Go caches under any name), OpenCode user data, AI tool sessions and models (Claude, Codex, Continue,
   Copilot, Ollama, Hugging Face), Apple's compiled Neural Engine models, Google identity caches, iCloud sync state
   (`CloudDocs`) and iCloud Drive (`Mobile Documents`), VM and emulator homes and anything in a VM bundle, macOS daemon state
   in `Library/Caches` (HomeKit, containers, CloudKit, `bird`) and Poetry's cache folder except its `cache` and `artifacts`
   downloads (`virtualenvs` is live). Runs before every allow-list, because project-artifact evidence would otherwise admit
   paths such as `go/pkg/mod/…/build`.
4. **Search-index stores** (`isSearchIndexSensitivePath`): deleting them forces a costly reindex.
5. **Labels and what the folder holds.** `.advanced` risk and the `.diagnostics` category are report-only. A `.safe` label is
   refused where `requiresReview` says otherwise (service worker data, some `Library/Caches` folders, npx and `dlx`
   installs, Xcode archives). A folder is refused when it holds a never-clean location, a Go cache or a report-only
   finding of the same scan. The engine finds those in the list it is handed, and the app filters report-only findings
   out of that list, so both clean flows also pass the scan's `ReportOnlyHolders` as `clean(reportOnly:)`.
6. **Exclusive routing.** The first class that matches decides. Each class passes only through its own
   fail-closed predicate, never through the generic allow-lists:
   1. an `.app` directly in `/Applications` or `~/Applications` → `oldAppCopyRefusal`
      ([app-manager.md](../features/app-manager.md))
   2. anything in `MobileSync` → `deviceBackupRefusal`: one device's folder whose `Info.plist` still gives the backup date
      the row showed, and `deviceBackupDecision` (shared with the rule) still offers it. Only a backup whose own files say it
      finished counts as a newer copy; an unfinished one is kept until such a copy exists. Finder updates a backup in place
      and a newer one can be deleted after the scan, so it is read again right before the move. A last complete backup goes
      only when the row said it was the only one
   3. backup-named paths → `isReclaimableUpgradeBackup`
   4. version-sibling members → `versionSiblingRefusal` (one process snapshot per batch, shared with 1; none = refuse);
      this one, 3, 5 and 7 are explained in [old-versions.md](../features/old-versions.md)
   5. pnpm store or pnpm home → `isReclaimableOldPnpmStore` (active store re-resolved per batch; kept while `links/` holds
      installed packages) or wrong-platform
   6. dependency folders (`node_modules`, `venv`, `.venv`, `.bundle`) → `isReclaimableProjectDependency`
      with the tier re-read from the free space of the folder's own disk (unknown = the longest idle time), then git
      evidence (ignored and untracked, or not in a repo)
   7. Codex staging leftovers → allowed only while Codex and ChatGPT are not running
   8. everything else → `policyRejection`: project artifacts need a registered root and, for
      `build`/`dist`/`target`/`coverage`, git-ignore evidence; other paths must match a low-impact,
      persona, wrong-platform or installer allow-list.
7. **Still exists, no symlink component.**
8. **Minimum age** for the category. Unreadable dates refuse. Dependency folders skip it (project
   activity already decided) and so do wrong-platform paths (inert on macOS) and browser disk, shader and code
   caches (`isRebuildableBrowserCache`: rewritten all the time, rebuilt on demand).
9. **Route** (`ScanPolicy.deletionRoute`, only when the caller opted in): permanent for listed caches, else Trash.
10. **Folder contents** (`directorySensitiveContent`). A folder is refused when anything inside has a sign-in, history
    or app-state name, or is a Go cache or VM bundle, and, as "too large to check", past 10,000 entries or 2 s
    (250,000 and 30 s for a browser cache at its exact location, with the same name check).
    Some folders are judged by exact store names instead (`Cookies`, `Login Data`, `*.keychain-db`, …; real files, not
    folders or links), because packages are full of names like `keychain.rs` and `login.html`. Go caches and VM bundles
    still refuse there. Two things unlock it:
    - **Exact location**, on both routes: at or under `ScanPolicy.sourceNamedCachePaths` (package and toolchain
      downloads, DerivedData, `~/.m2/repository`, Poetry's two download folders) and one `.xcarchive` in Xcode's Archives
      folder, 250,000 entries and 30 s; one device's folder directly in
      `MobileSync/Backup`, 1,000,000 entries and 120 s.
    - **A `FolderProof`**, on the Trash route only, set in the branch whose gate just passed for that folder: an old app
      copy (50,000 entries, 10 s), a dependency folder after its git evidence, an old pnpm store, or a project artifact
      (all 250,000 entries, 30 s). An artifact needs `provesProjectArtifact`: ignored and untracked in a repository of
      the project's own (a dotfiles repo at home does not count, nor does a `.git` git itself would skip), or, outside git, the manifest that regenerates it
      beside it (`.build` and `Package.swift`). Without that it is still offered, with the full check. `.cache`
      never gets one: no single tool owns it, and scripts keep sign-ins there.

    On the permanent route, and with a proof, any read error refuses too.

    A dependency folder with a `.git`, `.hg`, `.svn` or `.bzr` anywhere inside is kept (`userWork(at:proof:)`): pip and
    Poetry check out editable dependencies into `<venv>/src`, people edit them there, and neither git's answer about the
    project nor its
    activity shows it. Bundler's own git checkouts are kept with it. `ProjectDependenciesRule` does not offer an environment
    with a clone in those known places.

    On every route, a linked git worktree inside the folder keeps it: no build tool makes one. Clones are allowed there,
    because SwiftPM and CMake check out dependencies into the build folder. A `maven-metadata-local.xml` keeps
    `~/.m2/repository`: Maven and Gradle write it for artifacts installed on this Mac, which nothing can download again. A
    `.pom` without a `_remote.repositories` beside it keeps it too: `sbt publishM2` leaves no other sign. The scan looks
    for both for up to 3 s and then shows the folder as size only.
11. **In use** (one `lsof` snapshot per batch, re-taken after 30 s, and before every folder deleted for good). Any open
    file at or under the path blocks it. A running browser blocks its whole cache and profile folders
    (`ScanPolicy.browserStore(owning:)`), because it keeps few cache files open. A browser missing from the app list
    (automation, headless) is recognised by an open file in one of its profiles (`browserProfileFolders`); the rest of its
    data folder does not count, because crash handlers and Safari's sync agents may never quit. For the same reason
    all of DerivedData is kept while Xcode, `xcodebuild` or their build service runs (`XcodeActivity`),
    or when the process list cannot be read. Both are read per item before the content walk, and again after the `lsof`
    listing, right before the move. Dependency folders check the whole project. Without a snapshot, folders,
    dependency folders, version siblings, persona paths, Application Support and permanent deletes are refused; other
    files fail closed only for `*.incomplete`, SQLite files under `Library/Caches` and caches of a running app. The
    Result then says "couldn't check if in use".
12. **Trash route:** symlink re-check, then Trash. The undo record is saved every 20 items.
13. **Permanent route** (`PermanentCacheDeletion`): the record names a folder, or a group of up to 20 files, before the first one is deleted; no
    record, no delete. A waiting file is checked for open files again. Then mount points and symlinks are checked, and
    the item is deleted once, with no retry and no fallback to the Trash. An item already gone is "not found"; a folder
    that failed part-way stays in the record as unfinished.

The record is a `CleanupTransaction` in `~/Library/Application Support/Pare/transactions/`, written before anything is removed.
Without it nothing is removed. It also keeps deletes that did not finish and what was skipped, 20 paths per reason
(`CleanupSkipGroup`), which the clean's Result and History show.

**Clean the Rest.** A Smart Scan Result that kept items because they were in use, or because nobody could check whether they
are in use (`useUnknown`) or whether their project was edited recently (`activityUnknown`), offers a
second Review of exactly those paths (`CleanReview.rest`); every other reason would be refused again. It is built only
from a scan that finished after the clean, with its labels: rows from before are never used. It is a bulk action, so a
path that is now hot, held by a project, a possible only copy or newly `.review` is left out and named, and the page's
ticks do not change. The engine gets the new Review's list through the same `start()` and checks each item again.
The tray's clean does not offer it: what it kept stays in the tray, where Review & Clean is the second try with the
tray's own rules.

## Exclusions

`ExclusionList` (`~/Library/Application Support/Pare/exclusions.json`) holds prefix entries, matched on whole path components,
and exact ones. `ScanRunner` applies it after a rule matches, the engine again at cleanup. Every screen shares
`AppModelStore.exclusions`, and every added path goes through `ScanDashboardViewModel.applyExclusions(of:)`, which drops the
rows a new scan would drop, also from a scan already running.

## Restore

Undo and History both use `CleanupEngine.restore` (`TrashRestorer`), which marks the items in the stored record.

- Only the item Pare put in the Trash moves. The Trash gives a freed name to the next item, so the record keeps each item's
  inode and creation time (`TrashedItemIdentity`), read after the move and checked right before the restore. No match means
  "No longer in the Trash". FAT and exFAT volumes renumber files, so there only the creation time counts. Records written
  before this have no identity and are still restored by name alone.
- Nothing is overwritten or merged: the move is an exclusive rename. If something is at the old path, the item stays in the Trash.
- `restoreStartedAt` is saved before a group of up to 20 moves, `restoredAt` with the next save. Started and gone from the
  Trash counts as restored when the item is at its old path, so a crash after the move cannot make it look removed, or later
  "came back", and a mark whose move never ran does not read "Restored" once the Trash is emptied.
- A record that a clean or uninstall is still writing is refused (`stillRunning`): both would overwrite each other's items.
- An item on a disk under `/Volumes` that is not mounted is not "gone": it says so and can be retried.
- Items return in reverse order, so a folder is back before what was taken out of it earlier.
- A record that cannot be saved does not stop a restore (unlike a clean): the file is back, and the app says History was not saved.

## Decisions behind the gates

- **Old versions of binaries and installs are `.safe`**: `VersionSiblingsRule` and
  `StaleAppVersionRule`. The label only pre-ticks the row. The proof above runs again at cleanup, and the route is always
  the Trash. An app copy that fails the proof is reported as `.advanced` with the reason:
  the engine always refuses it, so it must not be counted or tickable.
- **Both version numbers decide.** `CFBundleVersion` alone may be a git hash, a counter that restarts, or the same in every
  release. A copy whose two numbers disagree, are equal or are not plain numbers is never an old copy.
- **Files a user put in a build or dependency folder by hand are not recognised.** No walk here looks for `.env`, a
  SQLite file or notes. Git's ignore evidence and the Trash are the protection, so a proof never applies to the permanent
  route.
- **Always refused means not offered.** `~/Library/Caches/JetBrains` (Local History) and `ms-playwright-mcp` (signed-in
  profiles) are size-only rows, and `UserCachesRule` skips names the path gate refuses. Browser history, cookies,
  sessions and Firefox profiles are not offered.
- **A folder around something Pare only reports is size only.** `FindingDeduplicator` holds a build folder with a
  `dump.sql` in it (`.advanced`, annotation `.holdsReportOnly`), so nothing ticks or counts it and its row says "Holds a
  file Pare only reports: dump.sql". Only folders above the finding are held, never one at the same path. Which
  diagnostics hold is in [diagnostics.md](../features/diagnostics.md#folders-around-a-diagnostic).
  A Review keeps the `ReportOnlyHolders` of the scan its rows came from. A newer scan can only take rows out, and without
  a scan's list there are no rows, so nothing is cleaned.
- **A possible only copy needs its own tick** (`ScanFinding.mayBeOnlyCopy`: Xcode archives, folders in DerivedData that
  Xcode did not make, a device's last complete or last encrypted backup). `deepClean` drops these, the app holds them out of every bulk tick (Select → Safe Items, category checkbox), and the clean's Review names each ticked one.
  In the Disk Analyzer, adding a parent folder leaves them out and says how many; added on their own, the tray and its
  Review name each one and say why. One that became a possible only copy while the Review was open is left out of the
  clean, named, and stays in the tray.
- **A category checkbox ticks Review rows only from an allow-list** (`ScanPolicy.mayTickReviewInBulk`): things a tool downloads or
  renders again, never what may hold the user's files, settings, a backup or installed tools. Held and undated rows stay out.
  It only changes the selection: the clean's Review still lists and warns about each Review row, and every gate runs again.
  Details: [cache-activity.md](../features/cache-activity.md#category-checkbox).
- **A folder holding an excluded path is not offered** by any whole-folder rule: the engine always refuses it, whole.
- **A browser cache is one item.** One exclusion inside it keeps the whole folder, and Undo cannot put it back once
  the browser has made a new one.
- **Chromium disk caches in `Library/Caches` are Safe, Safari's and Firefox's are Review**
  (`ScanPolicy.isSafeChromiumDiskCache`, [browser policy](../features/browser-local-storage-policy.md)). The label
  pre-ticks a row that was not written to recently and lets bulk cleans take it. Every gate above still runs, a running browser still blocks it, and
  the route stays the Trash: `Library/Caches` is not in `permanentlyDeletableCachePaths`.
- **DerivedData is one item per folder.** A project (`<Name>-<hash>`) or one of Xcode's shared caches (`ModuleCache`,
  `SDKStatCaches`, `SymbolCache`, `CompilationCache`) is Safe, on the Trash route. A folder with any other name, `*.noindex`
  included, is Review and a possible only copy: someone may have put it there. One exclusion inside a project keeps the
  whole project. Projects written to in the last 3 days start unticked, like other recent caches, and so
  do those whose last write could not be read in time. A custom DerivedData
  location, or a DerivedData folder that is a link, is neither reported nor cleaned.
- **Xcode archives are Review, never Safe** (`requiresReview`): an `.xcarchive` can be the only copy of a shipped build and
  the dSYMs its crash reports need. They always go to the Trash, whole.
- **Xcode folders pass by place, not by name** (`isCleanableXcodeFolder`): a project may be called `LoginDemo`. The content
  walk still refuses real stores such as `Cookies`. Names another gate claims (`backup-2.0`) are size-only rows.
- **Shape, not origin.** Version-sibling, backup, pnpm and dependency routing match on the path, not
  on which rule reported it. A mislabelled finding can only be refused, never widened.
- **Google and Mozilla cache prefixes are scan-time only.** `userCacheProtectedFolderPrefixes` keeps
  `com.google.*` / `org.mozilla.*` out of `UserCachesRule`. Promoting them to never-clean would break
  `ProductivityCachesRule`'s deliberate `com.google.drivefs.finderext` cleanup. The real hazards
  (`GIPPseudonymousID`, `CCTClearcutLogger`, rewritten at about 50 MB/s) are never-clean.
- **Disk Analyzer stays inside the findings.** "Add to Review" accepts only paths a finding of the latest Smart Scan covers
  (`DiskReviewResolver`); a user-chosen file outside every finding would need its own `ScanPolicy` gate and a security
  review. The tray's Review & Clean is the same task flow as the Smart Scan clean (`CleanTaskModel` with
  `CleanSource.tray`): the tray is brought up to the latest scan, frozen, looked at again before the start, and exactly
  that list goes through `CleanupCoordinator` to the engine, on the same route as Smart Scan. A finding the scan no
  longer lists, only measures now, or that became `.review` or a possible only copy after the Review opened is left out
  and named. No Review opens and no clean starts while a Smart Scan runs or its labels are pending. There is no direct
  delete.
- **Installed tools are never deleted for good.** npx and `pnpm dlx` run tools in place, and an MCP server can keep the
  user's only copy of its data there, with nothing open while it runs. `ScanPolicy.holdsInstalledTools` makes them
  `.review`, refuses a `.safe` label and leaves them on the Trash route. Xcode DerivedData (programs run from Xcode
  write there) and the OpenCode, Continue and Copilot for Xcode caches (contents unconfirmed) are Trash-only too.
- **A `.review` item goes to the Trash**, except a `.safe` cache that only `RegrowthDetector` demoted
  (`.regrew(days:originalRisk: .safe)`): once the user ticks it, it takes the route it had as `.safe`.
- **Links that removed apps left in command folders have their own route**, `LeftoverCommandRemover`, because the engine refuses
  every path with a symlink. It is a Maintenance action: it takes only what `LeftoverCommandFinder` lists, only the link itself, to
  the Trash only, with the same exclusions, undo record and restore as a clean. The checks are in
  [phase-8](../features/phase-8-productivity-system.md#left-behind).
- **Native commands delete directly.** Maintenance and Homebrew actions (`docker system prune -f`, `brew cleanup`) run the
  tool's own command after a confirmation, with no Undo.
