# Plan: Scan everything

Status: proposed (2026-10-21). Size L, four PRs.

## Context

Smart Scan only looks where one of the 49 rules (`RuleCatalog.all`) looks. A 40 GB screen recording in
`~/Movies/old`, a forgotten `.iso` in `~/Documents` or a 9 GB `.qcow2` in a dot folder stays invisible.
"Scan everything" is a second, opt-in pass that walks the home folder for **large files outside every rule's
coverage** and lets the user trash them one at a time, through the same engine and undo.

How it relates to the roadmap:

- **Hidden space** (`roadmap.md` "Hidden space") is about space Pare cannot *read* (root-only paths, the APFS
  vs. scan gap). This plan only covers readable files under `~`; it never touches that card and adds nothing
  to "Unaccounted". Paths the walk cannot read feed the same unreadable-locations list.
- **Machine-wide storage inventory** (Long-term) is a full inventory with persona views. This is a narrow
  candidate list, not an inventory: no per-folder totals, no persona logic. Its walker (`HomeFileWalker`) is
  written so the inventory can reuse it later.
- **Scan coverage backlog**: replaces "A large-file rule"; covers "Large old archives" outside `~/Downloads`
  (`InstallerFileRule` keeps Downloads/Desktop installers). VM disks of minikube/lima/colima appear here as
  report-only until a dedicated rule exists.

## Decisions

1. **v1 junk = large files only**, each labelled with a kind (archive, disk image, video, VM disk, model
   weights, other) and last-modified age. Floor `ScanPolicy.userFileFloorBytes` = 100 MB (the 50 MB
   `largeFileThresholdBytes` produces thousands of rows on a dev Mac). Duplicates, orphaned build folders and
   stale-media heuristics are later phases: each needs evidence (hashing, project roots, usage) v1 lacks.
2. **Roots: `~` and `/Users/Shared` only.** `/Applications` belongs to App Manager, `/Library` and
   `/private/var` to Hidden space. Walking from `~` stays on the Data volume, so firmlinks never double count.
   Never cross a mount point (`st_dev` differs from the root's), never follow symlinks, never descend into
   packages (`.app`, `.photoslibrary`, `.pvm`, `.utm`, `.vmwarevm`, `.fcpbundle`, `.logicx`, `.musiclibrary`,
   `.xcarchive`, `.framework`, `.bundle`). External, network and File Provider volumes are out.
3. **Sizes are allocated, not logical** (`st_blocks * 512`), so sparse files report real usage. Files with
   `st_nlink > 1` are counted once per `(dev, ino)` and shown as "frees nothing while other links exist"
   (report-only). For the final candidates only, read `ATTR_CMNEXT_PRIVATESIZE` (getattrlist) so an APFS
   clone shows "frees up to X"; if unavailable, say "up to".
4. **Never trashable by default.** Findings are `.review` at most, in a new `ScanCategory.largeFiles` that
   no bulk action selects (Quick Clean, Deep Clean, Select All Safe, category toggles). Each item needs its
   own checkbox. Many are `.advanced` report-only (see "Surfacing"). Not added to reclaimable totals or growth
   snapshots; shown as "Other large files: X GB, your call".
5. **Evidence pinned at scan time.** Each finding carries `FindingAnnotation.userFile(UserFileEvidence)`
   (`dev`, `ino`, allocated size, mtime, link count, kind). `CleanupEngine` refuses an item whose evidence no
   longer matches, so a file replaced after the scan is never trashed.
6. **Dedup against rules, two ways.** (a) Prune at walk time: `ScanPolicy.ruleOwnedRoots(home:)` (e.g.
   `~/Library/Caches`, `~/Library/Logs`, `~/Library/Developer`, `~/.npm`, `~/go/pkg/mod`) are skipped
   outright. (b) Drop any candidate equal to or inside a path from the latest Smart Scan report
   (`isCanonicallyEqualToOrDescendant`), `.advanced` and diagnostics included. Scan everything requires a
   completed Smart Scan of the current session; a new Smart Scan clears its results.
7. **UI: a second pass inside Smart Scan, not a new destination.** After results, a "Look beyond known
   junk" button starts it; results land in an "Other large files" card below the categories. Disk Analyzer's
   "Add to Review" also accepts `.review` scan-everything findings (`DiskReviewResolver` gets them as extra
   findings). Clean flow stays tray / card → `CleanupCoordinator` → `CleanupEngine.clean`; no direct delete.
8. **Bounded by construction.** One sequential walk (`DirectoryListing` readdir + `lstat` on regular files
   and directories only), an explicit directory stack, no stored tree. Candidates kept in a min-heap capped
   at 1,000. Budgets: 5 M entries, 180 s wall clock, directory stack cap 200 k. Target extra RSS < 100 MB.
   Cancellation checked every 1,024 entries. Progress throttled to 4 Hz.

## Surfacing rules (`ScanPolicy+UserFiles.swift`)

Never surfaced (pruned, no finding): `isNeverCleanPath` and `isDockerNeverDeletePath` trees,
`~/Library/Mobile Documents`, `~/Library/Application Support/CloudDocs`, `~/Library/CloudStorage` (File
Provider: trashing deletes on every device), `~/Library/Mail`, `~/Library/Messages`, `~/Library/Keychains`,
`~/Library/Containers/com.apple.*`, `~/Library/Group Containers`, `~/.Trash`, `isSearchIndexSensitivePath`,
`containsSensitiveDataMarker`, `ExclusionList` entries, packages from decision 2.

Report-only (`.advanced`, shown with size and reason, no checkbox):

- Inside a git work tree (a `.git` entry seen in the directory or an ancestor on the stack).
- Under a home dot folder (`~/.ollama`, `~/.lima`, `~/.colima`, `~/.minikube` …): tool-owned state.
- Under `~/Library` (app data, owned by the app).
- VM disks (`.qcow2`, `.vmdk`, `.vdi`, `.raw`, `.img` outside Downloads), `.sparsebundle` / `.sparseimage`.
- Hard-linked (`st_nlink > 1`), or modified within `userFileMinAgeSeconds` (7 days).

Selectable `.review`: everything else, i.e. regular files ≥ 100 MB, ≥ 7 days old, in user-visible folders.

## Phase 1 — Core walker and policy (PareCore only, no UI)

- [ ] `Sources/PareCore/Scanning/HomeFileWalker.swift`: stack-based walk over `DirectoryListing`, `lstat`
      per regular file and directory, `st_dev` mount check, symlink skip, package skip, `.git` tracking,
      prune predicate injected. Emits `UserFileCandidate` only above the floor; budgets as init parameters.
- [ ] `HomeFileWalker` reports `WalkOutcome` (candidates, unreadable paths, `stoppedBy: .entries/.time/
      .cancelled/nil`, entries visited) so the UI can say "stopped early".
- [ ] `Sources/PareCore/Scanning/BoundedTopFiles.swift`: min-heap keeping the N largest by allocated bytes.
- [ ] `Sources/PareCore/Scanning/ScanPolicy+UserFiles.swift`: `userFileFloorBytes`, `userFileMinAgeSeconds`,
      `isNeverSurfacedUserPath`, `userFileRisk(_:evidence:now:)`, `ruleOwnedRoots(home:)`,
      `userFileKind(for:)`. Uses `isEqualToOrDescendant`, never `path.contains`.
- [ ] Add `~/Library/CloudStorage` to `neverCleanUserDataComponentSequences`
      (`ScanPolicy+NeverClean.swift`); it is unprotected today.
- [ ] `Sources/PareCore/Models/ScanModels.swift`: `ScanCategory.largeFiles`; `FindingAnnotation.swift`:
      `.userFile(UserFileEvidence)`. Update `Sources/PareApp/Theme/CategoryStyle.swift` and
      `ScanPolicy+Age.swift` switches.
- [ ] `Sources/PareCore/Scanning/LargeFileScanner.swift`: runs the walker on `~` and `/Users/Shared`, drops
      candidates covered by a given `ScanReport`, resolves private size for survivors, builds findings.
      Takes `ExclusionList`, `ScanEnvironment`, a clock and a `FileTraversing`-style walker seam.
- [ ] Tests, `Tests/PareCoreTests/HomeFileWalkerTests.swift` (temp-dir fixtures, small files with the floor
      injected as 1 byte):
  - [ ] symlinked directory and file are not followed or reported
  - [ ] a directory flagged as mount point (injected predicate) is skipped
  - [ ] `.app` and `.photoslibrary` contents are never visited
  - [ ] files under a folder with `.git` are tagged in-repo, siblings listed before `.git` included
  - [ ] hard link pair counted once and tagged linked
  - [ ] entry budget and time budget (injected clock) stop the walk with `stoppedBy` set
  - [ ] cancellation stops within one check interval
  - [ ] excluded and never-surfaced subtrees produce no candidates and no visits
- [ ] Tests, `Tests/PareCoreTests/UserFilePolicyTests.swift` (table-driven): risk per location
      (Movies → `.review`, `~/Library/...` → `.advanced`, `~/.lima/...` → `.advanced`, CloudStorage → never),
      age gate at 7 days ± 1 s, kind per extension, `uvicorn`-style near-miss names not matched.
- [ ] Tests, `Tests/PareCoreTests/LargeFileScannerTests.swift`: candidate inside a rule finding is dropped;
      candidate equal to an `.advanced` finding is dropped; heap keeps the 1,000 largest; unreadable paths are
      returned, not swallowed.
- [ ] `BoundedTopFilesTests`: order, cap, ties.

## Phase 2 — Engine gate

- [ ] `Sources/PareCore/Cleanup/CleanupEngine.swift`: a mandatory arm for `.largeFiles`, before the generic
      allow-list (`policyRejection` would refuse these paths):
  - [ ] require `.userFile` evidence; re-`lstat` and compare `dev`, `ino`, size, mtime → else
        `.userFileChanged`
  - [ ] re-run `isNeverSurfacedUserPath`, `isNeverCleanPath`, exclusions, symlink component check;
        require a regular file (no folders in v1) and `st_nlink == 1`
  - [ ] age re-check with `userFileMinAgeSeconds`
  - [ ] in-use check with `failClosedWithoutSnapshot: true`
- [ ] `quickClean` / `deepClean` drop `.largeFiles` findings with a new `CleanupError.needsExplicitSelection`;
      only `clean(findings:)` (selected items, disk review tray) can trash them.
- [ ] Undo uses the existing `CleanupTransaction`; no change beyond recording the category.
- [ ] Tests, `Tests/PareCoreTests/UserFileCleanupTests.swift` with `HermeticCleanupFixture`-style injected
      trash, open files and clock:
  - [ ] evidence matches → trashed, transaction saved, restore puts it back
  - [ ] file replaced (new inode), resized, or touched after scan → `.userFileChanged`
  - [ ] missing evidence annotation → refused
  - [ ] `deepClean(confirmed: true)` with a `.largeFiles` finding → `.needsExplicitSelection`
  - [ ] open-file holder → `.inUse`; snapshot unavailable → refused
  - [ ] path now excluded, symlinked parent, hard link, CloudStorage path → refused
  - [ ] `.advanced` `.largeFiles` finding → `.advancedRiskBlocked`

## Phase 3 — App surface

- [ ] `Sources/PareApp/ViewModels/LargeFilesScanModel.swift` (`@MainActor`): start/cancel, generation tied
      to the Smart Scan report, progress (entries, bytes seen, current folder), outcome notice, selection set
      that starts empty and never joins `ScanSelectionModel`'s bulk actions.
- [ ] `Sources/PareApp/Views/SmartScan/OtherLargeFilesCard.swift`: rows with kind icon, size ("frees up to"
      for clones), age, Reveal, Exclude (via `ExclusionListViewModel`); report-only rows show the reason, no
      checkbox. Sort by size; filter by kind.
- [ ] `ScanDashboardView.swift`: "Look beyond known junk" button once a complete scan exists; card below
      categories; clear on rescan. Not part of `CleanActionBar` totals.
- [ ] `CleanupCoordinator.swift`: `PendingCleanup.largeFiles`; confirm routes to `engine.clean`.
      `CleanConfirmationSheet` lists every file by name for this kind, no "select all".
- [ ] `DiskAnalyzerViewModel.swift` / `DiskReviewResolver.swift`: findings provider returns Smart Scan
      findings plus `.review` large-file findings; `.advanced` stays excluded as today.
- [ ] Full Disk Access: reuse `FullDiskAccessChecker` / `PermissionCoachingModel`; show the unreadable count.
- [ ] Snapshot scene in `Sources/PareApp/Debug/SnapshotRenderer.swift` + `SnapshotFixtures` for the card.
- [ ] Tests, `Tests/PareAppTests/LargeFilesScanModelTests.swift`: selection empty after scan; Smart Scan
      "Select all safe" / Deep Clean never include `.largeFiles`; rescan clears results; cancel keeps none.
- [ ] Tests, `DiskReviewResolverTests.swift`: a `.review` large-file finding resolves `.covered`; an
      `.advanced` one resolves `.notCandidate`.
- [ ] `CleanupCoordinatorTests.swift`: `.largeFiles` confirm sends exactly the selected findings.

## Phase 4 — Measure, then document

- [ ] CLI flag `--large-files --root <dir>` in `Sources/PareCLI/main.swift` (thin wrapper) to measure on a
      chosen subtree, printing entries, seconds and peak RSS (`task_info` `phys_footprint`).
- [ ] Measure on `~/Projects` first, then `~`, one at a time with Activity Monitor open; stop if RSS passes
      300 MB. Record numbers in `docs/features/large-files.md` (spec + field notes).
- [ ] Update `CLAUDE.md` Known State and `docs/roadmap.md` (the backlog "A large-file rule" item).

## Later phases (not v1)

- Duplicates among the found large files only: size bucket → first/last 1 MB hash → full hash on demand.
- Old archives and disk images < 100 MB but > 90 days, outside Downloads.
- Orphaned build folders (`node_modules`, `target`, `.build`) outside registered project roots, as
  report-only first, reusing `ProjectDependenciesRule` evidence.
- Large packages (`.app` outside `/Applications`, media libraries) sized once and shown report-only.
- Parallel walk per top-level home child, only with a benchmark showing it helps.

## Open questions

- Should the walk include `~/Library` at all? Everything there is report-only in v1; skipping it saves time
  but hides big app data (e.g. `Application Support/tts` 1.7 GB).
- Is 100 MB / 1,000 rows the right floor and cap, or should the floor follow disk pressure like
  `ProjectDependenciesRule` tiers?
