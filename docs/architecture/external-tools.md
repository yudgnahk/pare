# Running other programs

Pare can hold Full Disk Access, so a program it starts can read what the user never shared with that program. These rules
keep someone else's code from borrowing that access.

## go, uv, pnpm and docker: only a confirmed copy

Scans, cleanup and Maintenance run these only through `ToolCommandRunner.captureConfirmed` or
`ConfirmedToolRegistry.launchURL(for:)`.

- The user confirms one path per tool in Settings → Developer tools. The registry (one Keychain item) keeps the path plus
  device, inode, size and dates. Unconfirmed, changed, or a Keychain read slower than 2 s all mean "tool absent".
- Only Mach-O files that link nothing outside `/usr/lib` and `/System/Library` can be confirmed (`MachOLinkInspector`).
  Scripts never can: they load files a fingerprint does not cover.
- A Keychain entry is only a claim, because code running as the same user can create the item first. Every use checks the
  file again and requires the path to be the copy `ToolSearchPath` would offer. Only stable code signing closes the rest.
- `ToolSearchPath` only suggests candidates. The CLI has no confirmed tools.
- `ToolSpawnEnvironment` drops `NODE_OPTIONS`, `NODE_PATH`, `DOCKER_CONFIG`, `DOCKER_CLI_PLUGIN_EXTRA_DIRS`, `DYLD_*` and
  `GIT_*`, and sets `GOTOOLCHAIN=local` and an empty git configuration.

More on docker: [docker-safety.md](../features/docker-safety.md).

## git: only Apple's

- `GitLocator` finds Apple's git in a root-controlled developer directory (`RootControlledExecutable`), never Homebrew's
  or another copy the user can write to.
- It runs with a fixed environment and `--no-lazy-fetch`, so nothing a scanned repository's config names can execute.
- `.notInRepository` needs exit code 128 **and** `GitRepositoryAbsence`'s proof that no `.git` or bare layout sits on the
  physical path up to `/`. Any other answer is `.refused`; a call that timed out or could not run is `.failed`.
- One call gets at most 10 s, and never more than what is left of the 20 s per batch. A scan with `.failed` build folders
  is incomplete; one with only `.refused` folders is not.

## brew: through `BrewRunner`

Every brew process goes through `BrewRunner` and is registered in `HomebrewActivity` before launch, so Stop and Quit reach
it. It gets SIGINT to its process group, never SIGTERM. A quit asks once, on the task's screen
([task-screens.md](task-screens.md#quitting-during-a-task)). Rules for upgrades, adopting and leaving:
[homebrew-manager.md](../features/homebrew-manager.md).

## launchctl: read-only, except one bootout

`/bin/launchctl` is Apple's and is run by its fixed path through `ToolCommandRunner`.

- `print gui/<uid>` and `print gui/<uid>/<label>`: restart-loop notes (`LaunchdRestartLoopRule`).
- `print system/<label>` and `print gui/<uid>/<label>`: whether an app's system file has a job running now
  (`SystemItemRunCheck`). It answers without root. 2 s per call, at most 8 calls per check.
- `bootout gui/<uid>/<label>`: only for a user launch agent the uninstall is about to move (`LaunchctlAgentUnloader`).
- A label comes from a plist another program wrote: it must be one word without `/` before it becomes part of a target.
- Never the system domain for anything but `print`, and never with sudo.

## hdiutil: list, and detach one image

`/usr/bin/hdiutil` is Apple's and is run by its fixed path through `ToolCommandRunner`, only by `DiskImageEjector`.

- `info -plist`: which disk images are attached.
- `detach /dev/disk<N>`: only after a click on `Eject`. `MaintenanceCommand.detach` refuses any other spelling of the device.
- Never `-force`, `attach` or `create`. Rules: [phase-8-productivity-system.md](../features/phase-8-productivity-system.md#left-behind).

## Timeouts

`ToolCommandRunner`'s timeout is hard. The child runs in its own process group, gets SIGTERM, then SIGKILL, and the call
answers nil without waiting for the end of the output.
