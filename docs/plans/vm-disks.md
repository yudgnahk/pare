# Plan: VM disks (minikube, lima, colima)

Source: `docs/roadmap.md` scan coverage backlog, "VM disks: minikube (11 GB seen), lima, colima".

## Context

- A VM disk is the Docker.raw problem again: one sparse file that holds a whole Linux system and
  its data. `docs/features/docker-safety.md` is the precedent: not a cache, never trashed,
  allocated size only, `.advanced` stays out of totals, reclaim only through the tool's own command.
- No rule looks at `~/.minikube`, `~/.lima` or `~/.colima` today, and no policy blocks them.
  Hidden folders are skipped, and `.minikube` is neither low-impact nor a persona path, so a
  cleanup today would only fail by accident, not by design.
- Existing overlap: `UserCachesRule` lists every top-level folder in `~/Library/Caches`, so
  `~/Library/Caches/lima` (and `colima`, if present) already shows as a `.safe` "user cache".
- Expected layouts (not installed on the dev Mac; check them in Phase 0):

| Tool | VM disk (never Trash) | Download cache (reclaimable) | Override env |
|------|-----------------------|------------------------------|--------------|
| minikube (qemu/vfkit/hyperkit) | `~/.minikube/machines/<p>/` (`disk.qcow2`, `<p>.rawdisk`, `boot2docker.iso`) | `~/.minikube/cache/{iso,preloaded-tarball,kic,images,linux}` | `MINIKUBE_HOME` |
| minikube (docker/podman driver) | inside `Docker.raw` (Docker policy owns it) | same cache | — |
| lima | `~/.lima/<i>/{basedisk,diffdisk}`, `~/.lima/_disks/<d>/datadisk` | `~/Library/Caches/lima/download/…` | `LIMA_HOME` |
| colima | `~/.colima/_lima/<colima[-p]>/…`, `~/.colima/_lima/_disks/<p>/datadisk` | `~/Library/Caches/colima/…` | `COLIMA_HOME` |

## Decisions

1. **VM disks are explain-only, never Trash-deletable.** Deleting a disk while its VM runs corrupts it.
   Deleting it while the VM is stopped still loses the cluster or containers and leaves the tool's
   metadata pointing at a missing file. The only reclaim is the native command (`minikube delete -p <p>`,
   `limactl delete <i>`, `colima delete -p <p>`), which the user runs. Pare does not run it.
2. **Surface = `DiagnosticNote`, not a finding row.** Findings use `.diagnostics` + `.advanced` +
   `.explainOnly(action: <native command>)` + `.noteAction(.revealInFinder(path: instanceDir))`.
   `sizeBytes` is 0 and the allocated size goes in the reason text, as `MemoryPressureRule` does.
   Two reasons: a diagnostic with a non-zero size still lands in the large-file groups (open backlog
   item), and the Docker policy keeps VM disks out of Top Files. Switch to a real size once that
   backlog item is fixed.
3. **Only stopped, idle, large instances get a note.** The state must be read as stopped, the newest
   disk-file mtime must be ≥ 14 days old (`idleDays`), and the allocated size must be ≥ 1 GB. A
   running VM or an unknown state gets no note: nothing actionable, and silence beats noise. A
   minikube docker-driver profile gets no note either, because its bytes are in `Docker.raw`
   (Phase 10).
4. **State is read with read-only commands that may fail.** Each command is found through
   `ToolCommandRunner.resolveExecutable` and runs with a 10 s timeout and null stdin. Commands:
   - `minikube profile list -o json` (env `MINIKUBE_WANTUPDATENOTIFICATION=false`, `MINIKUBE_IN_STYLE=false`)
   - `limactl list --json` (NDJSON)
   - `colima list --json` (NDJSON)

   If the CLI is absent, times out, or prints output in any form we don't expect, the state comes
   from one `PsRunningExecutablesProvider` snapshot instead. A running `qemu-system-*`, `vfkit`,
   `hyperkit`, `limactl` or `colima` process, or a failed snapshot, counts as "maybe running", and
   then no note is shown. Each parser accepts only what it knows; anything else is silent, like
   `ICloudUploadStatusParser`.
5. **Allocated size only.** Use `FileSystemUtils.directorySize` (`totalFileAllocatedSize`), never
   the logical size. A lima `diffdisk` is a 100 GiB sparse file. The logical size may appear only in
   the tooltip ("of 100 GB virtual").
6. **Block VM disks in `ScanPolicy` and `CleanupEngine`.** New `ScanPolicy+VMDisks.swift`:
   - `vmDiskComponentSequences`, matched as whole path components, never with `path.contains`:
     `[".minikube","machines"]`, `[".minikube","profiles"]`, `[".lima"]`, `[".colima"]`.
     `MINIKUBE_HOME`, `LIMA_HOME` and `COLIMA_HOME` add custom roots, accepted only as absolute
     paths, resolved once (`VMToolLocations`, modelled on `GoCacheLocations`).
   - `isNeverCleanPath` and `holdsNeverCleanLocation` also take these sequences. That way every
     allow-list (`isLowImpactPath`, `matchesPersonaPath`, version siblings) denies them, and
     trashing `~/.minikube` or `~` as a whole is refused.
   - `CleanupEngine` checks `ScanPolicy.isVMDiskPath`, with its own `CleanupError.vmDiskNeverDelete`,
     right after the Docker check, before the risk-level checks, so a finding mislabeled `.safe`
     is still blocked.
7. **Download caches can be reclaimed and are owned by one rule.** `VMToolCachesRule` lists
   `~/.minikube/cache/<child>`, `~/Library/Caches/lima` and `~/Library/Caches/colima` as whole
   folders: `.review`, `.developerPackageCaches`, developer profile. They are `.review`, not `.safe`,
   because a re-download costs ~0.5–1 GB per Kubernetes version or image, and an in-flight
   `minikube start` or `limactl create` reads from them. Existing VMs keep their own copies
   (`basedisk`, the machine ISO), so they are not affected.
   - Nothing is reported while `minikube`, `limactl` or `colima` is running. A missing process
     snapshot counts as running (fail closed), like `CodexActivity`.
   - `lima` and `colima` are added to `userCachesExcludedTopLevelFolderNames`, so each byte is
     counted once.
   - `CleanupEngine` lets these paths through only via `ScanPolicy.isReclaimableVMToolCache`, and
     re-checks the running state for each batch.
8. **Profile:** both rules go in `RuleCatalog.developer`. The app gets them through `RuleCatalog.all`.

## Phase 0 — Field facts (no code, user input)

- [ ] On the Mac where minikube showed 11 GB, run `du -sh ~/.minikube/* ~/.minikube/machines/*`
      and `minikube profile list -o json`. Note the driver. If it is docker, most of the 11 GB is
      probably the cache, and the disk note will not fire.
- [ ] Capture `limactl list --json` and `colima list --json` output (one running and one stopped
      instance) as fixtures in `Tests/PareCoreTests/Support/VMTools/`.
- [ ] Confirm the colima cache path and whether `colima delete` keeps `_lima/_disks/<p>` (data disk).
      Set the note's command text from that.

## Phase A — Policy block first (PR 1, no detection)

- [ ] `Sources/PareCore/Scanning/ScanPolicy+VMDisks.swift`: add `vmDiskComponentSequences` and
      `isVMDiskPath(_:customRoots:)`.
- [ ] `Sources/PareCore/Scanning/VMToolLocations.swift`: env-override roots, absolute only, resolved once.
- [ ] `Sources/PareCore/Scanning/ScanPolicy+NeverClean.swift`: include the VM runs and roots in
      `isNeverCleanPath` and `holdsNeverCleanLocation`.
- [ ] `Sources/PareCore/Cleanup/CleanupEngine.swift`: add `CleanupError.vmDiskNeverDelete` and the
      check after `isDockerNeverDeletePath`; also exclude these paths in `isPersonaPath`.
- [ ] `Sources/PareCore/Scanning/ScanPolicy+Markers.swift`: add `lima` and `colima` to
      `userCachesExcludedTopLevelFolderNames`. They stay unlisted until Phase D, which is acceptable.
- [ ] Tests, new file `Tests/PareCoreTests/VMDiskPolicyTests.swift`, table-driven:
  - `isVMDiskPath` is true for `~/.lima/default/diffdisk`, `~/.lima/_disks/data/datadisk`,
    `~/.colima/_lima/colima/diffdisk`, `~/.minikube/machines/minikube/disk.qcow2`, and a
    `LIMA_HOME` custom root.
  - It is false for `~/.minikube/cache/preloaded-tarball/x.tar.lz4`, `~/Library/Caches/lima`,
    `~/.lima-backup`, `~/src/lima/diffdisk` and `~/.limarc`.
  - `holdsNeverCleanLocation` is true for `~/.minikube` and `~`, and false for `~/.minikube/cache`.
- [ ] `CleanupEngineTests`:
  - A `.safe` finding at `~/.lima/default/diffdisk` is skipped with `.vmDiskNeverDelete`.
  - A `.review` finding at `~/.colima` is skipped.
  - Nothing is moved to the Trash (temp home, dry run off).
- [ ] `Phase1RuleTests` or `UserCachesRule` tests: with `~/Library/Caches/lima` present, no finding.
- [ ] `docs/features/docker-safety.md`: add a one-line pointer saying the same rule covers
      lima, colima and minikube disks.

## Phase B — Inventory and parsers (PR 2, core only)

- [ ] `Sources/PareCore/VMTools/VMInstance.swift`: holds `tool`, `name`, `directory`, `diskPaths`,
      `driver`, `state` (`.running` / `.stopped` / `.unknown`), `allocatedBytes`, `logicalBytes`
      and `newestDiskWrite`.
- [ ] `Sources/PareCore/VMTools/VMToolStatusParsers.swift`:
  - `MinikubeProfileListParser` reads `valid[]` and `invalid[]`, with `Name`, `Status` and
    `Config.Driver`.
  - `LimaListParser` and `ColimaListParser` read NDJSON with `name`, `status` and `dir`.
  - Any drift returns nil.
- [ ] `Sources/PareCore/VMTools/VMInstanceInventory.swift`:
  - Find instances on disk first: a `lima.yaml` folder under the lima home and `~/.colima/_lima`,
    and `machines/<p>` under the minikube home.
  - Merge in the CLI state, with a `@Sendable ([String]) async -> String?` closure per tool as the
    test seam.
  - Fall back to the process snapshot through a `RunningExecutablesProviding` stub.
  - Measure allocated size with `FileSystemUtils.directorySize`, with a 5 s deadline per instance.
  - Dedupe by canonical path, so a colima instance is never also counted as lima.
- [ ] Tests, `Tests/PareCoreTests/VMInstanceInventoryTests.swift`:
  - Parser fixtures from Phase 0, plus garbage, empty output and ANSI noise, which must return nil.
  - Sparse file: `FileHandle.truncate(atOffset: 10 GB)` plus a 1 MB write. Assert
    `allocatedBytes < 10 MB` and `logicalBytes == 10 GB`.
  - CLI nil and no hypervisor process gives `.stopped`. CLI nil with `qemu-system-aarch64`
    running gives `.unknown`. A failed process snapshot gives `.unknown`.
  - An instance under `~/.colima/_lima/colima` is reported once, as colima.
  - A minikube profile with `Driver: docker` has no `diskPaths`.

## Phase C — Explain-only notes (PR 3)

- [ ] `Sources/PareCore/Rules/VMDisksRule.swift`: `.diagnostics`, `.advanced`, `sizeBytes` 0.
  - Reason text: "minikube 'dev' VM disk uses 11 GB, stopped for 42 days — delete it with `minikube delete -p dev` if unused".
  - Annotations: `.explainOnly(action:)` and `.noteAction(.revealInFinder(path:))`.
  - Gates as in decision 3 (`idleDays` = 14, `minimumBytes` = 1 GB).
- [ ] `Sources/PareCore/Scanning/RuleCatalog.swift`: register it in `developer`.
- [ ] Tests, `Tests/PareCoreTests/VMDisksRuleTests.swift`, with an injected inventory:
  - A stopped instance, idle 20 days, 2 GB gives one finding: `.diagnostics`, size 0, the right
    command per tool, and a reveal action.
  - A running instance, an unknown state, an instance idle 3 days, a 500 MB disk, and a docker
    driver each give no finding.
- [ ] `DiagnosticNoteTests`: the VM finding gives the headline before " — ", the command as the
      action, and `.revealInFinder` as the button.
- [ ] `ScanIntegrationTests`: VM findings are excluded from reclaimable totals and from
      `GrowthSnapshot` reclaimable paths.
- [ ] `CLAUDE.md` Known State: add one paragraph on VM disks. Update the rule count in Core Concepts.

## Phase D — Download caches (PR 4)

- [ ] `Sources/PareCore/Rules/VMToolCachesRule.swift`: whole folders, `.review`,
      `.developerPackageCaches`. Emits nothing while a VM tool process runs or the process
      snapshot fails.
- [ ] `Sources/PareCore/Scanning/ScanPolicy+VMDisks.swift`: add `isReclaimableVMToolCache(_:)`, an
      exact component match on `.minikube/cache/<child>`, `Library/Caches/lima` and
      `Library/Caches/colima`.
- [ ] `CleanupEngine.swift`: add a mandatory arm (as for pnpm) that admits these paths only through
      that predicate, and re-checks the running state per batch (unknown means refuse).
- [ ] `RuleCatalog.swift`: register it in `developer`.
- [ ] Tests:
  - Rule: temp home with `cache/iso` and `cache/preloaded-tarball` gives two `.review` findings.
    With a running stub, nothing. With a `nil` snapshot, nothing.
  - Engine: a cache path is trashed when idle and refused while `limactl` is running. A path
    under `~/.minikube/machines` is still refused with `.vmDiskNeverDelete`.
  - `FindingDeduplicator`: no overlap with `UserCachesRule` on a home that has both tools'
    caches.

## Out of scope / follow-ups

- Running native deletes from Pare (Maintenance). It cannot be undone, and History cannot
  restore it.
- Rancher Desktop (`Application Support/rancher-desktop/lima`), Podman machine
  (`~/.local/share/containers/podman/machine`), UTM, Parallels, OrbStack.
- The planned large-file and stale-dot-folder rules (roadmap backlog) must call `isVMDiskPath`
  before they emit anything.

## Open questions (user's call)

1. Should Pare ever run `minikube delete`, `limactl delete` or `colima delete` itself, from a
   confirmed Maintenance action? The plan says no: the note's button only reveals the folder.
2. Should Rancher Desktop and Podman machine disks join the Phase A deny-list now? It costs one
   line each and adds safety only.
3. Is a 14-day idle gate right, or should a stopped VM always get a note?
