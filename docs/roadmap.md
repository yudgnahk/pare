# Roadmap

Open work only. What shipped is in [`CHANGELOG.md`](../CHANGELOG.md); how it works is in `docs/architecture/` and
`docs/features/`. Phases 0–8 and 11 are done. Phase 9 (distribution), 10 (Docker storage manager) and 12 (project
dependencies) have open parts below.

## v1.0 (target ≤ 31/12/2026)

The free MIT app, ad-hoc signed, no Apple Developer account. Pro (open core) is out of scope until after 1.0. Everything planned
for 1.0 is built; rc.3 and rc.4 are tagged. Left:

- [ ] Manual test script [`manual-test-1.0.md`](manual-test-1.0.md), run on the candidate installed from the DMG, not
      `make run-app`. It includes the Gatekeeper pass on a fresh user account and the Quick Clean smoke test.
- [ ] Release date in `CHANGELOG.md`.
- [ ] Merge #146 into `release/2026-10`, then #79 into `master`, with CI green on both.
- [ ] Tag `v1.0.0` and replace the generated release text with [`release-notes-1.0.0.md`](release-notes-1.0.0.md).
- [ ] Bump the tap cask by hand if `HOMEBREW_TAP_TOKEN` is not set.

## After 1.0

### Distribution

- [ ] Self-signed certificate, so Full Disk Access survives updates. The scripts are ready; the certificate still has to be
      created, installed and tested on macOS 13 and 27: [`distribution-selfsigned.md`](distribution-selfsigned.md).
- [ ] Developer ID signing, notarization and stapling through `scripts/release.sh`, if there is ever an Apple account.
- [ ] Try the Maintenance actions on macOS 13, 14 and 15.
- [ ] Check vibrancy, hover and press states, sheets and Reduce Motion on real hardware.

The Mac App Store is not an option: its sandbox cannot scan the full disk.

### Selective Docker storage manager (Phase 10)

Show what Docker stores and remove only exact resources the user selected. On 2026-07-30 `Docker.raw` held 33 GB; only
2.9 GB (old build cache) was safely reclaimable and 18.5 GB were volumes. Update [`docker-safety.md`](features/docker-safety.md)
first: it must allow `docker volume rm <exact-name>` for one selected unused volume and keep forbidding the rest. The
`docker system prune -f` action stays until this exists (2026-10-03).

- [x] **10.1 Read-only inventory.** `DockerStorageInventory` in PareCore: confirmed docker, local context only, `version`,
      `system df`, `system df -v`, `ps -a`. `buildx du` is left out, because buildx is a plugin the confirmation does not
      cover. No UI yet.
- [ ] **10.2 Selection model.** A Docker card, never a scan finding. Sections for build cache, images, containers, volumes;
      every checkbox off by default; no select-all across types. Build cache `.safe`, stopped containers and unused images
      `.review`, volumes `.advanced`. Volumes attached to any container cannot be selected; named or > 1 GB volumes need
      the name typed.
- [ ] **10.3 Scoped actions.** Remove by exact ID or name only (`docker volume rm <name>` without `--force`). Check again
      before each command, continue past single failures, measure again, record to History, support cancel. Build cache
      needs a way that no `builder` alias can redirect.
- [ ] **10.4 UX.** Stacked usage view, "Why is Docker.raw larger?" help, ownership evidence per volume, filters, offline and
      partial-failure states.
- [ ] **10.5 Verification.** Parser fixtures across CLI versions; tests that no command contains `system prune`, `--volumes`
      or volume force removal; selection empty by default; disposable Docker fixture; Intel and Apple Silicon.

### Project dependencies (Phase 12)

Reasons and rules: [`project-dependency-reclaim.md`](features/project-dependency-reclaim.md).

- [ ] Broken venvs (dangling `bin/python`): report regardless of activity when a lockfile or manifest exists
- [ ] Manifest-only projects with a version-drift warning, only if users ask
- [ ] Result card: at critical pressure, space returns only after emptying the Trash
- [ ] Check git at scan time too: a tracked `node_modules` is listed today, then refused at cleanup
- [ ] Clone-aware sizes: pnpm (12 and newer) and uv import packages by clonefile, so deleting a `node_modules` or venv frees
      almost nothing. Label them "shared with the store", show an estimated gain, keep them out of reclaimable totals;
      verify with `df`

### Product

- [ ] Browser disk caches as Safe while the browser is closed (Review today)
- [ ] "Safe Care", scan and clean in three clicks: [`plans/safe-care.md`](plans/safe-care.md)
- [ ] App Manager: bulk update
- [ ] uv reclaim: a native `uv cache prune` / `uv cache clean` Maintenance action, never `--force`, no Undo. Later: pip, Poetry
      and pyenv, user-added cache roots, and discovery by `CACHEDIR.TAG` (a hint only: tagged folders stay `.review`; check
      the tag's first 43 bytes)
- [ ] Runaway system daemons, explain-only: [`runaway-system-daemons.md`](features/runaway-system-daemons.md)
- [ ] Growth view: "Top growers, 7 days" by owner, with snapshots at depth 3 under home dot folders and `~/.local/share`. The
      same sources refill the disk every week: Homebrew downloads (about 1.8 GB in 3 days), agent build caches, command-line
      tools that keep old versions, backups made by agent tools
- [ ] Category-level exclusions (today exclusions are paths only)
- [ ] "Not my repo" project flag: Review only for project-local caches (workaround today: an exclusion)
- [ ] Unused apps with data: suggest them in Smart Scan from App Manager's last-used dates and hand off to the uninstaller
- [ ] Login items browser; large Mail attachments
- [ ] First-launch onboarding; the remaining VoiceOver labels
- [ ] Results: a filter chip per tool
- [ ] Cap very large project-root sets (the store once held 495 roots)
- [ ] `--json` output for the CLI

### Scan coverage

Sizes come from field scans between 2026-09-28 and 2026-12-10.

- [ ] `~/.cache/<tool>` caches no rule reports: `codex-runtimes` 1.5 GB, `kilo` 424 MB, `github-copilot` 274 MB, `hyperframes`
      198 MB; and a project's own benchmark cache (`~/.cache/<project>-bench`, 10.7 GB), Review only
- [ ] `.app` bundles outside `/Applications`, Homebrew `Library/Taps`, duplicate clones
- [ ] Version managers; Flutter `~/fvm/versions/*` and `~/.pub-cache` idle for months (2.1 GB), `.review`
- [ ] Orchestrator backups in `~` (`.<orchestrator>.bak-<ts>`, 6 GB in 2 h): extend `StaleUpgradeBackupsRule`, keep the
      newest, `.review`
- [ ] Merged agent worktrees (`~/.<orchestrator>/worktrees/<project>/<n>`, 2 GB): a `.review` finding that runs
      `git worktree remove`, never a plain delete, through `GitLocator`; needs its own `CleanupEngine` arm and a safety review
- [ ] "Tool no longer used" signal for home dot folders and plugin packages: the binary is missing, nothing was written for
      months, or a tool's config no longer loads a package its `package.json` lists (1.9 GB seen)
- [ ] Failed cask upgrades: `Caskroom/<token>/<version>.upgrading` (and `.metadata`) beside a current version, ≥ 7 days, no
      `brew` running; `.review`, own engine arm (1 GB seen; `brew cleanup` does not remove it)
- [ ] pnpm: say so when `PnpmOldStoreRule` can't run because pnpm is unconfirmed (0.85 GB missed), and offer corepack's native
      `pnpm-native` as a candidate
- [ ] Discovery: skip folders named in MCP configs (`uv run --directory`), `actions-runner/externals` and a custom
      `GOMODCACHE`; collapse empty `.turbo` / `node_modules` rows
- [ ] Suggest `.metadata_never_index` for dependency trees (95 % of indexed `.js` files sat in `node_modules`)
- [ ] Large `.app` bundles or packages inside iCloud-synced Desktop/Documents (`brctl status` prints
      `Desktop & Documents: current=YES`; Finder's `FXICloudDriveDesktop` default is unreliable)

### Engineering

- [ ] One running-process seam: `RunningAppChecking`, `RunningAppsProviding` and `RunningExecutablesProviding` overlap, plus
      direct `NSWorkspace` reads in `CodexStagingRule` and `CaskLeaveHomebrew`
- [ ] One free-space seam: `FreeSpaceProviding` (statfs) and `VolumeFreeSpaceProviding`, plus private readers in
      `DiskHeaderProvider`, `MemoryPressureRule` and `VolumeUsageModel`. The low-disk limit differs: 10 GB in
      `DiskHeaderSnapshot`, 10 GiB in `MemoryPressureRule`
- [ ] One swap parser: `SwapUsageParser` and `SwapUsageRule.usedBytes`. Also two `lsof` field parsers (`OpenFileSnapshot`,
      `DeletedOpenFilesRule`)
- [ ] `CrashLoopRule` keeps its facts only in `reason`; move them to `FindingAnnotation`
- [ ] Never explained: on 2026-11-28 a clean left a `.safe` 509 MB Homebrew cache behind. Unticked by hand, or dropped as
      recently written?

## Long-term direction: machine-wide storage inventory

Not started. One inventory of the whole machine with several persona views, instead of more
special-case rules. Decisions so far: persona detection is automatic and non-exclusive; unknown
hotspots are shown but never cleanable; descriptors for repeated patterns, Swift code for complex
stores; no big-bang rewrite.

## Field notes

Measured facts that shaped the rules. Keep them in mind before changing a gate.

- **Trust `df`, not `du`.** pnpm hard links: deleting 152 artifact folders freed 7.26 GB by `df` against 8.0 GB by `du`. uv
  clonefiles: `du` showed 27 GB in uv's cache, `uv cache clean` freed about 1 GB. Most of it (19 GB in `archive-v0`) was 43 tool
  environments each carrying a 350 MB tree-sitter pack.
- **Deleted-but-open files can beat any cache.** On 2026-10-02, 18 `claude` processes held 3.85 GB of deleted binaries.
- **Go caches are a working set.** `go-build` was trashed at 6.93 GB and was back to 1.3 GB three hours later.
- **WAL-unsafe VACUUM backfires.** One vacuum reclaimed 8 MB and left a 1.3 GB `-wal`.
- **OpenCode `storage` is live:** `session_diff/` is still written even though `message/` and `part/` are legacy.
- **`Docker.raw` sizes lie.** 28 GB allocated against 60 GB apparent.
- **Reconstructible caches carry no multi-day gate** because the big ones are hot anyway: Chrome Cache about 600 MB, Service
  Worker 455 MB, `~/.npm/_npx` 1.18 GB, OpenCode cache 864 MB (2026-07).
- **Folder age:** `atime` is unreliable on APFS, and a dependency folder's mtime is its install date.
- **Speed:** one `git ls-files` per candidate blew the scan budget, so git evidence is one query per scan.
- **Project discovery:** the root store once held 495 roots, 356 under `go/pkg/mod`. Spotlight finds no `.git` folders at all.
- **iCloud's staged upload copy is not extra disk.** A 10 GB bundle stuck uploading for 57 days showed 10 GB in `CloudDocs`;
  moving it out dropped `CloudDocs` to 22 MB but free space did not rise.
- **What frees space on a full developer Mac** (2026-12-10, 8.3 → 32 GiB free): caches and old command-line versions 8.1 GB,
  orchestrator backups and merged worktrees 7.9, Flutter and two venvs 3.7, plugin packages 1.9, `pnpm store prune` 1.6,
  benchmark scratch 0.8.

## Won't build

Malware scanning, a menu-bar system monitor (CPU, fans, temperatures), cloud-provider cleanup, photo or AI duplicate finders,
macOS update installation, an AI auto-approver for agent waves. A system optimizer (admin tasks) is on hold: too risky without
testing on several macOS versions.
