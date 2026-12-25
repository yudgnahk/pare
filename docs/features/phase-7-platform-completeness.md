# Phase 7 — Platform Completeness

Docker storage, iOS backups, and browser data beyond render caches.

## Docker

`DockerStorageRule` reports only Docker Desktop's logs, untouched for 3 days (`.safe`). Everything else about Docker,
including why its VM disk is never touched: [docker-safety.md](docker-safety.md).

## iOS / iPadOS backups — `MobileSyncBackupsRule`

Scans `~/Library/Application Support/MobileSync/Backup/` (one folder per backup) and reads each
`Info.plist` for device name, iOS version, last backup date and serial number. A backup without a
readable serial number and date is not offered.

- Backups are grouped by serial number. The newest backup of each device is never flagged.
- Any older backup over 30 days old is `.review`, when a newer backup is complete.
- A backup is complete when `Status.plist` says `SnapshotState` = `finished` with a run date, `Manifest.plist` is readable,
  `Manifest.db` (or `Manifest.mbdb`, iOS 9 and earlier) is not empty, and no `Snapshot` folder is left. `Info.plist` alone
  proves nothing: it is written before any data moves. Anything unknown counts as not complete.
- An unfinished backup is offered only beside a newer complete one: it can hold the device's only usable data.
- A device's only complete backup is flagged once it is over 180 days old, advising a fresh backup first.
- `CleanupEngine` applies the same decision again (`ScanPolicy.deviceBackupDecision`) and keeps a backup that was renewed
  after the scan, or that became the device's only one.
- When every newer complete backup is unencrypted and this one is encrypted, the row says what they lack: saved passwords
  and Health data (`IsEncrypted` in `Manifest.plist`).
- Deep Clean leaves out a device's last complete and last encrypted backup; only the row's own tick cleans them.
- Category `.deviceBackups`, always `.review` (personal data), confidence 0.90.
- The Scan tab shows a Device Backups card: device, iOS version, date, size.

## Browser review data — `BrowserReviewDataRule`

Autofill data, IndexedDB and WebSQL of the `Default` profile (`Web Data`, `IndexedDB/`, `databases/`) in Chrome, Brave,
Edge, Arc and Opera. Always `.review`, untouched for 30 days. What Pare never offers, and why:
[browser-local-storage-policy.md](browser-local-storage-policy.md).
