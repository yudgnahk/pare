# Runaway system daemons (explain-only diagnostics)

Status: idea, not scheduled. Observed on a Mac mini (M4, 16 GB, macOS 27.2) on 2026-11-09/10.

## Problem

A system daemon can loop for weeks, burning a core and writing tens of GB to disk, with no visible
cause. Activity Monitor names the daemon that suffers (`corespotlightd`), not the one that causes
it. Killing the daemon, rebuilding indexes or moving index folders only restarts the loop.

## Case: Photos syndication sync loop

- Symptom: `corespotlightd` 80–95 % CPU and `photolibraryd` ~40 % for weeks.
  `photolibraryd` disk-write report: 34 GB in ~4 h (limit 0.4 MB/s), "On Behalf Of corespotlightd".
- Cause: `photolibraryd` reruns its "Shared with You" (syndication) sync without pause. Each pass
  rewrites three keys in `ZGLOBALKEYVALUE` of
  `~/Library/Photos/Libraries/Syndication.photoslibrary/database/Photos.sqlite`:
  `LastChatSyndicationSyncDate`, `LastAttachmentSyndicationSyncDate`, `LastDeleteSyndicationSyncDateKey`.
  Their `Z_OPT` (Core Data version counter) passed 35 million each and grew ~25/s per key. Each pass
  queries Spotlight, which is why `corespotlightd` carries the CPU cost.
- The main library had the same keys at 146 million. Turning off Shared with You for Photos only
  moved the loop from one library to the other.
- Fix: turn Shared with You off for the whole system (Messages → Settings → Shared with You, or
  `com.apple.SocialLayer SharedWithYouEnabled = false`), then restart `photolibraryd`.
  Verified when `Z_OPT` stops changing across two reads 30 s apart.

## What Pare could do

Report-only, `.diagnostics` category, like `CrashLoopRule` and `LaunchdRestartLoopRule`.

1. **Disk-write reports.** Parse `*.diag` in `/Library/Logs/DiagnosticReports` and
   `~/Library/Logs/DiagnosticReports` (`Event: disk writes`). Show process, GB written, duration,
   limit, and the `On Behalf Of` process. Several reports for one process within days = a loop.
2. **Sustained CPU.** A system daemon whose CPU time is above ~50 % of its elapsed time over hours,
   from `ps -o time=,etime=`. Lists suspects, does not claim a cause.
3. **Known signatures.** A small table of loops with an exact check and the fix. First entry: the
   syndication keys above. Read a copy of `Photos.sqlite` plus `-wal` (opened read-only), take two
   samples, and report the rate. Never open the live database for writing.
4. **Guidance, not action.** Show the setting to change and how to verify. Pare never edits system
   preferences or kills system daemons on its own.

## Notes

- Full Disk Access is needed to read the Photos library database.
- `log show` returns nothing for these daemons without extra privileges, so it is not a usable source.
- Plain `du` and Activity Monitor CPU both point at the wrong process. The counter in the database
  is the only direct evidence.
