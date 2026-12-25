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

Actions on different cards may run at the same time; the same one cannot run twice at once. None starts while a task is in
Progress, and an uninstall or a Homebrew run waits for every running one (`OutsideWork`).

**Removed: Rebuild Launch Services.** `lsregister -kill -r …` dropped active VPN tunnels and forced a
Spotlight reindex.

**Removed: Flush DNS.** The system resolver's cache needs admin rights, so the action could not do what
its name says.

**Removed: Docker build cache (> 7 days / > 1 day).** A `builder` alias in Docker's config.json can
send `docker builder prune` to any CLI plugin (#141).

### Result

Each run ends with a `MaintenanceOutcome`; a stream that ends without one is "Failed".

| Badge | When |
|---|---|
| Done | Everything the title says was done |
| Stopped | The process quit, and macOS starts it again only when something needs it |
| Partly done | Some databases were compacted; the card names the skipped ones and why. A restart Pare cannot confirm, or a thumbnail cache that was not cleared |
| Nothing done | No databases found, all of them skipped (app open, no Full Disk Access, …), Docker removed nothing, or what the card restarts was not running |

A Mail or Safari folder that cannot be listed counts as "no Full Disk Access", not as "none found".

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
