# Large caches found but not cleaned (2026-11-28)

Status: note for the owner to review. Nothing changed in code. Installed app: `/Applications/Pare.app`,
1.0.0, built 2026-11-10 (about `9c75dbf`), so it has none of the 2026-11-23 fail-closed commits.

## What happened

Data comes from `~/Library/Application Support/Pare/growth/` and `transactions/`.

| Time | Event |
|---|---|
| 07:28:43 | Smart Scan done: Browser Caches 3.36 GB, `~/Library/Caches/Homebrew` 509 MB |
| 07:29:50 | Clean transaction `D07511B6`: 32 items, 0.96 GB, **all `safe`**. No Chrome cache, no Homebrew |
| 07:30:08 | Rescan still lists Browser Caches 3.35 GB and Homebrew 509 MB |
| 07:31 | Another cleaner tool removed Chrome cache (~1.35 GB) and Homebrew (509 MB) |
| later | The owner rescans and Pare finds neither. This part is correct, because they are gone |

So the scan found both. The problem is that the clean left both on disk.

## Open questions

1. **Chrome cache is excluded by default.** `BrowserCachesRule.riskLevel = .review`. The default
   selection seems to be Safe only (`ScanDashboardViewModel.swift:401`, `ScanDashboardItems.swift:90`),
   so 3.3 GB of browser cache, the biggest reclaimable item, needs a manual tick. HTTP/code/GPU
   cache is reconstructible. Decide whether that subset should be `.safe` and keep IndexedDB,
   Service Worker and Local Storage as `.review`. See `browser-local-storage-policy.md`.
2. **Homebrew is `.safe` but was not in the clean.** It is not yet known whether the owner unticked it
   or the app dropped it, for example through the hot-cache untick (PR #82 `feat/cache-hot-unticked`) or an
   in-use check. Reproduce by scanning, opening the clean sheet without touching anything and
   checking whether Homebrew is ticked.
3. **Trash hides the gain.** Items go to `~/.Trash`, so `freeBytesBefore/After` read 9.77 → 9.76 GB
   for a 0.96 GB clean. Free space only grows after Trash is emptied. The UI may need to say so.
4. **Running beside another cleaner.** Another tool cleaning at the same time removes items from a
   scan the user is still looking at. The cleanup engine should skip items that no longer exist and
   report them as gone, not as failures. This is not verified.

## Side finding: the mtime cache misses nested changes

`CachedFileTraversal` reuses the in-memory file list when the **root** directory's
`contentModificationDate` is unchanged. A directory's mtime only changes when its direct children
change. Chrome writes deep under `Default/Cache/Cache_Data/`, so a second scan in the same app
session can return a stale list: wrong sizes, or files that no longer exist. A cold start is not
affected, because the file cache is in memory only.
