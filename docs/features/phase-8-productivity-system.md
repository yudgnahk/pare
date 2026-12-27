# Phase 8 — Productivity & System Health

Productivity app caches, orphaned launch agents, and the Maintenance tab.

## Productivity caches — `ProductivityCachesRule`

`.safe` caches (confidence 0.92), skipped when the app is not installed:

- Slack: `Application Support/Slack/Cache`, `CachedData`, `Library/Caches/com.tinyspeck.slackmacgap`
- Zoom `us.zoom.xos`, Google Drive `com.google.drivefs.finderext`, Dropbox `com.dropbox.client2`
- Microsoft: Teams (`Application Support/Microsoft/Teams/Cache`, `teams`, `teams2`), OneDrive,
  Word, Excel, PowerPoint, Outlook under `Library/Caches`

`~/Documents/Zoom` (cloud recordings) is `.review`: the user may want to keep them.

## Orphaned launch agents — `OrphanedLaunchAgentsRule`

Reports `~/Library/LaunchAgents/*.plist` whose `Program` (or first `ProgramArguments`) binary no
longer exists. Category `.launchAgents`, `.advanced` (report-only), confidence 0.85.

- Report-only because the binary may have moved or live on an unmounted volume, and a user may have
  disabled the agent on purpose. `CleanupEngine` has no allow-marker for `LaunchAgents`.
- Skipped: plists under 30 days old, paths needing shell expansion (`$`, `~`), plists with no program.
- `/Library/LaunchAgents` and `/Library/LaunchDaemons` are out of scope (admin, more false positives).
- `AppUninstaller` removes an app's own agents during a Pare uninstall; this rule catches the rest.

## Maintenance tab

One-shot actions (`MaintenanceCatalog.sections`), one card and one button each, streamed into a per-card log. No sudo and
no "run all".

**Fix glitches**

| Action | Command |
|---|---|
| Restart Finder | `killall Finder`; asks first, because it stops any copy in progress |
| Restart Notification Center | `/usr/bin/killall NotificationCenter` |
| Restart Universal Clipboard | `/usr/bin/killall useractivityd`; asks first, because it may stop a paste from another device |
| Restart Input Menu | `/usr/bin/killall TextInputMenuAgent TextInputSwitcher` |
| Reset Quick Look | `/usr/bin/qlmanage -r`, then `/usr/bin/qlmanage -r cache` |

**Free up space**

| Action | Command |
|---|---|
| Vacuum SQLite databases | Mail `Envelope Index` (every `V*`) and Safari `History.db` |
| Docker system prune | `docker system prune -f`, never `--volumes`; shown only while Docker runs on a local `unix://` context |

**Left behind** ([below](#left-behind)): two lists, shown only while they have rows.

An action that asks first opens its question inside its card ([`InlineConfirm`](../architecture/task-screens.md#inlineconfirm)):
what it stops or deletes, the command, `Cancel` on Return and Esc. It never runs without that second click.

Actions on different cards may run at the same time; the same one cannot run twice at once. None starts while a task is in
Progress, and an uninstall or a Homebrew run waits for every running one (`OutsideWork`).

**Removed: Rebuild Launch Services.** `lsregister -kill -r …` dropped active VPN tunnels and forced a
Spotlight reindex.

**Removed: Flush DNS.** The system resolver's cache needs admin rights, so the action could not do what
its name says.

**Removed: Docker build cache (> 7 days / > 1 day).** A `builder` alias in Docker's config.json can
send `docker builder prune` to any CLI plugin (#141).

### Result

Each run ends with a `MaintenanceOutcome`; a stream that ends without one is "Failed". VoiceOver hears the end once, with its
reason: "Restart Finder: Failed. …".

| Badge | When |
|---|---|
| Done | Everything the title says was done |
| Stopped | The process quit, and macOS starts it again only when something needs it |
| Partly done | Some databases were compacted; the card names the skipped ones and why. A restart Pare cannot confirm, or a thumbnail cache that was not cleared |
| Nothing done | No databases found, all of them skipped (app open, no Full Disk Access, …), Docker removed nothing, or what the card restarts was not running |

A Mail or Safari folder that cannot be listed counts as "no Full Disk Access", not as "none found".

### Left behind

Read when the page opens, off the main thread, never on a timer. The heading shows only with a list, a list only with rows. A list
that cannot be read shows nothing and is logged.

**Disk images still open** (`DiskImageEjector`), one `Eject` per image.

- Source: `/usr/bin/hdiutil info -plist`, 10 s. Listed: a `.dmg` or `.iso` of this user, every mounted volume directly under
  `/Volumes` and visible in Finder, exactly one whole disk `/dev/disk<N>` (an APFS container does not count).
- Left out: images under `/System`, `/Library`, `~/Library`, the temporary folders, an app bundle or a hidden folder (except the
  Trash); sparse and encrypted images. When unsure, the image is left out.
- Idle means no open file and no program running from the volume. Without the open-file listing or the process list nothing is
  idle. A row that is not idle has no button and says why ("In use by Preview.").
- Eject checks again that nothing is open, then reads the list again: path, volumes and device must be the same. Then
  `/usr/bin/hdiutil detach /dev/disk<N>`, 60 s, once, never `-force`. "Ejected" is said only when the list no longer has the image.
- Pare never touches the image file. A writable image says "Writable".
- An eject is outside work like the actions: an uninstall waits for it, and it does not start while a task is in Progress.

**Commands left by removed apps** (`LeftoverCommandFinder`), one `Move to Trash` for all that Pare may take, and
`Show in Finder` per row.

- Symbolic links in `ScanEnvironment`'s command folders whose chain ends inside an `.app` that does not exist.
- Left out: links that pass through `Cellar` or `Caskroom`, an app that is in an application folder under the same name, and a
  target under `/Volumes` or whose nearest existing folder is not on the startup disk (it may only be unplugged).
- `PathWalk` follows links with `lstat` and stops at a cloud-only folder.

`LeftoverCommandRemover` moves them, only the link and never its target:

- It takes only rows of the list, which keep the link's identity (device, inode, creation time, owner, resolved path). Right before
  each move the finder must still return the same name, path and target, and the link must be the same one. Else
  "It changed." or "Already gone."
- The folder must belong to the user and be writable; in a sticky folder the link must be the user's too.
- An excluded path stays, and so does everything while the exclusion list can't be read. The list says so and has no button for them.
- The undo record names the link before it moves and gets its place in the Trash after. If the first save fails nothing moves; if the
  second fails the link goes back. Either way the run stops.
- The Trash takes whatever has the name at that moment, so the moved item's identity is compared again. Another item is put back,
  never over something new; if it can't go back, History has it.
- Trash only. `FileManager.trashItem` moves a dangling link as it is and keeps its inode and creation time, and `TrashRestorer`
  uses `lstat` and an exclusive rename, so History puts it back dangling with no special case. Checked on APFS, macOS 27.3.
- A folder that is not the user's: below the list, `sudo rm '<link path>'` with `Copy Command`, quoted for the shell. A path with a
  control, format or other hidden character gets none. Pare never runs it.
- The question names how many go and closes when the list changes. A move is outside work like an eject, and like an eject it
  does not hold back a quit.

### Fix glitches safety

`GlitchFixCommands.swift` holds the constant names and arguments; `GlitchFixer` runs them.

- SIGTERM to exact process names only: never `-9`, `-m` or any other option. Never `pboard` (it holds the clipboard),
  `sharingd` (it would stop an AirDrop transfer), `imklaunchagent` or an input method.
- After a restart, Pare reads the process list (never arguments) for up to about 5 seconds. "Done" needs a new instance of every process
  that ran before. The old instance still there is "It has not quit yet."; none is "macOS has not started it again yet."; an
  unreadable list is "Pare can't tell if it started again." All three are "Partly done".
- `useractivityd` and `TextInputSwitcher` have no `KeepAlive` in their launchd job, so macOS starts them only when something
  asks. Staying away is "Stopped" for them, not a failure.
- launchd waits up to 10 seconds before it starts a process again that quit soon after its last start, so a second run right
  away can end as "Partly done".
- Quick Look: a failed reset is "Failed" and leaves the thumbnail cache alone; a failed cache reset is "Partly done".
- A command that takes over 20 seconds is stopped and reported as "Failed".
- Restart Finder does not check that Finder came back.

### Vacuum safety

Per database, one `sqlite3 <path> -init /dev/null <sql>` per step: `PRAGMA quick_check` (must print
`ok`), `wal_checkpoint(TRUNCATE)`, `VACUUM`, `wal_checkpoint(TRUNCATE)`. The checkpoints stop a
WAL-mode database from keeping a database-sized `-wal` file.

- Skipped when the owning app runs, `quick_check` fails, the database is busy, or free space is
  below 2 × (database + WAL). One skipped database never stops the others.
- `-init /dev/null` keeps a user's `~/.sqliterc` from changing the parsed output.
- A checkpoint busy before `VACUUM` skips the database; busy after it logs a warning, never a ✓.
- Messages `chat.db` is never vacuumed: a system daemon keeps it open even when Messages is quit.
