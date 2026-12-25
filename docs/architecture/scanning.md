# How a scan works

`ScanRunner` runs a list of `ScanRule`s, removes duplicates and returns a `ScanReport`. What happens to a finding
afterwards is in [cleanup-safety.md](cleanup-safety.md).

## Rules and profiles

- A rule declares `targetDirectories` and an `include` test per file, or a `customScan` when it has to reason about
  folders (siblings, versions, whole caches). A custom scan replaces the file walk.
- `RiskLevel`: `safe` is ticked for the user, `review` needs a tick, `advanced` is report-only and the engine refuses it.
- The app runs `RuleCatalog.all` (60 rules, deduplicated by ID) in one pass. Profiles (`baseline`, `developer`,
  `designer`, `video-builder`) exist only for the CLI.
- `customScanThrowing` lets a failing rule show as failed; `customScanResult` lets one that ran out of time return a
  partial result with a notice. Neither may look like "found nothing".
- `FindingDeduplicator` counts each path once when rules overlap. `.advanced` findings never count as reclaimable.
  A folder around one is size only too, also around a diagnostic about something to keep (`ReportOnlyHolders`).
- An exclusion list that exists but can't be read leaves nothing `.safe`.
- `FullDiskAccessChecker` guesses from unreadable Library folders whether Full Disk Access is missing, for the card in the app.
- A rule that reads a fixed folder (browser profiles and caches, device backups, Docker's containers) lists it through
  `KnownFolderAccess`: absent says nothing, a permission error puts the folder into `ScanRuleResult.unreadablePaths` and
  so into `ScanReport.unreadableLocations`, any other error stays a partial result. It lists, because macOS can hide a
  protected folder from `fileExists`, and never lists a cloud-only folder. Reporting changes no finding.
- `UnreadablePlaces` turns those paths into names for the app: one per browser, then Desktop, Documents, Downloads,
  backups, the Trash, other apps; at most three, then "and N more". Temp folders of macOS services under
  `/private/var/folders` are counted, never named, and raise no warning alone; they still make a growth snapshot
  incomplete. While the Full Disk Access card shows on the results it carries the names and the warning line stays out,
  so one thing says it, next to the button. With access on, the line does not ask for it again.
- `FullDiskAccessGuide` picks the card's text, button name and links by macOS version: before 27.3 the link opens the list
  with Pare in it; from 27.3 the user adds Pare by hand, so the card lists five steps. An unknown newer macOS gets the steps.

## Order and concurrency

- Rules with a custom scan run side by side in `RuleLanes`: half the cores, at most 5 plain `Task`s, `startsEarly` rules
  first. Rules that need file listings run one at a time in `ScanRunner`'s own task.
- **Never put rules in a task group.** Nested `withTaskGroup` over actors returned empty results on Swift 5.9.
- The report is always in rule order.
- State that other rules' checks read (for example `GoCacheLocations`) must be ready in `ScanRule.prepare`, which runs
  for every rule before any scan.

## Sizing folders

- `FileSystemUtils.directorySize` and `directoryUsage` go through `DirectorySizeWalk`: `getattrlistbulk` directly
  (`BulkDirectoryReader`), joined by up to 6 helper threads shared by all walks (`SizeWalkHelpers`). Only the calling
  thread checks cancellation and the deadline, because helpers run outside its task.
- Sizes are allocated sizes. Every hard-linked name counts. Symlinks and other volumes are never entered.
- Cloud-only (`SF_DATALESS`) folders are never opened: listing one downloads it.
- The Disk Analyzer skips `/`'s own aliases (`FileSystemUtils.isRootAlias`: `/.nofollow`, `/.resolve`), which would
  count the disk again.
- `ScanEnvironment.listings` (`DirectoryListingIndex`) keeps folder listings for one scan, at most 300k entries, so rules
  that walk the same trees read them once. Nothing is reused by a later scan: a root's mtime misses nested changes.

## Path matching

`ScanPolicy` matches whole path components, lowercased, never substrings: `/library/pnpm` must not cover `pnpm-old`, nor
`uv` cover `uvicorn`.

- Allow-list markers (`lowImpactMarkers`, `reconstructibleCachePathMarkers`, `cleanupPersonaComponentMarkers`) go through
  `containsAnyMarker(…, wholeComponents: true)`.
- One known root goes through `isEqualToOrDescendant(candidate:root:)`, or `isCanonicallyEqualToOrDescendant` when
  `/tmp`, `/var` or `/etc` may be spelled either way.
- Temp folders are low impact only under `/private/tmp`, `/private/var/tmp`, or a `tmp`/`temp`/`TemporaryItems` folder
  under `/private/var/folders` (`isTemporaryLocation`), never a project's `tmp/`.
- Chromium cache names (`GPUCache`, `Code Cache`, `ShaderCache`, `Service Worker`, …) pass only directly inside a known
  browser root or profile (`isChromiumProfileFolderPath`).
- Sensitive and app-state markers win over allow-lists: sign-in and history names, SSH keys, VS Code settings and the settings
  of every JetBrains IDE.
- Application and command folders come from `ScanEnvironment`, never from a literal, so tests never see the real Mac.

## Minimum ages

| Category | Age |
|---|---|
| Caches, temporary files | 3 days |
| Logs and crash reports | 1 day |
| Installer files, project artifacts | 7 days |
| Device backups, orphaned launch agents | 30 days |
| Package and toolchain caches, browser disk/shader/code caches, wrong-platform files | none |

`ScanPolicy.effectiveAgeDate(from:)` takes the older of a folder's creation and modification dates, because tools such as
JetBrains reset the modification date of folders they no longer use.

## Who a finding belongs to

`OwnerResolver` (`Sources/PareCore/Owners/`) names the app, tool or project behind a path; `ScanReportAnnotator` uses it
for `sourceApp(for:)`. `appRollups(from:)` gives totals per app with the 10 largest files of at least 1 MB; apps under
1 MB go into "Other". `KnownOwners` holds the known names.

## After the scan

- **Growth.** Each scan saves a `GrowthSnapshot` (per category, plus reclaimable paths of at least 10 MB; the last 30 in
  `~/Library/Application Support/Pare/growth`) for "Grew since last scan", which names at most three owners (the folder
  name when none is known) and keeps the full list in its tooltip. Only a complete scan is a baseline: no failed
  or stopped rule, unreadable location or cut-short size.
- **Regrowth.** `RegrowthDetector` moves a `.safe` cache that keeps coming back to `.review`. Items put back by Undo don't
  count.
- **Activity labels.** See [cache-activity.md](../features/cache-activity.md).
- Growth and labels run after the results appear and are dropped when a newer scan has started.
