# CLAUDE.md

Guidance for coding agents in this repository. Detail lives in `docs/`; read the linked page before you change that area,
and update that page, not this file, when a rule's detail changes.

## Project: Pare (Pure Swift)

macOS 13+ disk cleanup tool. Swift 5.9, SwiftUI + AppKit, Swift Package Manager, XCTest. **The SwiftUI app (`PareApp`) is
the product.** The CLI is for fast diagnostics; update it only when that is trivial.

```
Sources/
  PareCore/          # Library, no UI
    Models/          # ScanFinding, ScanReport, ScanCategory, RiskLevel, FindingAnnotation
    Scanning/        # ScanRule, ScanRunner, RuleCatalog, ScanPolicy(+*), folder sizing
    Rules/           # One file per ScanRule
    Cleanup/         # CleanupEngine (actor), transactions, restore, exclusions, in-use checks
    AppManager/ AppUpdate/ Homebrew/ Maintenance/ Docker/ Processes/ DiskHealth/ Growth/ CacheActivity/
    Owners/          # Which app, tool or project a path belongs to
    ProjectDiscovery/ ToolTrust/ Execution/   # project roots, git evidence; confirmed tools
  PareApp/           # Navigation/, ViewModels/ (@MainActor), Views/, Tasks/, Theme/, Debug/ (snapshots)
  PareCLI/main.swift
Tests/PareCoreTests, Tests/PareAppTests
```

## Commands

```bash
make build                          # must compile clean after every change
make test                           # must pass
make run-app                        # launch the app and try the changed feature by hand
make run PROFILE=developer TOP=50   # CLI scan; profiles: baseline|developer|designer|video-builder
swift test --filter ScanRunnerTests # one test class
```

- **Command Line Tools only (no Xcode.app):** `make test` fails with `no such module 'XCTest'`. That is the environment, not
  a regression; rely on CI (`macos-26`) or a swift.org toolchain. The Makefile pins `SDKROOT` to `MacOSX26.sdk`, because the
  macOS 27 SDK turns `@State` into a macro whose plugin ships only with Xcode. Plain `swift build` needs
  `SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk`.
- **Signing:** `make run-app` signs with a real certificate when there is one (`scripts/sign-app.sh`, override with
  `SIGN_IDENTITY`), so Full Disk Access is granted once. An ad-hoc signature loses the grant on every rebuild.
- **Screens without screen-recording permission:** `PARE_SNAPSHOT_DIR=<dir> [PARE_SNAPSHOT_ONLY=01,03] .build/debug/PareApp`
  after `make build`, outside the sandbox.

## Safety rules that must not break

Pare deletes people's files. When something is unknown, unreadable or too slow to check, the answer is no.
Full model: [`docs/architecture/cleanup-safety.md`](docs/architecture/cleanup-safety.md).

**One gate**
- Path safety logic lives only in `ScanPolicy`. Never put path checks in rules or the engine.
- Every removal goes through `CleanupEngine`, which checks each item again whatever the scan said, or through the uninstaller,
  `brew` or a Maintenance action. Never add another delete path. The Disk Analyzer takes only what a Smart Scan finding covers.
- `.advanced` findings and the `.diagnostics` category are never cleaned and never count as reclaimable.
- Never-clean paths (`ScanPolicy+NeverClean.swift`) and Docker's VM disk are refused before any allow-list: Go caches under any
  name, OpenCode and AI tool data, iCloud Drive and `CloudDocs`, VM and emulator disks, macOS daemon state.
- App copies, device backups, upgrade backups, version folders, pnpm stores and dependency folders each pass only through their
  own predicate. Never widen a general allow-list to let one in.
- Match whole path components (`isEqualToOrDescendant`, `wholeComponents: true`), never `path.contains`.

**Trash or for good**
- The Trash is the default. Only `ScanPolicy.permanentlyDeletableCachePaths` and Chromium profile caches are deleted for good.
  The list is explicit; never derive it from a broader one. Logs, DerivedData, temp files and unknown caches stay on the Trash route.
- npx, `pnpm dlx` and pnpm's cache holding them are `.review` and Trash-only: a tool can keep the user's only data there.
- A `FolderProof` relaxes the content check. Set it only right after that folder's own gate passed, never from a name, label or
  category.
- The undo record is saved before anything is removed. Without it, or with an unreadable exclusion list, nothing is removed.
- Restore never overwrites or merges.

**What the user must decide**
- Possible only copies (`ScanFinding.mayBeOnlyCopy`) need their own tick. No bulk action takes them, and every Review that takes
  one names it.
- Recently written ("hot") rows start unticked and stay out of bulk actions.
- Browser history, cookies, sessions and Firefox profiles are never offered. Site data is `.review`.
- Settings folders, backups, downloads that are slow to fetch and anything that may hold user files are `.review`, never `.safe`.

**In use**
- An open file, a running browser, Xcode or a running version blocks the item. Without an open-file listing, folders are
  refused; without a process list, version folders, app copies and DerivedData are too.

**Other programs** ([`external-tools.md`](docs/architecture/external-tools.md))
- go, uv, pnpm and docker run only from the copy the user confirmed (`ToolCommandRunner.captureConfirmed`,
  `ConfirmedToolRegistry`); unconfirmed means absent. git comes only from `GitLocator`.
- brew runs only through `BrewRunner`: SIGINT to stop, never SIGTERM; upgrades name their packages, never plain `brew upgrade`;
  never `--zap`; results come from reading Homebrew again, not the exit code.
- Docker: only `docker system prune -f` on a local context. Never `--volumes`, `volume prune`, `builder prune` or `docker info`.
- uv findings stay `.advanced`, and `~/.cache/uv` stays out of the reconstructible-cache lists: only uv may clean its cache.

**Hands off**
- No sudo and no admin prompts. Never write into a user's project or edit another app's settings.
- Never open cloud-only (`SF_DATALESS`) folders: listing one downloads it.
- Never vacuum Messages' `chat.db`.
- Never show, log or store raw process arguments. Quit goes through `ProcessQuitPolicy`, checked again before each signal.

## Conventions

- New rules go in `Sources/PareCore/Rules/` and must be registered in `RuleCatalog`. Rules that compare folders implement
  `customScan`.
- **Never put rules in a task group:** nested `withTaskGroup` over actors returned empty results. State other rules read must be
  ready in `ScanRule.prepare`.
- Shared file helpers (`directorySize`, …) live in `FileSystemUtils`. Sizes are allocated sizes.
- `CleanupEngine` is an `actor`, `ScanDashboardViewModel` is `@MainActor`, all core types are `Sendable`.
- Take `/Applications` and command folders from `ScanEnvironment`, never from a literal.
- Tests use `MockTraversal: FileTraversing` and `TestRule: ScanRule`. They never touch the real disk, Trash or `lsof`: inject.
- Previews use `PreviewProvider` inside `#if DEBUG`, never `#Preview`. Avoid every SwiftUI macro that needs Xcode's plugin
  (`@Entry`, `@Animatable`): they break `swift build` on Command Line Tools.
- Read PareCore resources through `ResourceBundle.pareCore`, never `Bundle.module`, which crashes when the bundle is missing.
  Bundles go in `Contents/Resources/`; `Contents/MacOS/` is not searched.
- Looping or travelling motion goes through `MotionPolicy` / `motionAwareAnimation`. Colors come from `AppTheme`; `warm` marks
  reclaimable space only.
- Never open a sheet, alert, dialog or popover: use a task screen, a sub-page, `InlineConfirm`, `InlineQuestionCard` or a
  `ShellNotice` ([`task-screens.md`](docs/architecture/task-screens.md)). Only system file panels are modal.
- UI text is short: one sentence per line, details in `.help`, never drop a hold reason or a warning.

## Where things are documented

| Area | Page |
|---|---|
| Gate order, routes, restore, exclusions, decisions | [`architecture/cleanup-safety.md`](docs/architecture/cleanup-safety.md) |
| Scan order, sizing, path matching, ages, growth | [`architecture/scanning.md`](docs/architecture/scanning.md) |
| Confirmed tools, git, brew, timeouts | [`architecture/external-tools.md`](docs/architecture/external-tools.md) |
| Task screens, sub-pages, one task in Progress, keys | [`architecture/task-screens.md`](docs/architecture/task-screens.md) |
| Package, Go and uv caches, `Library/Caches`, Xcode, project artifacts and discovery | [`features/phase-6-developer-breadth.md`](docs/features/phase-6-developer-breadth.md) |
| Dependency folders | [`features/project-dependency-reclaim.md`](docs/features/project-dependency-reclaim.md) |
| Old versions, upgrade backups, JetBrains, pnpm stores, Codex | [`features/old-versions.md`](docs/features/old-versions.md) |
| Explain-only notes, VM disks, emulators, iCloud | [`features/diagnostics.md`](docs/features/diagnostics.md) |
| Browsers | [`features/browser-local-storage-policy.md`](docs/features/browser-local-storage-policy.md) |
| Docker | [`features/docker-safety.md`](docs/features/docker-safety.md) |
| Device backups, browser website data | [`features/phase-7-platform-completeness.md`](docs/features/phase-7-platform-completeness.md) |
| Productivity caches, launch agents, Maintenance | [`features/phase-8-productivity-system.md`](docs/features/phase-8-productivity-system.md) |
| Uninstall, duplicate apps, update checks | [`features/app-manager.md`](docs/features/app-manager.md) |
| Homebrew | [`features/homebrew-manager.md`](docs/features/homebrew-manager.md) |
| Processes tab | [`features/process-monitor.md`](docs/features/process-monitor.md) |
| Recent-write labels and ticks | [`features/cache-activity.md`](docs/features/cache-activity.md) |
| Colors, type, Smart Scan screen, snapshots | [`design/ui-wow-audit.md`](docs/design/ui-wow-audit.md) |
| Releases and signing | [`distribution-adhoc.md`](docs/distribution-adhoc.md), [`distribution-selfsigned.md`](docs/distribution-selfsigned.md) |
| Open work | [`roadmap.md`](docs/roadmap.md) |
