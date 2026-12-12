# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project: Pare (Pure Swift)

macOS 13+ disk cleanup tool with three targets sharing a single core library.

## Stack

Swift 5.9 | SwiftUI + AppKit | Swift Package Manager | XCTest | macOS 13+

## Architecture

```
Sources/
  PareCore/       # Library — no UI dependencies
    Models/             # ScanFinding, ScanReport, ScanCategory, RiskLevel
    Scanning/           # ScanRule protocol, ScanRunner, FileSystemTraversal, RuleCatalog, ScanPolicy, FileSystemUtils
    Rules/              # One file per ScanRule implementation
    Cleanup/            # CleanupEngine (actor), CleanupTransaction, ExclusionList
    ScanReportAnnotator.swift  # App-to-findings attribution (sourceApp, appRollups, TopFile)
  PareApp/        # SwiftUI macOS app target
    ViewModels/         # ScanDashboardViewModel (@MainActor ObservableObject)
    Views/              # ScanDashboardView + Components/
    Theme/              # AppTheme
  PareCLI/        # CLI diagnostic runner — secondary tool for fast testing only
    main.swift          # @main struct, argparse, formatted output
Tests/
  PareCoreTests/  # XCTest — ScanRunnerTests, ScanIntegrationTests,
                        #          CleanupEngineTests, ExclusionListTests
```

## Commands

```bash
make build                          # swift build
make test                           # swift test
make start                          # baseline profile scan via CLI
make run-app                        # launch SwiftUI app (runs unified scan — all rules)
make run PROFILE=developer TOP=50   # CLI only: profiles: baseline|developer|designer|video-builder
swift test --filter ScanRunnerTests # run a single test class
```

## Core Concepts

**ScanRule protocol** — each rule declares `targetDirectories`, an `include` predicate for per-file matching, and an optional `customScan` for directory-level reasoning (bypasses the traversal loop). All rules are `Sendable`.

**RiskLevel** — `safe` (auto-deletable), `review` (warn user), `advanced` (detect/report only; CleanupEngine hard-blocks deletion).

**ScanProfile / RuleCatalog** — four profiles (`baseline`, `developer`, `designer`, `video-builder`) exist for the CLI. The SwiftUI app uses `RuleCatalog.all`, which unions all profiles (**52 unique rules**, deduplicated by rule ID) so every category is always scanned in one pass. There is no profile picker in the app. `FullDiskAccessChecker` heuristics surface first-run coaching when protected Library paths are unreadable.

**ScanPolicy** — static guardrail layer shared by scanning and cleanup. Defines protected/sensitive path markers, app-state-sensitive paths (VS Code settings, SSH keys, and all major JetBrains IDEs: IntelliJ, PyCharm, WebStorm, PhpStorm, Rider, CLion, RubyMine, Android Studio, Fleet, Aqua, DataSpell, RustRover), persona path markers, per-category minimum ages (logs: 1 day; build artifacts: none; caches: 3 days default), and the large-file threshold (50 MB). Every path must pass `isLowImpactPath`, `matchesPersonaPath`, or `isWrongPlatformBinary` before it can be cleaned. `isWrongPlatformBinary` is a narrow bypass for Windows/Linux binaries at the top level of `~/Downloads` only. `effectiveAgeDate(from:)` returns the oldest of creation/modification date for directories so that JetBrains migration activity (which resets mtime) cannot defeat the age gate.

**CleanupEngine (actor)** — `quickClean` (safe only), `deepClean` (safe + review, requires `confirmed: true`), `clean` (generic). Always moves to Trash (never permanent delete). Re-verifies ScanPolicy on every item at cleanup time as a belt-and-suspenders check. Persists `CleanupTransaction` JSON records to `~/Library/Application Support/Pare/transactions/` for undo/restore.

**ExclusionList** — user-defined path exclusions (prefix on whole path components, or exact). Loaded by `ScanRunner` and checked after rule matching; persisted to `~/Library/Application Support/Pare/exclusions.json`.

**ScanReportAnnotator** — maps `ScanFinding` paths to source apps (`sourceApp(for:)`) using ordered path-pattern matching plus reverse-DNS bundle ID extraction from `~/Library/Caches/`. `appRollups(from:)` returns per-app totals with the top 10 files ≥ 1 MB each; apps below 1 MB total are folded into "Other".

## Verification (after any code change)

```bash
make build        # must compile clean
make test         # must pass
make run-app      # launch the SwiftUI app and exercise the changed feature manually
```

**Command Line Tools-only machines (no Xcode.app):** `make build` and `make run-app` work, but `make test` fails with `no such module 'XCTest'` because Apple's Command Line Tools ship neither XCTest nor swift-testing's `Testing` module. This is an environment limitation, not a regression. On CLT-only machines the Makefile also pins `SDKROOT` to `MacOSX26.sdk` when present, because the macOS 27 SDK turns `@State` into a macro whose plugin ships only with Xcode. Plain `swift build` needs `SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk`. To run tests locally, install Xcode or a swift.org toolchain (e.g. via `swiftly`), which bundles XCTest; otherwise rely on CI (`macos-26` runner with Xcode).

**Dev signing (`scripts/sign-app.sh`):** `make run-app` signs the bundle after assembling it. An ad-hoc signature's designated requirement is just the cdhash, so it changes on every rebuild and macOS drops the app's Full Disk Access grant with it. Signing with a real certificate (Developer ID first, else Apple Development; override with `SIGN_IDENTITY`) plus `--identifier com.yudgnahk.pare` yields an identifier + anchor requirement that is stable across rebuilds, so FDA only needs granting once. With no identity available the ad-hoc signature is kept and the script says so; if signing fails it re-applies ad-hoc so the bundle still launches.

## Priorities

**The SwiftUI app (`PareApp`) is the primary deliverable.** The CLI is a secondary diagnostic/fast-testing tool. When implementing features, focus on the app experience first. CLI updates are optional and only warranted when trivial (e.g. already using a shared core utility).

## Conventions

- New scan rules go in `Sources/PareCore/Rules/` and must be registered in `RuleCatalog`.
- Rules that need sibling-directory comparison (e.g. version deduplication) implement `customScan` instead of `include`.
- `ScanPolicy` is the only place path safety logic lives — never inline path checks in rules or the engine.
- Shared filesystem utilities (e.g. `directorySize`) live in `FileSystemUtils` — don't duplicate them in individual rules.
- `CleanupEngine` is an `actor`; `ScanDashboardViewModel` is `@MainActor`. All core types are `Sendable`.
- Tests use `MockTraversal: FileTraversing` and `TestRule: ScanRule` to inject deterministic file lists without hitting the filesystem.
- SwiftUI previews use `struct <Name>_Previews: PreviewProvider`, never the `#Preview` macro. The macro needs the `PreviewsMacros` compiler plugin that only ships inside Xcode.app, so `swift build` breaks on Command Line Tools-only machines. The same applies to any other SwiftUI macro (`@Entry`, `@Animatable`) — avoid them.
- Wrap preview structs — and any helper type that exists only to back a preview — in `#if DEBUG` / `#endif` so they stay out of release builds.
- SPM resource bundles go in `Contents/Resources/` when assembling the `.app` (both `make run-app` and `scripts/release.sh`). `Contents/MacOS/` is **not** a path `ResourceBundle` searches.
- Scans and cleanup run go/uv/pnpm only via `ToolCommandRunner.captureConfirmed`: the path the user confirmed in Settings → Developer tools (`ConfirmedToolRegistry`, one Keychain item, path + dev/ino/size/mtime/ctime). Unconfirmed, changed, or a Keychain read slower than 2 s = tool absent. Only Mach-O files linking nothing outside `/usr/lib`/`/System/Library` can be confirmed (`MachOLinkInspector`); scripts never (they load files a fingerprint can't cover). The spawn env drops `NODE_OPTIONS`/`NODE_PATH`/`DYLD_*` and sets `GOTOOLCHAIN=local`. `ToolSearchPath` only suggests candidates; the CLI has no confirmed tools. A Keychain entry is only a claim (same-user code can pre-create the item), so every use re-runs vetting and requires the path to be the copy `ToolSearchPath` would offer; only stable code signing can close the rest.
- git comes only from `GitLocator`: Apple's git in a root-controlled developer directory (`RootControlledExecutable`), never Homebrew's or another user-writable one, which same-user code could swap to borrow Pare's Full Disk Access. It runs with a fixed environment and `--no-lazy-fetch`, so nothing a scanned repo's config names can execute. `.notInRepository` needs exit 128 **and** `GitRepositoryAbsence`'s proof that no `.git` or bare layout sits on the physical path to `/`; every other failure is `.failed`.
- `ToolCommandRunner`'s timeout is hard: the child runs in its own process group, gets SIGTERM then SIGKILL, and the call answers nil without waiting for EOF.
- Read PareCore resources through `ResourceBundle.pareCore`, never `Bundle.module` — the generated accessor calls `fatalError` when the bundle is missing, which crashes a scan instead of degrading.

## Known State

See `docs/roadmap.md` for phase completion status. Phases 0–8 and 11 are complete. Phase 9 (code signing, notarization, distribution), Phase 10 (selective Docker manager) and Phase 12 follow-ups remain open.

The app runs a single unified scan using `RuleCatalog.all`; the CLI retains profile-based scanning. Parallel rule execution was attempted and reverted — Swift 5.9 nested `withTaskGroup` + actor calls caused empty results. The sequential `runRule` loop is the stable approach; `CachedFileTraversal` already parallelises I/O within each individual rule call.

`JetBrainsStaleVersionRule` risk level is `.safe` (older duplicate IDE versions are safe to auto-remove). Its 90-day age gate uses `ScanPolicy.effectiveAgeDate` (oldest of creation/mtime) so that JetBrains migration activity — which updates a settings directory's mtime to today — cannot hide a genuinely stale version. `LogsAndCrashReportsRule` applies a 1-day minimum age gate so fresh logs are never flagged. `XcodeSimulatorCachesRule` targets only `CoreSimulator/Caches` (not `Devices`) to avoid touching active simulator data. `ScanReportAnnotator` filters generic component names (app, helper, daemon, etc.) from app attribution to reduce noise.

**Allow-list matching:** `lowImpactMarkers`, `reconstructibleCachePathMarkers` and the cleanup component markers (`ScanPolicy.cleanupPersonaComponentMarkers`: package and AI caches) match whole components (`containsAnyMarker(…, wholeComponents: true)`), so `/library/pnpm` never covers `pnpm-old`. Temp folders are low impact only under `/private/tmp`, `/private/var/tmp`, or a `tmp`/`temp`/`TemporaryItems` folder under `/private/var/folders` (`isTemporaryLocation`), never a project's `tmp/`. Chromium cache names (`GPUCache`, `Code Cache`, `ShaderCache`, `Service Worker`, …) pass cleanup only directly inside a known browser root or profile (`isChromiumProfileFolderPath`), never under Documents/Desktop/Downloads. `CleanupEngine`'s persona gate is `ScanPolicy.isCleanupPersonaPath`.

**Test-browser caches (`.review`):** `UserCachesRule` labels `~/Library/Caches/{ms-playwright,ms-playwright-go,Cypress,selenium}` (`ScanPolicy.reviewRequiredUserCacheFolderNames`, case-insensitive, only directly under `Library/Caches`) `.review`, and `ScanPolicy.requiresReview` makes `CleanupEngine` refuse a `.safe` label at or under them (`.reviewRequired`).

**Explain-only diagnostics:** `ScanCategory.diagnostics` findings are `.advanced` with `FindingAnnotation.explainOnly(action:)`; they show size and what to do, are excluded from reclaimable totals, and `CleanupEngine` blocks the category whatever its risk label. `DeletedOpenFilesRule` (one `lsof +L1` run, deduped by device+inode, one finding per holding command ≥ 10 MB, "restart X"), `SwapUsageRule` (`sysctl vm.swapusage`, > 1 GB, path `/private/var/vm`), `MemoryPressureRule` (`JetsamEvent-*.ips` within 7 days, read newest first up to a 64 MB byte budget, `maxBytesInspected`, after which the shortage count is a floor; reports only system-wide shortage kill reasons, never `per-process-limit`; size 0; warns when low disk coincides with high swap), `LaunchdRestartLoopRule` (read-only `launchctl print gui/<uid>`, then per candidate label, ≤ 20 calls; `runs` > 1000 with a non-zero last exit or a terminating signal) and `TinyFileQueueRule` (≥ 100k direct-child files, ≥ 90 % under 4 KB, allocated ≥ 4× logical, newest > 30 days; App Support, Caches and `~` dot dirs to depth 3; cheap entry count first, full stats only for candidates, 3M-entry budget, 5 s per folder) are in the baseline profile.

**Upgrade backups (`.review`, never `.safe`):** `StaleUpgradeBackupsRule` walks `~` dot directories and `~/Library/Application Support/*` (depth ≤ 4, 20k entries) for names with a whole `backup`/`bak`/`upgrade`/`migrat*`/`schema` token plus a version or timestamp. `ScanPolicy.isReclaimableUpgradeBackup` requires ≥ 30 days old, a live sibling written after it, and a newer backup of the same store (the newest is always kept); `CleanupEngine` admits backup-named paths only through that predicate.

**Old app versions (`.review`):** `VersionSiblingsRule` offers all but the newest two of ≥ 3 semver-named sibling folders, only when `ScanPolicy.isVersionInstall` sees an install (a Mach-O `MH_EXECUTE` or `.app` within two levels; a parent folder's name is never evidence, so script-only or deeper payloads are not offered) and no user data (`saves`, `worlds`, `instances`, `profiles`, `Documents`, `*.db`/`*.sqlite` in or above it). Running versions come from `proc_pidpath` (`LibprocRunningExecutablesProvider`); `CleanupEngine` re-checks the same gate and fails closed without a process list or open-file snapshot.

**Codex staging leftovers:** `CodexStagingRule` (`.safe`, `.aiToolCaches`) reports direct children of exactly `~/.codex/.tmp/bundled-marketplaces` and `~/.codex/.tmp/marketplaces/.staging` named `openai-bundled.staging-*`, `marketplace-upgrade-*` or `marketplace-add-*` (never `marketplace-backup-*`), untouched > 30 days, no symlinks, and nothing while Codex or ChatGPT runs (exact process names / bundle ids). One finding per folder, rolled up to one row per root; `CleanupEngine` re-checks `ScanPolicy.isReclaimableCodexStagingEntry` and the running check, and never trashes a root.

**VM disks (explain-only):** `VMDiskImagesRule` (developer) reports Lima instances (`diffdisk`/`basedisk`) and `_disks/*/datadisk` under `~/.lima`/`LIMA_HOME`, Colima under `~/.colima/_lima`/`COLIMA_HOME` (or, when `~/.colima` is missing, `$XDG_CONFIG_HOME/colima/_lima` and `~/.config/colima/_lima`), minikube `machines/<profile>` holding a disk image (a `<profile>-mNN` folder whose `profiles/<profile>` exists is an extra node and gets `minikube node delete`), and Podman machine disks (`.raw`/`.qcow2` directly in `$XDG_DATA_HOME|~/.local/share/containers/podman/machine/{applehv,libkrun,qemu}`, one finding per disk file, owned by the `<name>.json` in the config-home twin whose `ImagePath.Path` is that disk, else by stem `<name>-<arch>`, `<name>`, then 4.x `<name>_<image>` — never any other `<name>-…`; with no owner the action says to check `podman machine ls` instead of naming a machine), and desktop VM bundles directly in each app's default folder (Parallels `~/Parallels/*.pvm`, UTM `~/Library/Containers/com.utmapp.UTM/Data/Documents/*.utm`, VMware Fusion `~/Documents/Virtual Machines[.localized]/*.vmwarevm`; whole bundle, no symlinks, custom locations not searched), as `.diagnostics` `.advanced` findings ≥ 512 MB (allocated size) with a `limactl`/`colima`/`minikube delete`/`podman machine rm` or delete-in-the-app action. Docker-driver minikube lives in `Docker.raw` and is not reported. `.lima`, `.colima`, `.config/colima`, `.minikube/machines`, `.local/share/containers/podman/machine`, UTM's `Data/Documents` and `Documents/Virtual Machines[.localized]` are never-clean, and so is anything at or under a `.pvm`/`.utm`/`.vmwarevm` component anywhere (`ScanPolicy.isVMBundleComponent`, a code arm; reverse-DNS names like `com.utmapp.utm` excluded); the pre-trash walk (`directorySensitiveContent`) refuses a folder holding such a bundle; a symlinked library folder is read once (`VMDiskRoots.unique`) (a custom `XDG_DATA_HOME` is reported but not path-protected); `~/.minikube/cache` and Podman's image store (`containers/storage`) are out of scope.

**Old Downloads archives (explain-only):** `OldDownloadArchivesRule` (baseline) reports regular, non-symlink archive files (`.zip`/`.tar`/`.gz`/`.xz`/`.bz2`/`.zst`/`.7z`/`.rar`/`.tgz`/…) directly in `~/Downloads` over 200 MB allocated whose newest of modified/created/added date is > 90 days old, as `.diagnostics` `.advanced` findings, only the 5 largest (the last says "+N more"). Encrypted names (`.gpg`/`.age`/`.pgp`/`.asc` anywhere in the extensions), whole `backup`/`bak` tokens (`ScanPolicy.hasBackupNameToken`) and installer zips (`InstallerFileRule.isInstallerZip`) are skipped; a Review/Trash path is a later decision.

**Android emulators (explain-only):** `AndroidEmulatorImagesRule` (developer) reports each `*.avd` folder holding `config.ini` under `ANDROID_AVD_HOME`, `ANDROID_EMULATOR_HOME`/`ANDROID_USER_HOME` + `avd`, `ANDROID_SDK_HOME/.android/avd` and `~/.android/avd`, as a `.diagnostics` `.advanced` finding ≥ 512 MB with a Device Manager / `avdmanager delete avd -n` action (registered = some `<name>.ini` in the AVD home whose `path=` or `path.rel=`, relative to the home's parent, names the folder; the action uses that `<name>`, which may differ from the folder's; a folder no `.ini` points at is unregistered and gets a quit-then-Finder action). `.android/avd` is never-clean; AVDs outside an AVD home and SDK system images are out of scope.

**Old pnpm stores (`.review`):** `PnpmOldStoreRule` (developer profile) asks `pnpm store path` for the active `…/store/v<N>` (confirmed pnpm only; nothing reported when pnpm is unconfirmed or absent) and offers sibling `v<M>` folders with M < N as whole folders. The broad `/library/pnpm` persona marker would admit any store version, so `CleanupEngine` lets `…/pnpm/store/v<N>` paths through only `ScanPolicy.isReclaimableOldPnpmStore`, with the active store re-resolved per batch (unknown = refuse).

**Dependency folders of inactive projects (`.review`):** `ProjectDependenciesRule` (developer profile) walks confirmed and manual project roots (depth 8, entry and time budget) for `node_modules`/`venv`/`.venv`/`.bundle` beside a matching lockfile, never under a `Library` component or inside a `.app`, sized with `directorySizeResult`. `ScanPolicy.isReclaimableProjectDependency` needs the project idle for its disk-pressure tier (14/7/3 days, never under 72 h; tier read through `VolumeFreeSpaceProviding`), judged by the newest file edit in a bounded walk that skips dependency and build folders (budget exhausted = active). `CleanupEngine` runs it as a mandatory arm after the pnpm arm, adds git evidence (only `.ignoredUntracked` or `.notInRepository`), checks the project root for open files and refuses when the open-file snapshot is unavailable.

**Growth snapshots:** each scan saves a `GrowthSnapshot` (per category, plus reclaimable paths ≥ 10 MB; last 30 in `Application Support/Pare/growth`) for the "Grew since last scan" line; only complete scans (no failed or stopped rules, unreadable locations or cut-short sizes) are a baseline.

**Cache activity labels:** display-only "Written to recently / Last written N days ago / Last write unknown" on Smart Scan folder rows (newest label per folder), from newest write dates; never changes risk. A hot label unticks its row unless the user already clicked it, and bulk actions (Select All Safe, category/tool ticks, Quick/Deep Clean) never include hot rows — only their own checkbox does, or a partly hot row's "Include N recent items" context-menu item (`ScanSelectionModel.applyHotPaths`, `toggleHotMembers`). Quick/Deep/Clean Selected stay disabled until the labels land (`isLabelingCacheActivity`), so no hot row is sent unlabeled. Growth and labels run as concurrent jobs after results appear, dropped if a newer scan started.

**App Manager uninstall:** `AppUninstaller` matches leftovers on bundle-ID dot boundaries (`ScanPolicy+AppLeftovers.swift`): exact names are pre-ticked, `<id>.*` names start unticked and are dropped when a longer installed bundle ID claims them (Chrome vs Chrome Canary); group containers match whole components and start unticked. IDs under three components, or `com.apple.*` outside `/System`, get exact names only (`allowsDerivedLeftovers`). While another installed copy shares the bundle ID (`AppUninstaller.otherCopies`), every leftover is report-only and only the bundle moves. Symlinks are never offered, excluded paths and `/Library/Launch{Agents,Daemons}` are report-only, as is any leftover that is or holds a never-clean location or Docker's VM disk (UTM's and Docker's containers), or, for containers, group containers and Application Support only, holds a VM bundle anywhere inside (`ScanPolicy.scanForVMBundle`, 20k-entry walk; a tree too large or unreadable to finish is report-only with its own "Too large or unreadable to check for VM disks" reason; all re-checked at uninstall), and user LaunchAgents are booted out of `gui/<uid>` (`LaunchctlAgentUnloader`, 5 s timeout) before trashing — any failure keeps the plist. A running app, anything open inside the bundle, an unreadable exclusion list, an unavailable open-file snapshot or an undo record that cannot be written first refuses the uninstall; a leftover with anything open at or under it (one `OpenFileSnapshot`, re-taken once after an agent bootout) is skipped and the rest still go. The `CleanupTransaction` is written before the first move and after each one (`UninstallHistory`); a failed save shows "Undo could not be saved".

**Docker safety:** `Docker.raw` / `…/data/vms/…` is **not** a normal cache and is **not** shown as a scan finding. Cleanup path-blocks that tree; Maintenance runs `docker system prune -f` only (no `--volumes`). See `docs/features/docker-safety.md`.

Reconstructible package/toolchain caches are reported as **whole folders** with no multi-day age gate (`ScanPolicy.reconstructibleCacheMinAgeSeconds` = 0): `~/.npm/_npx` (per extract), `~/.npm/_cacache`, Yarn/pnpm/CocoaPods/SwiftPM/Bun, Cargo registry/git, rustup downloads, Homebrew cache, AI tool caches (e.g. OpenCode). Wrong-platform native folders are only scanned under installed editor/IDE trees (not under fully reclaimable package caches) to avoid double-counting.

**Go caches are a working set (report-only):** `GoCachesRule` reports `GOCACHE` (`~/Library/Caches/go-build`) and the whole `GOMODCACHE` (`~/go/pkg/mod`) as `.advanced` findings with `FindingAnnotation.workingSet(selfTrimDays:)` (build cache: 5 days, module cache: nil — Go never trims it); they are excluded from reclaimable totals. `ScanPolicy.isNeverCleanPath` (`ScanPolicy+NeverClean.swift`) denies those trees by path-component sequence anywhere, plus the custom locations `go env GOCACHE GOMODCACHE` reports (`GoCacheLocations`, resolved once, confirmed go only, non-fatal when `go` is absent). It runs first in `isLowImpactPath`, `matchesPersonaPath` and `isReconstructibleCachePath`, and `CleanupEngine` skips matches with `.workingSetProtected` before any allow-list. Go caches under other names are found by content (`ScanPolicy.isGoCacheLayout`: Go's build-cache README first line, or a `cache/download` folder): `ProjectArtifactsRule` never reports or walks into a folder that is one, sits inside one (`isInsideGoCacheLayout`, ancestors below `~`/the volume root) or holds one within two levels (capped listings; a cap hit falls through to the pre-trash walk), `CleanupEngine` refuses it (`.workingSetProtected`, or `.holdsProtectedContent` for a holder) and the pre-trash walk catches deeper ones. Go toolchains under `golang.org/toolchain@*` are out of scope.

**uv cache (report-only, Phase A):** `UvCacheRule` discovers uv's cache via `CacheRootResolver` — platform cache root (Foundation `.cachesDirectory`), XDG root (`XDG_CACHE_HOME` absolute-only, else `~/.cache`), `UV_CACHE_DIR`, and `uv cache dir` (confirmed uv only, timeout-bounded, non-fatal) — canonicalized and deduplicated, one whole-folder finding per physical root. Findings are `.advanced` so `CleanupEngine` hard-blocks Trash deletion; reclaim arrives in Phase B as a native `uv cache prune/clean` Maintenance action. `~/.cache/uv` is deliberately **not** in `developerPackageCacheMarkers` or `reconstructibleCachePathMarkers`; new cache policies use exact `ScanPolicy.isEqualToOrDescendant(candidate:root:)` component matching, never `path.contains` (which would match `uvicorn`/`uv-backup`). `ToolCacheDescriptor` carries relative child names + discovery/cleanup metadata for uv, pip, Poetry, pyenv (only uv is wired to a rule so far). uv is excluded from `PythonCachesRule` and `UserCachesRule` so no `.safe` finding can double-report it.

`WrongPlatformBinariesRule` (developer profile) detects non-macOS content as **whole folders** when possible: (1) `.exe`/`.msi`/`.dll`/`.deb`/`.rpm`/`.AppImage` files at the top level of `~/Downloads` (`.safe`, `downloadsMinBytes` = 512 KB); (2) multi-platform native trees under npm/npx, Yarn, pnpm, Bun, VS Code/Cursor/Windsurf extensions, and JetBrains — e.g. `win32/`, `linux/`, `win32-x64/`, `linux-arm64/` reported as one finding each (`.safe`, `.developerPackageCaches`), not individual `*.dll` files. Simple names (`win32`, `linux`) require a macOS sibling (`darwin`/`macos`/…) except under JetBrains plugins; compound names (`win32-x64`) always match. `PackageManagerCachesRule` skips files under those platform dirs to avoid double-counting. Platform name sets and scan roots live in `ScanPolicy`. `CleanupEngine` uses `isWrongPlatformPath` (downloads top-level **or** under a non-mac platform dir) for path allow + age exemption.

**UI redesign (Phases 1–3, see `docs/roadmap.md` Phase 11):** every `AppTheme` color is now an adaptive `ThemeSwatch` (light + dark hex) resolved via `NSColor(name:dynamicProvider:)`, gated by `ThemeContrastTests`'s WCAG contrast checks (`ThemeSwatch.swift`, `WCAG.contrastRatio`). Each `ScanCategory` and sidebar `AppDestination` has one `CategoryStyle`/`DestinationStyle` swatch + SF Symbol, rendered by the shared `IconTile` squircle component (18/22/28/56 pt sizes); the sidebar uses `SidebarMaterial` (`NSVisualEffectView` `.sidebar`/`.behindWindow`) with a faint accent tint instead of a solid fill. The Disk Analyzer's "Add to Review" only accepts items a Smart Scan finding actually covers — `DiskReviewResolver.resolve` matches via `ScanPolicy.isCanonicallyEqualToOrDescendant` (case-insensitive component matching, with `/tmp`/`/var`/`/etc` mapped to their `/private` spelling by `ScanPolicy.canonicalPathURL`) against the latest scan's findings (`.covered`/`.insideFinding`/`.notCandidate`/`.noScan`) — and every add flows tray → `CleanupCoordinator` → `CleanupEngine`; there is no direct-delete path (the old `FileManager.trashItem` hover button was removed as a safety fix folded into this redesign).

**UI wow pass (Phase 11.4, `docs/design/ui-wow-audit.md`):** "Tidewater" direction — seafoam primary, apricot (`AppTheme.warm`/`warmText`) marks reclaimable space only. Looping or travelling motion must go through `MotionPolicy`/`motionAwareAnimation` so Reduce Motion is honoured. Smart Scan clean actions live in the floating `CleanActionBar` and still open `CleanConfirmationSheet`. To render screens without screen-recording permission: `make build && PARE_SNAPSHOT_DIR=<dir> [PARE_SNAPSHOT_ONLY=01,03] .build/debug/PareApp` (DEBUG only; scenes in `Sources/PareApp/Debug/SnapshotRenderer.swift`, canned data in `SnapshotFixtures`; run outside the sandbox).
