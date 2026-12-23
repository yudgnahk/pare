# Disk hogs pare missed on a developer's Mac (2026-12-10)

A read-only deep scan found ~30 GB that could be freed. `pare-cli --profile developer` (debug build of 09/12, 45 rules) reported 18.4 GB, which included items that should not be offered and left out most of what kept refilling the disk. Measured at 94% used, 13 GiB free.

## Bugs (fix before release)

| Item | Size | What pare did | Expected |
|---|---|---|---|
| `~/Library/pnpm/store/v10` while pnpm 12 uses `v11` | 0.85 GB | No finding, although `PnpmOldStoreRule` exists | Review finding. Likely cause: the active store version was not resolved (the rule reports nothing when it is unknown). pnpm here is Homebrew `/opt/homebrew/bin/pnpm`, `pnpm store path` → `…/store/v11`. |
| `/opt/homebrew/Caskroom/visual-studio-code/1.129.1.upgrading` (24/07, current 1.150.0) | 1.0 GB | No finding | Safe: a failed cask upgrade leftover; `brew cleanup` does not remove it. |
| `~/Library/Caches/ms-playwright` | 1.98 GB | SAFE via the generic user-cache rule | Review. It is reconstructible, but re-downloading browsers is slow and breaks offline e2e runs. |
| Project-local cache inside a client repo (`…/<client-repo>/…/tmp/.cache`) | 0.81 GB | SAFE | Fine as a cache, but repos the user marks as not theirs should be excluded or Review. |

## Coverage gaps (backlog, after release)

| Pattern | Size here | Notes |
|---|---|---|
| Hidden staged versions beside a CLI's live version: `~/.local/share/cursor-agent/versions/.2026.*` | 0.9 GB | `VersionSiblingsRule` keeps the newest two and ignores dot-prefixed siblings. The live version is the symlink target of `~/.local/bin/cursor-agent`. |
| Version dirs with a `current` symlink: `~/.local/share/devin/cli/_versions/3000.*` | 0.6 GB | Everything but `current`'s target and `_download` is reclaimable. |
| Orchestrator backups that copy worktrees: `~/.<orchestrator>.bak-*` | 6.0 GB | 3 copies in 2 hours on 09/12. |
| Agent worktrees whose task is merged: `~/.<orchestrator>/worktrees/<project>/<n>` | 2.0 GB | Offer `git worktree remove`, never rm. |
| A project's own benchmark cache: `~/.cache/<project>-bench` | 10.7 GB | Owner = the repo; flag growth, Review only. |
| Go module cache `~/go/pkg/mod` | 4.25 GB | Not trimmed by Go, unlike the build cache. |
| Leftover data of tools no longer used: `~/.codeium`, `~/.rembg`, `~/.antigravity`, `~/.config/opencode/node_modules` (gitnexus deps) | ~3.9 GB | Needs a "last used" signal per tool (binary missing, or no access for N months). |
| Unused apps with data (Blender, Open Design, kiro-cli) | ~5 GB | App manager has the apps; the scan does not suggest them. |
| Flutter `~/.pub-cache` + `~/fvm` untouched for months | 2.1 GB | |
| Root-only areas (`/private/var/db`, `.Spotlight-V100`, `AssetsV2`) and Preboot | ~27 GiB + 9.6 GB | Outside user reach; at least show them as "system, not measurable" so the totals add up. |

## Regrowth

The disk refills from the same sources every week. pare's growth view should name the top regrowers over 7 days. The ones here: Homebrew re-fetching casks (~1.8 GB in 3 days), agent build caches, CLI auto-updates keeping old versions, and backups made by agent tooling.

## Added later the same day

- **pnpm `node_modules` sizes are overstated.** pnpm 12 on APFS imports packages by clonefile, so a project's `node_modules` shares blocks with the store. pare listed `<project-a>/node_modules` at 252 MB and `<project-b>/node_modules` at 77 MB, but deleting them frees almost nothing. Show the expected gain (or "shared with pnpm store"), not the `du` size. The same goes for uv venvs.
- **npm projects duplicate `node_modules`.** 4 npm projects held ~1.2 GB of full copies. A finding like "this project uses npm; with pnpm its dependencies would share one store" is worth more than offering to delete `node_modules`, which comes back on the next install. The owner moved all repos to pnpm on 10/12.
- **Deps of a disabled tool plugin:** `~/.config/opencode/node_modules` (1.9 GB) held only gitnexus and opencode-gitnexus, which had been disabled since 12/11. The signal: packages in a tool's `package.json` that its config no longer loads.
- **Cleanup results on 10/12, for calibration:** 8.3 → 32 GiB free. Group A caches and old CLI versions freed 8.1 GB, `pnpm store prune` 1.6, orchestrator backups and merged worktrees 7.9, Flutter and two `.venv` 3.7, opencode deps 1.9, <project>-bench scratch 0.8.
