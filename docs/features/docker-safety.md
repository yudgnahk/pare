# Docker Safety Policy (Pare)

**Status:** binding product policy  
**Last updated:** 2026-12-23  

This document defines how Pare treats Docker Desktop storage. Implementation must match these rules.

---

## Core rules

1. **`Docker.raw` is not a normal cache.**  
   Path: `~/Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw`  
   It is the Docker Desktop **Linux VM disk image** (sparse file). It contains:
   - images  
   - containers  
   - build cache  
   - **named volumes** (databases, app data, etc.)

2. **Pare never deletes `Docker.raw` or anything under `…/data/vms/`.**  
   - Scan does **not** surface the VM disk as a finding (no Top Files / large-file rows).  
   - `CleanupEngine` path-blocks `ScanPolicy.isDockerNeverDeletePath` **even if** a finding is mis-tagged `.safe`.

3. **Pare never prunes Docker volumes.**  
   Maintenance / any shell helper must run only:
   ```text
   docker system prune -f
   ```
   **Forbidden:** `--volumes`, `volume prune`, or any flag that removes named volumes.

4. **Safe reclaim is Docker-native only** (inside the VM, not by trashing the sparse file):
   | Command | Effect |
   |---------|--------|
   | `docker system prune -f` | Stopped containers, unused networks, dangling images, build cache |
   | Docker Desktop UI disk tools | Official product controls |

5. **Pare runs no Docker plugin or alias, and prunes only a local daemon.**
   - No `docker builder prune`: a `"aliases": {"builder": "<plugin>"}` entry in config.json reroutes it to any plugin, even with `DOCKER_BUILDKIT=0` (checked against Docker CLI 29.10).
   - Detection runs `docker context inspect` (reads the context store; on Docker CLI 23 and newer it never dials) and then `docker version` (no plugin lookup), never `docker info` (it runs every plugin to list them). Both go through `ToolCommandRunner`'s timeout.
   - Docker actions show only when the current context is a `unix://` socket and its daemon answers. ssh, tcp and other contexts hide them, so on Docker CLI 23 and newer ssh is never spawned (older CLIs dial the daemon on every command, `context inspect` included).
   - The version check and the prune pin `DOCKER_HOST` to that socket and drop `DOCKER_CONTEXT`; the prune re-reads the context first and refuses if it changed. The confirmation names the context.
   - Every docker spawn drops `DOCKER_CONFIG`, `DOCKER_CLI_PLUGIN_EXTRA_DIRS` and `DYLD_*`, and sets `DOCKER_BUILDKIT=0`.

6. **Size reporting** for files uses **allocated** disk usage (`totalFileAllocatedSize`), not logical EOF (often 1 TB virtual) — still used for cleanup safety paths and other rules.

7. **Reclaimable totals** exclude `.advanced` findings.

8. **Pare reads `settings-store.json` read-only and never edits Docker settings.**  
   The VM memory note below only explains; the user changes the limit in Docker Desktop.

---

## What is cleanable under Docker-related paths

| Path | Risk | Scan finding | Pare cleanup |
|------|------|--------------|----------------|
| `…/com.docker.docker/Data/log/` | `.safe` (aged) | Yes | Yes (Trash logs only) |
| `…/group.com.docker/log/` | `.safe` (aged) | Yes | Yes |
| `…/data/vms/**` including `Docker.raw` | n/a | **No** | **Never** |

---

## VM memory (explain-only)

`DockerMemoryRule` (developer profile, `.diagnostics`, `.advanced`, size 0) warns when Docker's Linux VM may hold too much RAM.

- **Keys** in `~/Library/Group Containers/group.com.docker/settings-store.json` (legacy `settings.json` only when the store is absent): `MemoryMiB` (absent = host RAM ÷ 2), `UseResourceSaver` (absent = on), `KubernetesEnabled` (absent = off; name inferred). Docker Model Runner runs on the host and is ignored.
- **Gate:** swap above 1 GB (evidence only; the note never mentions swap, so it cannot contradict the shared 4 GB `HeavySwap` limit), and either (A) no useful limit (limit ≥ half of RAM − 256 MiB) with Resource Saver off or Kubernetes on, or (B) `MemoryMiB` unset on a host with 16 GB RAM or less (Resource Saver only stops the VM after idle with no containers). Settings are read first, swap only when the config can fire.
- **Copy:** one line, e.g. "Docker can take up to 8 GB of RAM — no memory limit set"; the tip suggests a limit of max(2, RAM ÷ 4) GB. One button opens `docker-desktop://dashboard/open` (opening Docker Desktop starts its VM).

---

## Code map

| Concern | Location |
|---------|----------|
| Never-delete path check | `ScanPolicy.isDockerNeverDeletePath` |
| Advanced markers | `ScanPolicy.developerDockerAdvancedPathMarkers` |
| Log-only markers | `developerDockerSafePathMarkers` / `developerDockerReviewPathMarkers` (no `/vms`) |
| Scan findings (logs only) | `DockerStorageRule` (does not emit VM disk) |
| VM memory note (settings read-only) | `DockerMemoryRule`, `DockerDesktopSettingsParser` |
| Note button link | `DockerDesktopLinks.dashboard` |
| Cleanup hard block | `CleanupEngine.clean` (before risk / persona checks) |
| System prune args (no volumes) | `MaintenanceRunner.dockerSystemPruneArguments` |
| Local context gate, pinned environment | `MaintenanceRunner.localDockerEndpoint()` / `dockerEnvironment(pinnedTo:)` |
| Maintenance actions | `MaintenanceCatalog.dockerPrune` |
| CLI advisory | `PareCLI.printDockerBuildCacheHint` (suggests `until=168h`) |

---

## Planned change (Phase 10)

The selective Docker manager in `docs/roadmap.md` would allow `docker volume rm <exact-name>` for one
unused volume the user selected and confirmed. Update this policy before building it. `volume prune`,
`--volumes`, force removal and touching `Docker.raw` stay forbidden. Removing `docker system prune -f`
early was declined on 2026-10-03.

---

## Historical mistakes (do not repeat)

- **PR #14** reported Docker.raw with **logical** sparse size → fake multi-TB “reclaimable.” Fixed: allocated size + advanced out of totals.  
- **PR #1** correctly removed filesystem delete of the VM disk; re-introduction as detect-only is OK only with advanced + path ban.  
- Putting `/data/vms` in **review** persona markers made the VM tree look like a cleanable persona path; **removed** — only log paths remain in review/safe Docker markers.  
- Never document “volume prune” as a default Pare action.

---

## User-facing copy guidelines

- Prefer: “Docker VM disk (not a cache)… use docker system prune (never --volumes).”  
- Avoid: “Safe to delete”, “cache”, “reclaimable” for Docker.raw.  
- The Maintenance card and its confirmation must name everything the prune deletes and state that volumes stay (`MaintenanceCatalog.dockerPruneScope`).

---

## Tests that encode this policy

- `Phase7RuleTests.testIsDockerNeverDeletePathCoversVMDiskOnly`  
- `Phase7RuleTests.testDockerSystemPruneArgumentsNeverIncludeVolumes`  
- `MaintenanceCatalogSafetyTests.testBuilderPruneIsNeverOfferedOrRun`  
- `MaintenanceCatalogSafetyTests.testDockerTextNamesEverythingItDeletes`  
- `MaintenanceCatalogSafetyTests.testNonLocalContextIsHiddenWithoutDialing`  
- `MaintenanceCatalogSafetyTests.testDockerSpawnsDropPluginConfigAndLoaderVariables`  
- `Phase7RuleTests.testDockerReviewMarkersDoNotIncludeVMsTree`  
- `Phase7RuleTests.testDockerStorageRuleDoesNotReportVMDisk`  
- `Phase7RuleTests.testFileSystemUtilsUsesAllocatedSizeForSparseFiles`  
- `DockerDesktopSettingsParserTests`, `DockerMemoryRuleTests`
- `CleanupEngineTests.testCleanBlocksDockerRawPathRegardlessOfRiskLevel`  
- `ScanRunnerTests.testAdvancedFindingsAreExcludedFromReclaimableTotals`  
