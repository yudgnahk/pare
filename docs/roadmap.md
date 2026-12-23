# Roadmap

Status legend: `[ ]` todo · `[~]` in progress · `[x]` done

## v1.0 (target ≤ 31/12/2026)

Decided 2026-12-02: Pare is first in the release order. v1.0 is the free MIT app; Pro (open core) is out of
scope until after 1.0. Scope is rc.3, the Processes tab and a UI text cut. The text cut is a requirement, not polish.

### 1. rc.3

- [x] Fix the red CI on #100 and #101. `SnapshotFixturesTests.testScanFindingsLiveUnderTheFakeRoot` fails because the diagnostics fixtures (added with the block under the Smart Scan hero) use real paths: `/private/var/vm` and `/private/var/folders/deleted-open-files/node`.
- [x] Merge #99 (brew trust step), #100 (Smart Scan by category), #101 (fail-closed cleanup).
- [x] Project activity: drop `FETCH_HEAD` from `projectActivityGitMarkers` (`ScanPolicy+ProjectDependencies.swift:41`).
- [x] Hold-check every row, not only the top-40 `largestItems` (`ScanDashboardViewModel.publishPostScanDetails`, `:549`).
- [x] Safety review: Chrome `ScriptCache`, `~/.cargo/registry/src`, project-local `.cache/go-build` (#118). No cleanup path trusts a `.safe` label on Service Worker data (skipped as `.reviewRequired`); a folder holding a nested `.cache/go-build` is refused; `registry/src` stays Safe because cargo re-extracts it offline from `registry/cache`.
- [x] Rebase #84 (stuck iCloud uploads) onto rc.3 and fold its note into `DiagnosticsBlock`.
- [ ] Tag `v1.0.0-rc.3`; bump the tap cask by hand (`HOMEBREW_TAP_TOKEN` is unset).

### 2. Processes tab (#81)

#81 conflicts in `AppModelStore.swift`; rebase onto `release/2026-10` after rc.3. Its branch also adds a
Processes list to this file (`20851f5`); merge that into this section when rebasing.

- [x] **Paseo deep link** instead of the first-message snippet: project name + "Open in Paseo" (`paseo://h/<serverId>/agent/<agentId>`, untested live).
- [x] **Idle time.** Paseo agents: "idle 52 min". Other processes: "0 % CPU · N min" from 2 min, only while the tab is open.
- [x] **Select and quit.** Paseo agents close through Paseo, never by signal; MCP servers under an agent are not quittable alone.
- [x] **Rename or drop "Repeated processes".**
- [x] **Status-style layout, tree kept.** Cards: CPU · GPU · Memory · Swap · Free space · Network · Thermals (read-only), plus a status line instead of a health score.
- [x] Polish (2026-12-11): quit bar, 0 KB, % format, stable row order, VoiceOver, pause sampling while hidden.

### 3. UI text cut

Rules: page subtitles ≤ 6 words or none; one sentence per info line; say "Trash + Undo" once per screen;
details go into `.help` tooltips. Keep: Review tags, hold reasons and counts, "Trash" + Undo, every
confirmation sheet and the Deep Clean warning, Size-only rows not selectable, the FDA and scan-warning cards.

Wordiest screens. Words are counted in strings ≥ 30 characters, tooltips included; lines are at `7a92dc2`.

| # | Screen | ~Words | Main files |
|---|---|---|---|
| 1 | Smart Scan page | 590 | `ScanDashboardView`, `HeroScanView`, `ScanDashboardViewModel+CleanList`, `FullDiskAccessCard`, `CategoryBrowserList`, `CleanActionBar` |
| 2 | Homebrew Manager | 450 | `HomebrewManagerView`, `HomebrewCleanupSheet` |
| 3 | Disk Analyzer + Review tray | 255 | `DiskAnalyzerView`, `DiskReviewTray`, `DiskInspectorPane` |
| 4 | Clean confirmation sheets | 215 | `ScanDashboardView+CleanConfigs`, `CleanConfirmationSheet` |
| 5 | App Manager | 160 | `AppManagerView` |

Also wordy: Maintenance (descriptions in PareCore), History, Settings, and the Processes tab on #81.

**Smart Scan page**
- [x] `HeroScanView.swift:200` drop "Progress counts real checks…"; the "N of M checks" counter says it.
- [x] `HeroScanView.swift:203` → "Last scan <date>". The Trash promise already sits in `CleanActionBar.swift:39`.
- [x] `HeroScanView.swift:205` → "Find caches and leftovers you can let go."
- [x] `ScanDashboardView.swift:234-236` drop the subtitle under "What to clean" / "Browse by category".
- [x] `ScanDashboardView.swift:267` and `:285` drop the chart and "Largest items" subtitles.
- [x] `ScanDashboardViewModel+CleanList.swift:99-107` category subtitles ≤ 5 words, e.g. "Apps rebuild these.", "Next build is slower.", "Check before removing.", "Size only."
- [x] `ScanDashboardViewModel+CleanList.swift:184` → "N held back"; the reason goes to the tooltip.
- [x] `FullDiskAccessCard.swift:103-110` one sentence each, e.g. `:106` → "Found ~0. Full Disk Access is probably off."
- [x] `CleanActionBar.swift:37` → "Scanning…".
- [x] Bigger cuts (decided 2026-12-08, the owner approved for 1.0): categories start collapsed and keep the user's open/closed choice for the session; the "Largest items" card is gone; `CleanActionBar` has one primary "Move X to Trash" button (the selection) with Quick Clean / Deep Clean in a chevron menu, each still opening `CleanConfirmationSheet`. What the card did now lives on the folder rows: last-write label under the size (held rows keep their reason in the subtitle), "Include N recent items" and "Exclude from Scans" (the row's own findings, never a rolled-up parent such as `~/Downloads`) in the row context menu, and the reveal-failure banner at the top of "What to clean".

**Homebrew Manager**
- [x] `HomebrewManagerView.swift:102` → "Formulae, casks and updates".
- [x] `:423` (31 words) → "Auto casks update themselves. Upgrade All skips them."; the `--greedy` advice goes to the badge tooltip.
- [x] `:546` → "Installed outside Homebrew; a cask exists."
- [x] `:573` → "Homebrew isn't installed." next to the Install button.
- [x] `:463` → "Nothing to adopt."
- [x] `:684` drop; `:691` → "Self-updating cask: save your work first."
- [x] `:834` → "Updates itself"; the advice goes to the tooltip.
- [x] `:930-935` Leave Homebrew: 4 bullets → 2 ("Keeps the app and its data.", "Homebrew stops upgrading it.").
- [x] `HomebrewCleanupSheet.swift:76` drop; `:91` → "Deletes N items (~X). Not via the Trash."

**Disk Analyzer + Review tray**
- [x] `DiskAnalyzerView.swift:202` → "Measures one folder level at a time."
- [x] `DiskReviewTray.swift:121-131` 3 lines → 2: "N items (X) → Trash, restorable." and "Each finding is cleaned whole."
- [x] `DiskReviewTray.swift:145` → "Not in the latest scan; skipped."; `:161` → "Includes Review items."

**Clean confirmation sheets** (`ScanDashboardView+CleanConfigs.swift`)
- [x] `:10` Spotlight note → "Spotlight may reindex for a while."
- [x] `:21` + `:45` → one line: "N files → Trash · Undo available". Same for `:68` + `:99` and `:133` + `:156`.
- [x] `:26` drop (the subtitle `:55` says Safe only); `:80` → "Advanced items are never cleaned."
- [x] `:74-75` → "Every Safe and Review item, even unticked ones."
- [x] `:113` → "Includes Review items. Check them first."; `:140` → "N Review items (may include site data)".
- [x] Update the DEBUG previews in `CleanConfirmationSheet.swift:202-233` to match.

**App Manager**
- [x] `AppManagerView.swift:61` → "Update and uninstall apps".
- [x] `:668` → "Shared with other apps in this suite."
- [x] `:433` tooltip → "System app (protected)".

**Others**
- [x] `MaintenanceView.swift:12` → "Prune actions skip the Trash."; `MaintenanceAction.swift:38-80` one short line per action (the Docker texts run 25-35 words).
- [x] `HistoryView.swift:17` and `:33` say the same thing; keep one. `:109` → "Pare can no longer restore these."
- [x] `SettingsView.swift:90` drop the tagline.
- [x] #81: `ProcessesView.swift:12`, `:118-119` help texts; cut together with the status-style layout.

### Exit criteria

- [ ] CI green on `release/2026-10` after all merges, and on #79.
- [ ] Manual test script `docs/manual-test-1.0.md` (was in #79), steps 0–13, run on the 1.0 candidate installed from the DMG (not `make run-app`).
- [ ] Gatekeeper pass on a clean machine or a fresh user account, with the ad-hoc signed build.
- [ ] Quick Clean smoke test after #101's fail-closed change: Safe cache items still go to the Trash with Undo; refused items show a reason; with `lsof` working, nothing is refused for lack of an open-file snapshot.
- [x] `CHANGELOG.md` has a `1.0.0` entry in place of `[Unreleased]`.
- [x] Release notes for the GitHub release: `docs/release-notes-1.0.0.md`.
- [ ] #79 merged to `master`, `v1.0.0` tagged, tap cask bumped.

### Signing

Decided 2026-12-08: 1.0 ships ad-hoc signed; no Apple Developer account. Gatekeeper blocks the
first launch ("Open Anyway" in System Settings → Privacy & Security); Homebrew tap users need `brew trust` (#99).

Post-1.0 idea: a stable self-signed code-signing certificate so Full Disk Access survives updates (`docs/distribution-selfsigned.md`). Status: script and release wiring ready (`scripts/create-signing-cert.sh`, `SIGN_IDENTITY=… make release-adhoc`), untested live; needs Kelvin to create and install the certificate, then verify on macOS 27.

### Open decisions

- Rule A variant for held-back rows (proposed: running-app hold + project active within 3 days, without `FETCH_HEAD`).
- Chrome caches as Safe while Chrome is closed.
- #85 (one button per diagnostic) and #89 (Docker VM RAM, needs a Docker-running check): after 1.0 unless pulled in.

## Done

- **Phase 0 — Rename to Pare.** Bundle ID `com.yudgnahk.pare`.
- **Phase 1 — Quick wins.** AI tool caches, Homebrew download cache, installer files.
- **Phase 2 — Stale app versions.** Duplicate `.app` bundles grouped by bundle ID; older copies `.review`.
- **Phase 3 — App Manager.** Inventory, uninstaller with leftovers, Sparkle/MAS update checks. Doc: `docs/features/app-manager.md`.
- **Phase 4 — Homebrew Manager.** Formulae, casks, outdated, migrate, leave Homebrew. Doc: `docs/features/homebrew-manager.md`.
- **Phase 5 — Medium gaps.** Browser artifacts, project artifacts, Disk Analyzer, History export. The System Optimizer (admin tasks) is deferred: too risky without testing on several macOS versions.
- **Phase 6 — Developer breadth.** Package-manager caches, Spotlight project discovery. Doc: `docs/features/phase-6-developer-breadth.md`.
- **Phase 7 — Platform completeness.** Docker logs and build-cache actions, iOS backups, browser review data. Doc: `docs/features/phase-7-platform-completeness.md`.
- **Phase 8 — Productivity and system health.** Productivity caches, orphaned launch agents (report-only), Maintenance tab. Doc: `docs/features/phase-8-productivity-system.md`.
- **Phase 11 — UI redesign.** Adaptive light/dark tokens, category tiles, sidebar vibrancy, Disk Analyzer rewrite, "Tidewater" pass. Direction: `docs/design/ui-wow-audit.md`.
- **Docker VM memory note (2026-11-09).** Explain-only warning when Docker Desktop's VM may hold half of RAM while swap is high; reads `settings-store.json` read-only, one button opens Docker Desktop. Doc: `docs/features/docker-safety.md`.
- **iCloud stuck uploads (2026-10-18).** Explain-only warning when iCloud Drive cannot upload because storage is full; CloudDocs and iCloud Drive are never-clean; diagnostics now show their advice in the app.
- **2026-10-07 wave (#38–#69).** Safety gates, explain-only diagnostics, scan coverage and reclaim reporting. See `CHANGELOG.md` and `docs/architecture/cleanup-safety.md`.

## Phase 9 — Distribution

Done: hardened-runtime entitlements, privacy usage strings, app icon, `scripts/release.sh`, `make release`, CHANGELOG. Distribution is a GitHub Releases DMG; the Mac App Store sandbox cannot scan the full disk.
1.0 ships ad-hoc signed (decided 2026-12-08); the Developer ID and notarization items below are post-1.0.

- [ ] Code signing with a Developer ID Application certificate
- [ ] Notarize (`xcrun notarytool`) and staple (`xcrun stapler`) through `scripts/release.sh`
- [ ] Gatekeeper pass on a clean machine
- [ ] Tag v1.0.0 on GitHub with the signed `.dmg`
- [ ] Validate Maintenance actions on macOS 13, 14 and 15
- [ ] Phase 11 manual pass on real hardware: vibrancy, hover and press states, sheets, Reduce Motion

## Phase 10 — Selective Docker storage manager

Show what Docker stores and remove only exact, user-selected resources. `Docker.raw` is a sparse VM
disk: on 2026-07-30 it held 33 GB, of which only 2.9 GB (old build cache) was safely reclaimable;
18.5 GB were persistent volumes (one ArangoDB volume alone was 12.6 GB). `docs/features/docker-safety.md`
must be updated first to allow `docker volume rm <exact-name>` for a selected unused volume, while
still forbidding `docker volume prune`, `--volumes`, force removal and touching `Docker.raw`.

Removing the Maintenance `docker system prune -f` action ahead of Phase 10 was declined on 2026-10-03.

- [x] **10.1 Read-only inventory.** `DockerStorageInventory` actor parsing `docker system df`, `docker buildx du`, lists and inspect output. Report three numbers: `Docker.raw` allocation, Docker-managed usage, Docker-reported reclaimable. Per volume: size, kind, labels, Compose project, attached containers, inferred purpose or "Unknown". Survive Docker absent, daemon stopped, timeouts and odd output. Done in PareCore (`DockerStorageInventory`): confirmed docker on a local context only (#130, #141), `version`/`system df`/`system df -v`/`ps -a`; `buildx du` left out because buildx is a CLI plugin outside the confirmation; no UI yet (10.2/10.4).
- [ ] **10.2 Selection model.** A Docker card, never a scan finding. Sections for build cache, images, containers, volumes; every checkbox off by default; no cross-type select-all. Build cache `.safe`, stopped containers and unused images `.review`, volumes `.advanced`. Volumes attached to any container cannot be selected; named or > 1 GB volumes need the name typed.
- [ ] **10.3 Scoped actions.** Remove by exact ID or name only (Buildx ID filters, container ID, image ID, `docker volume rm <name>` without `--force`). Re-validate before each command, continue past single failures, re-measure, record to History, support cancel.
- [ ] **10.4 UX.** Stacked usage view, "Why is Docker.raw larger?" help, ownership evidence per volume, filters, offline and partial-failure states.
- [ ] **10.5 Verification.** Parser fixtures across CLI versions; tests that no command contains `system prune`, `--volumes` or volume force removal; selection empty by default; disposable Docker fixture; Intel and Apple Silicon.

## Phase 12 — Project dependency reclaim

Spec and reasons: `docs/features/project-dependency-reclaim.md`. 12.1 (SwiftPM `.build`, #44) and 12.2
slice 1 (#69, registered in the developer profile) are done. Duplicate Chrome `IndexedDB` in the CLI was fixed by #39.

- [ ] Broken venvs (dangling `bin/python`): report regardless of activity when a lockfile or manifest exists
- [ ] Manifest-only projects with a version-drift warning, only if users ask
- [ ] Result card: at critical pressure, space returns only after emptying the Trash
- [ ] Check git at scan time too: a tracked `node_modules` is listed today, then refused at cleanup

## Engineering follow-ups

- [ ] Run the whole test suite under XCTest. Nothing from #38–#69 has run locally (Command Line Tools only); CI must confirm `integration/2026-10-07` before merging to `master`.
- [ ] One running-process seam: `RunningAppChecking` (#48), `RunningAppsProviding` (#50) and `RunningExecutablesProviding` (#57) overlap, plus direct `NSWorkspace` reads in `CodexStagingRule` and `CaskLeaveHomebrew`.
- [ ] One free-space seam: `FreeSpaceProviding` (#48, statfs) and `VolumeFreeSpaceProviding` (#54), plus private readers in `DiskHeaderProvider`, `MemoryPressureRule` and `VolumeUsageModel`. The swap-plus-low-disk warning uses different thresholds in `DiskHeaderSnapshot` and `MemoryPressureRule`.
- [ ] One swap parser: `SwapUsageParser` (`DiskHeaderSnapshot.swift`) and `SwapUsageRule.usedBytes` both parse `sysctl vm.swapusage`. Also two `lsof` field parsers (`OpenFileSnapshot`, `DeletedOpenFilesRule`).
- [x] A `ScanFinding` copy helper that keeps every field. `GoCachesRule.annotated(with:)` drops `isSizeComplete`, so a cut-short Go cache loses its "at least".
- [x] `FindingDeduplicator` should pass `.diagnostics` findings through untouched; today a diagnostics path can raise or swallow a cleanable finding.
- [x] `isReclaimableVersionSibling` should also check `isNeverCleanPath`, and give a clearer skip reason ("kept: fewer than 2 newer versions").
- [ ] `CrashLoopRule` keeps its facts only in `reason`; move them to `FindingAnnotation`, as `RegrowthDetector` does with `.regrew(days:originalRisk:)`.
- [x] `RegrowthDetector`: a restored (undone) item looks 100 % regrown. Restores are now marked in the undo record (`CleanupItem.wasRestored`) and ignored.
- [x] `Tests/PareAppTests/DiskAnalyzerViewModelTests.swift` still builds a real `CleanupEngine()` (5 sites); switch to the hermetic fixture. Done 2026-12-11, plus the 3 `CleanupCoordinator()` sites in `ScanDashboardViewModelTests`.
- [x] The discovery-timeout notice shows only on the scan that ran discovery. Already correct: notice only when discovery ran (971dd7f).
- [x] Verified reclaim measures only the first finding's volume. Fixed 2026-12-11: a batch spanning volumes records no measurement and shows only the estimate.
- [x] History keeps a stale empty-the-Trash hint. Fixed 2026-12-11: shown only while a trashed item still exists.
- [x] Category and tool totals don't say "at least" when a size was cut short. Fixed 2026-12-11.
- [x] A symlinked home directory makes every cleanup item skip with no clear message. (SymlinkSkipSummary; mixed skips now summarised as N of M)

## Product backlog

- [x] Cache activity drives selection: hot rows start unchecked but selectable, the confirmation sheet says they will be re-downloaded, no "include all hot" (settled 2026-10-13, `docs/features/cache-activity.md`)
- [ ] "Safe Care": scan, select `.safe` only, confirm, clean, optional light maintenance, in at most 3 clicks; never `.review` or `.advanced`
- [ ] App Manager: hide system apps by default, multi-select with bulk uninstall and update, confirm every update (a single cask update runs `brew upgrade --cask --greedy` without asking today)
- [x] Maintenance: confirm Docker prune actions before running (they delete permanently), and fix the card layout. Needs a screenshot of the actual layout defect first.
- [ ] uv reclaim: a native `uv cache prune` / `uv cache clean` Maintenance action, never `--force`, no Undo (uv findings are `.advanced` until then). Later: adapters for pip, Poetry and pyenv (descriptors exist in `ToolCacheDescriptor`), user-added cache roots, and generic discovery by `CACHEDIR.TAG` (a hint only: tagged folders stay `.review`; check the tag's first 43 bytes)
- [x] A "space freed over time" ledger from cleanup history. Done 2026-12-11 (`CleanupLedger`, History header); an estimate from item sizes at cleanup time, not measured free space.
- [ ] Runaway system daemons: disk-write `.diag` reports, sustained CPU, known loop signatures (first: Photos syndication sync); explain-only. Doc: `docs/features/runaway-system-daemons.md`
- [ ] Category-level exclusions (today exclusions are paths only)
- [ ] Login items browser; large Mail attachments
- [x] ⌘1–⌘7 sidebar shortcuts (2026-12-11)
- [ ] First-launch onboarding, VoiceOver labels across modules (Processes rows done; icon-only buttons in Apps, Homebrew, Disk and Smart Scan labelled)
- [ ] Results: a per-tool filter chip; suggest the 1-day Docker build-cache action when disk is low
- [x] Disk Analyzer: "Run Smart Scan" should switch to the Smart Scan tab; skip reasons all read "policy check", and the review tray clears even when items were skipped. Done: it switches tabs, skips show the engine's reason, the tray keeps skipped items.
- [ ] Cap very large project-root sets (the store once held 495 roots)

## Scan coverage backlog

Not built yet, from field scans of a 228 GB Mac mini (2026-09-28 to 2026-10-03):

- [ ] `~/.cache/<tool>` caches no rule reports: `codex-runtimes` 1.5 GB, `kilo` 424 MB, `github-copilot` 274 MB, `hyperframes` 198 MB
- [x] ML model weights (`*.safetensors`, `*.gguf`, `*.pth`), e.g. `Application Support/tts` 1.7 GB, Hugging Face — explain-only `AIModelWeightsRule` (Hugging Face models, Ollama store, weight files in Application Support to depth 4; five largest)
- [x] Large old archives in Downloads (> 200 MB, > 90 days); never `.safe` for `.gpg`, `.age` or backup-named files — report-only `OldDownloadArchivesRule` (explain-only for now; a Review/Trash path is a later decision; encrypted, backup-named and installer zips are not reported)
- [x] Stale home dot-folders (e.g. `~/.9router` 2.1 GB, untouched > 90 days) — explain-only `StaleDotFoldersRule` (≥ 500 MB, newest write to depth 2 older than 90 days, credentials/shared stores and never-clean holders excluded; five largest)
- [x] VM disks: minikube (11 GB seen), lima, colima, Podman machines, Parallels/UTM/VMware Fusion bundles in their default folders — report-only `VMDiskImagesRule` (explain-only, delete via the owning tool); `~/.minikube/cache`, Podman's image store and VM bundles in custom locations not covered
- [x] Android emulator devices (`<name>.avd` under the AVD homes) — report-only `AndroidEmulatorImagesRule` (explain-only, delete via Device Manager or `avdmanager`); SDK system images not covered
- [x] Partial downloads and updater payloads (`*.tmp-*`, `.partial`, stuck `com.docker.install/in_progress`) — explain-only `PartialDownloadsRule` (browser partials and `.tmp-` names at the top of Downloads, Docker Desktop `in_progress`; ≥ 50 MB, idle ≥ 2 days, five largest)
- [x] Old Chrome `Versions`, extra Go toolchains, database dumps (`*.rdb`, `*.aof`, `*.sql`) — explain-only `BrowserOldVersionsRule` (Chrome, Chrome Beta, Edge, Brave: versions other than `Current`'s target, ≥ 100 MB), `GoToolchainsRule` (developer: all but the newest `golang.org/toolchain@…` in the module cache and `~/sdk/go*`), dumps ≥ 200 MB via `LargeFilesRule`
- [ ] `.app` bundles outside `/Applications`, version managers, Homebrew `Library/Taps`, duplicate clones
- [x] A large-file rule (`largeFileThresholdBytes` only filters the detail list today) — explain-only `LargeFilesRule` (files ≥ 1 GB untouched 30 days in Desktop, Documents, Downloads, Movies; depth 6, 100k entries, 10 s; five largest)
- [ ] Discovery: skip folders named in MCP configs (`uv run --directory`), `actions-runner/externals` and a custom `GOMODCACHE`; collapse empty `.turbo` / `node_modules` rows
- [ ] Suggest `.metadata_never_index` for dependency trees (95 % of indexed `.js` files sat in `node_modules`)
- [x] An "unaccounted space" line in the disk header — Disk Analyzer header at a volume root
- [ ] `--json` output for the CLI
- [ ] Large `.app` bundles or packages inside iCloud-synced Desktop/Documents (`brctl status` prints `Desktop & Documents: current=YES`); Finder's `FXICloudDriveDesktop` default is unreliable

From the 2026-12-10 field scan (`docs/features/missed-disk-hogs-20261210.md`, triage of what Pare missed):

- [ ] Staged and current-symlink versions: `VersionSiblingsRule` ignores dot-prefixed siblings (`~/.local/share/cursor-agent/versions/.2026.*`, 0.9 GB) and `_versions/<n>` beside a `current` symlink (devin, 0.6 GB); group them with the live version, keep its target, offer the rest as `.review`
- [x] Explain-only: "npm project, `node_modules` > 200 MB, no pnpm lockfile; pnpm would share one store" (never offer deleting `node_modules`) — `NpmDuplicateDependenciesRule` (developer profile, project roots and their direct children, five largest)
- [x] Show "System, not measurable" rows (`/private/var/db`, Spotlight, Preboot, AssetsV2) so scan totals reconcile with used space; no actions — Disk Analyzer at `/` or `/System/Volumes/Data` lists the other APFS volumes (`diskutil apfs list -plist`) and "Unaccounted" (root-only folders, Spotlight, snapshots), adding up to used space (`VolumeAccounting`)
- [ ] Clone-aware sizes: label pnpm >= 12 `node_modules` and uv venvs "shared with the store", show an estimated gain, keep them out of reclaimable totals; verify with `df`
- [ ] Orchestrator backups in `~` (`.<orchestrator>.bak-<ts>`, 6 GB in 2 h): extend `StaleUpgradeBackupsRule`, keep the newest, `.review`
- [ ] Merged agent worktrees (`~/.<orchestrator>/worktrees/<project>/<n>`, 2 GB): `.review` finding that runs `git worktree remove` via `GitLocator` only; needs a `CleanupEngine` arm and safety review
- [ ] "Tool no longer used" signal for home dot-folders and plugin deps (binary missing, or no write for N months); fold into the stale dot-folder line above (`~/.codeium`, `~/.rembg`, `~/.antigravity`, opencode `node_modules`)
- [ ] Unused apps with data (Blender, kiro-cli): a Smart Scan suggestion from App Manager last-used dates, handing off to the uninstaller
- [ ] Flutter `~/fvm/versions/*` and `~/.pub-cache` idle for months (2.1 GB), `.review` (extends the version-managers line)
- [ ] Growth mode acceptance (Part B3): default "Top growers, 7 days" view grouped by owner; snapshot depth 3 under dot-dirs and `~/.local/share`
- [ ] Failed cask upgrades: `/opt/homebrew/Caskroom/<token>/<ver>.upgrading` (+ `.metadata/<ver>.upgrading`) beside a current version, ≥ 7 days, no `brew` running; `.review`, own `CleanupEngine` arm (1 GB seen)
- [ ] pnpm via corepack: offer corepack's native `pnpm-native` Mach-O as a confirmable candidate so `PnpmOldStoreRule` can run; today an unconfirmed pnpm reports nothing and says nothing
- [ ] "Not my repo" project flag: client repos get Review only for project-local caches (workaround today: an exclusion)

## Long-term direction: machine-wide storage inventory

Not started. One inventory of the whole machine with several persona views, instead of more
special-case rules. Decisions so far: persona detection is automatic and non-exclusive; unknown
hotspots are shown but never cleanable; descriptors for repeated patterns, Swift code for complex
stores; no big-bang rewrite.

## Field notes

Measured facts that shaped the rules. Keep them in mind before changing a gate.

- **Trust `df`, not `du`.** pnpm hard links: deleting 152 artifact folders freed 7.26 GB by `df` against 8.0 GB by `du`. uv clonefiles: `du` showed 27 GB in uv's cache, `uv cache clean` freed about 1 GB. Most of it (19 GB in `archive-v0`) was 43 tool environments each carrying a 350 MB tree-sitter pack.
- **Deleted-but-open files can beat any cache.** On 2026-10-02, 18 `claude` processes held 3.85 GB of deleted binaries; swap was 10 GB.
- **Go caches are a working set.** `go-build` was trashed at 6.93 GB and was back to 1.3 GB three hours later.
- **WAL-unsafe VACUUM backfires.** One vacuum reclaimed 8 MB and left a 1.3 GB `-wal`. Messages `chat.db` is never vacuumed: a daemon keeps it open.
- **Google identity caches** (`GIPPseudonymousID`, `CCTClearcutLogger`) are rewritten at about 50 MB/s after deletion.
- **OpenCode `storage` is live:** `session_diff/` is still written even though `message/` and `part/` are legacy.
- **`Docker.raw` sizes lie.** 28 GB allocated against 60 GB apparent; reading the logical size once produced a 1.13 TB total on a 256 GB disk. Use allocated size and keep `.advanced` out of totals.
- **Reconstructible caches carry no multi-day gate** because the big ones are hot anyway: Chrome Cache about 600 MB, Service Worker 455 MB, `~/.npm/_npx` 1.18 GB, OpenCode cache 864 MB (2026-07).
- **Folder age:** `atime` is unreliable on APFS, and a dependency folder's mtime is its install date.
- **Speed:** one `git ls-files` per candidate blew the scan budget, so git evidence is one query per scan. Parallel rules with nested `withTaskGroup` plus actors returned empty results.
- **Project discovery:** the root store once held 495 roots, 356 under `go/pkg/mod`. Spotlight finds no `.git` folders at all. 1,875 of 2,080 `package.json` hits sat inside `node_modules` (2026-10-07).
- **iCloud's staged upload copy is not extra disk.** A 10 GB bundle stuck uploading for 57 days showed 10 GB in `CloudDocs`; moving it out dropped `CloudDocs` to 22 MB but free space did not rise. Treat stuck uploads as a backup problem, never as reclaimable space.
- **Deliberately not artifacts:** `.swiftpm` (committed schemes), `.terraform` (backend state, needs credentials to rebuild).

## Won't build

Malware scanning, a menu-bar system monitor (CPU, fans, temperatures), cloud-provider cleanup, photo or AI duplicate finders, macOS
update installation. An AI auto-approver for agent waves (Jev AI) was evaluated on 2026-09-27 and
rejected: labels with no reasoning, self-reported benchmarks, and code sent to a third party.
