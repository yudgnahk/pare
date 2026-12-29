# Diagnostics (explain-only)

Findings that say what is wrong and what to do. Pare never cleans them.

- Category `.diagnostics`, risk `.advanced`, annotation `FindingAnnotation.explainOnly(action:)`. `CleanupEngine` blocks
  the category whatever its risk label, and totals leave it out.
- `reason` and the `explainOnly` action are the CLI's text and stay as they are.
- Each rule also sets `.brief(DiagnosticBrief)`: its `DiagnosticKind`, a title of at most six words (a name from the disk
  may make it longer), one fact, and sometimes a second line or a tag. The kind gives the tier; text is never parsed.
- A finding has at most one button, set by the rule with `.noteAction(DiagnosticAction)`. `DiagnosticActionPerformer` only
  opens, reveals or copies.
- A rule that can't read its source, or meets a format it doesn't know, stays silent.
- The app draws only the digest (below). `DiagnosticNote` is what the CLI prints.

## Tiers and the digest

`DiagnosticDigest.make(from:maxRows:)` is pure: it reads findings and nothing else.

| Tier | Kinds |
|---|---|
| Fix now | deleted open files, swap, memory pressure, launch agent loop, tiny-file queue, iCloud uploads, Docker memory, browser old versions, partial downloads |
| Yours to remove | VM disks, Android emulators, large files, old archives in Downloads, AI models, dot folders, Go toolchains, npm projects |

- **Results rows (`rows`, at most 4):** findings of one kind fold into one row with a count; every "yours to remove"
  finding folds into one row, "N large items only you can remove", whose button opens the detail screen. Rows with a size
  come first, largest first; rows without one follow in the order iCloud, memory, launch agent, Docker. The "yours to
  remove" row always keeps a slot.
- **`showAllCount`:** the number of detail items, set when the detail screen holds more than the rows show. The "yours to
  remove" row alone gets no link.
- **Detail (`fixNow`, `groups`):** one row per finding, with the second line (the brief's, else the explain-only action).
  Deleted-files holders stay one row: apps are named, macOS is left to a restart. Groups are sorted by size.
- A size that stopped early reads "≥"; one such size inside a fold makes the fold's total "≥".
- A diagnostic without a brief is shown as a fix-now row with the reason up to " — " as its title. It is never dropped.

## Folders around a diagnostic

A cleanable folder goes to the Trash whole, so a note about something the user may want inside it makes the folder size
only (`DiagnosticKind.marksSomethingToKeep`, `ReportOnlyHolders`). A note at the folder's own path never holds it.

| | Kinds |
|---|---|
| Hold the folder | large files, old archives in Downloads, partial downloads, VM disks, Android emulators, AI models, dot folders, Go toolchains, iCloud uploads, launch agent loop, any note without a brief |
| Do not | swap, memory pressure, Docker memory (state of the Mac); deleted open files (already gone, and the in-use gate covers the folder); tiny-file queue (a cache to rebuild); browser old versions (the app-copy gate decides); npm projects (the note is on `node_modules` itself) |

## Buttons

| Action | Opens | Used by |
|---|---|---|
| `showProcesses(pids:)` | Pare's [Processes tab](process-monitor.md#from-smart-scan), titled `Processes`: only those processes, or all by memory for an empty list. Ticks nothing. A process macOS owns gets no button | deleted open files, swap, memory |
| `openLoginItems`, `revealInFinder` | Login Items; Finder | launch agents, queues, downloads, files, dot folders, `~/sdk`, npm projects, unregistered emulators |
| `openICloudStorage`, `openDockerDesktop` | System Settings; Docker Desktop (starts its VM) | iCloud, Docker memory |
| `copyCommand` | Nothing: the command goes to the pasteboard and Pare never runs it | Lima, Colima, minikube, Podman, registered emulators, Hugging Face, Ollama, Go module cache |
| `openApp(bundleID:name:)` | The app, by a bundle ID the rule holds as a constant; never quits or relaunches | Chromium browsers, Parallels, UTM, VMware Fusion |

- A copied command is complete: never a `<placeholder>`. Ollama copies `ollama list`, because only the user can pick a model.
- A name from the disk goes into a command only through `DiagnosticCommand.make`: letters, digits, `.`, `_`, `-`, no
  leading `-`. Any other name means no command.
- No button on purpose: tool-managed VM disks with an unsafe name and Colima's data disk (Finder would corrupt the tool's
  state), app model folders (the app's bundle ID is not known), and macOS-only deleted-file holders (only a restart helps).

## On screen

`ScanDashboardViewModel.attention` (`AttentionContent`) is rebuilt whenever the findings change: the digest, plus the bundle
IDs of `Open <name>` buttons whose app is not installed. The lookup runs once per scan, never in a view; a missing app hides
the button and keeps the row.

- **Results screen (`DiagnosticsBlock`):** the digest's rows. Each is a glyph, a title, one fact and one button. The tooltip
  holds the full reason and the advice, so a rule's "(+N more)" stays reachable. `Show all N` appears only with
  `showAllCount`; the folded row's button is `Show`. Under 620 pt the fact moves under the title. No diagnostics, no block.
- **Detail screen (`AttentionDetailView`, `SubPage.attention` of Smart Scan):** "N items · Pare changes nothing here", then
  "Fix now" with each row's second line, then "Yours to remove" in groups with totals. The largest group starts open. A
  command is printed under its row, so it can be read before `Copy Command` is pressed. A newer scan rebuilds the page; with
  nothing left it reads "Nothing needs attention." and keeps Back.
- **`Copy Command`** reads `Copied` for 2 s and VoiceOver hears "Command copied" (`AttentionCopyFeedback`).
- **VoiceOver:** a row is one element, "title, fact", with the button as its named action.
- The "yours to remove" glyph is `textTertiary`, never `warm`: that colour is space Pare can reclaim.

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
