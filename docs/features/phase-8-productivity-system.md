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

One-shot repair actions (`MaintenanceCatalog`), streamed into a per-card log. No sudo.

| Action | Command |
|---|---|
| Restart Finder | `killall Finder`; asks first, because it stops any copy in progress |
| Vacuum SQLite databases | Mail `Envelope Index` (every `V*`) and Safari `History.db` |
| Docker system prune | `docker system prune -f`, never `--volumes`; shown only while Docker runs on a local `unix://` context |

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
| Partly done | Some databases were compacted; the card names the skipped ones and why |
| Nothing done | No databases found, all of them skipped (app open, no Full Disk Access, …), Docker removed nothing, or Finder was not running |

A Mail or Safari folder that cannot be listed counts as "no Full Disk Access", not as "none found".

### Vacuum safety

Per database, one `sqlite3 <path> -init /dev/null <sql>` per step: `PRAGMA quick_check` (must print
`ok`), `wal_checkpoint(TRUNCATE)`, `VACUUM`, `wal_checkpoint(TRUNCATE)`. The checkpoints stop a
WAL-mode database from keeping a database-sized `-wal` file.

- Skipped when the owning app runs, `quick_check` fails, the database is busy, or free space is
  below 2 × (database + WAL). One skipped database never stops the others.
- `-init /dev/null` keeps a user's `~/.sqliterc` from changing the parsed output.
- A checkpoint busy before `VACUUM` skips the database; busy after it logs a warning, never a ✓.
- Messages `chat.db` is never vacuumed: a system daemon keeps it open even when Messages is quit.
