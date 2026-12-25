# Diagnostics (explain-only)

Findings that say what is wrong and what to do. Pare never cleans them.

- Category `.diagnostics`, risk `.advanced`, annotation `FindingAnnotation.explainOnly(action:)`. `CleanupEngine` blocks
  the category whatever its risk label, and totals leave it out.
- The app shows one line each in `DiagnosticsBlock` (`DiagnosticLine`, built from `DiagnosticNote`): the reason up to
  " — ", then the action, full text on hover.
- A line has at most one button, set by the rule with `.noteAction(DiagnosticAction)`. `DiagnosticActionPerformer` only
  opens things. Most file and folder diagnostics have advice but no button.
- A rule that can't read its source, or meets a format it doesn't know, stays silent.

## System health

| Rule | Says something when | Notes |
|---|---|---|
| `DeletedOpenFilesRule` | A command holds ≥ 10 MB of deleted files | One `lsof +L1`, deduplicated by device and inode; all holders fold into one note. Those in macOS folders (`ProcessPolicy`, via `proc_pidpath`) count as "macOS": restart the Mac, never named |
| `SwapUsageRule` | Swap ≥ 4 GB | `HeavySwap.limitBytes`, the one limit shared by Smart Scan, Processes, the sidebar meter and `MemoryPressureRule` |
| `MemoryPressureRule` | The Mac ran out of memory in the last 7 days | `JetsamEvent-*.ips`, newest first, up to 64 MB read, after which the count is a floor. System-wide shortage only, never `per-process-limit`. Size 0. Warns when low disk meets high swap |
| `LaunchdRestartLoopRule` | A user launch agent has `runs` > 1000 and a bad last exit | Read-only `launchctl print`, at most 20 services |
| `TinyFileQueueRule` | ≥ 100k direct files, ≥ 90 % under 4 KB, allocated ≥ 4× logical, newest > 30 days | Application Support, Caches and home dot folders to depth 3; 3M entries, 5 s per folder, 20 s in all |
| `ICloudStuckUploadsRule` | An upload blocked by a full quota is ≥ 72 h old | See below |
| `DockerMemoryRule` (developer) | Docker's VM may hold too much RAM | [docker-safety.md](docker-safety.md) |

`CrashLoopRule` and `RunawayLogsRule` are explain-only too, in the logs category.

## Files Pare leaves to the user

Each rule lists at most five, largest first, except VM disks, emulators, toolchains and browser versions.

| Rule | Reports |
|---|---|
| `LargeFilesRule` | Files ≥ 1 GB and database dumps ≥ 200 MB, untouched for 30 days, in Desktop, Documents, Downloads, Movies |
| `OldDownloadArchivesRule` | Archives > 200 MB directly in Downloads, untouched for 90 days. Encrypted names, backup-named files and installer zips are skipped |
| `PartialDownloadsRule` | Browser partial downloads and stuck Docker Desktop updates ≥ 50 MB, idle for 2 days |
| `BrowserOldVersionsRule` | Old Chrome, Chrome Beta, Edge or Brave versions ≥ 100 MB kept until relaunch |
| `AIModelWeightsRule` | Hugging Face and Ollama models, and weight files in Application Support, ≥ 500 MB |
| `StaleDotFoldersRule` | Home dot folders ≥ 500 MB untouched for 90 days. Credentials, shared stores and never-clean holders are skipped |
| `GoToolchainsRule` (developer) | All but the newest Go toolchain in the module cache and `~/sdk`, ≥ 100 MB |
| `NpmDuplicateDependenciesRule` (developer) | npm projects with `node_modules` ≥ 200 MB that pnpm would share. Never offers to delete them |
| `VMDiskImagesRule`, `AndroidEmulatorImagesRule` (developer) | See below, ≥ 512 MB allocated |

## iCloud uploads

`ICloudStuckUploadsRule` runs `brctl quota` (5 s) and, only when under 1 GB remains, `brctl status` (45 s).
`ICloudUploadStatusParser` keeps only counts, bytes, the oldest age and the top-level folder (`Desktop`, `Documents`,
`iCloud Drive`), never file names. The size is 0: the staged copy in `CloudDocs` freed no space when it was cleared.

`CloudDocs` and all of `~/Library/Mobile Documents` are never-clean, and `InstallerFileRule` does not search iCloud Drive:
trashing something there deletes it on every device.

## Virtual machine disks

The action is always the owning tool's own command, or "delete it in the app".

- **Lima, Colima:** instance `diffdisk`/`basedisk` and `_disks/*/datadisk` under `~/.lima` or `LIMA_HOME`, and under
  `~/.colima/_lima` or `COLIMA_HOME` (when `~/.colima` is missing, the `colima/_lima` folder in `XDG_CONFIG_HOME` and
  `~/.config`).
- **minikube:** `machines/<profile>` holding a disk image. A `<profile>-mNN` folder whose `profiles/<profile>` exists is an
  extra node and gets `minikube node delete`. The docker driver lives in `Docker.raw` and is not reported.
- **Podman:** `.raw`/`.qcow2` disks in the machine folder of `XDG_DATA_HOME` or `~/.local/share`. The owner is the machine
  whose config names that exact disk, else the machine whose name gives the file stem `<name>-<arch>`, `<name>` or (Podman 4)
  `<name>_<image>`, never any other `<name>-…`. With no owner the action says to check `podman machine ls` instead of naming
  a machine.
- **Parallels, UTM, VMware Fusion:** bundles directly in each app's default folder. No symlinks, no custom locations.
- A linked library folder is read once (`VMDiskRoots.unique`).

Their homes and anything at or under a `.pvm`, `.utm` or `.vmwarevm` name are never-clean
(`ScanPolicy.isVMBundleComponent`; reverse-DNS names such as `com.utmapp.utm` are not bundles). A disk under a custom
`XDG_DATA_HOME` is reported but its path is not protected. `~/.minikube/cache` and Podman's image store are out of scope.

## Android emulators

Every `*.avd` folder with a `config.ini` in an AVD home (`ANDROID_AVD_HOME`, `ANDROID_EMULATOR_HOME`, `ANDROID_USER_HOME`,
`ANDROID_SDK_HOME`, `~/.android/avd`). It is registered when some `<name>.ini` points at it through `path=` or `path.rel=`,
and the `avdmanager delete avd -n` action uses that `<name>`, which may differ from the folder's. An unregistered folder
gets a "quit, then delete in Finder" action. `~/.android/avd` is never-clean. SDK system images are out of scope.
