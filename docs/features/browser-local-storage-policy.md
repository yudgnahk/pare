# Browser Local Storage & personal data policy

**Status:** binding product policy  
**Updated:** 2026-12-25  

## Summary

**Pare never includes browser Local Storage, cookies, history, or autofill in Quick Clean.**

History, cookies and sessions are never offered and never cleaned: the engine refuses them on every path. Local Storage,
autofill and website databases of a Chromium `Default` profile may be shown as **REVIEW** findings, **unchecked by default**.

## Why

| Store | Typical contents | Auto-delete risk |
|-------|------------------|------------------|
| **Local Storage** | Site data, PWA state, **session/auth tokens** for web apps | Forced logout, lost drafts, broken offline apps |
| **Cookies** | Session cookies, tracking IDs | Logout, lost preferences |
| **History / Web Data** | URLs, autofill | Privacy + form data loss |
| **IndexedDB** | App databases (often regenerable, sometimes not) | REVIEW — user choice |

Local Storage is **not** macOS Keychain, but it is **credential-adjacent**. The large, rebuildable part of a browser is its disk cache.

## What Pare cleans by default (SAFE)

- Chromium shader, GPU and code caches under Application Support, which regenerate automatically
- Disk caches of Chrome, Brave, Edge and Opera in `~/Library/Caches`: the folders `Cache`, `Code Cache` and `GPUCache`,
  directly in the browser's cache root or in one profile. They hold only what the browser downloads or
  compiles again; cleaning signs nobody out and makes the first page loads slower. They go to the Trash.

Safe is the label, not the tick: a cache written to in the last 3 days starts unticked and stays out of Quick Clean and
every bulk action ([cache-activity.md](cache-activity.md)), so the cache of a browser in daily use is Safe and unticked.

## What stays REVIEW (default off in selection)

- Safari and Firefox disk caches in `~/Library/Caches`
- Any other known cache folder of a Chromium browser there (`Media Cache`, `image_cache`: their
  contents are not confirmed for every browser)
- Service Worker data, any Chromium profile (untouched for 3 days)
- Local Storage, IndexedDB and WebSQL of the `Default` profile (3 days)
- Autofill / Web Data of the `Default` profile (30 days)

## Implementation notes

- Rules: `BrowserCachesRule` (SAFE + REVIEW), `BrowserExtendedArtifactsRule` (SAFE + REVIEW), `BrowserReviewDataRule`
  (REVIEW).
- `ScanPolicy.isSafeChromiumDiskCache` alone decides which disk cache is SAFE: a name of `safeChromiumDiskCacheNames`, as
  the folder itself, in a Chromium browser's cache root or profile, and nothing `requiresReview` names. The label changes
  no engine check and no route.
- Locations, layouts and bundle IDs: `ScanPolicy.browserStores`. `isRebuildableBrowserCache` lifts the 3-day age gate and
  raises the content-walk limits for disk, shader and code caches only, in the scan and the engine alike.
- One finding per profile and cache folder, never one per file, for every browser.
- Chromium shader, GPU and code caches count only directly inside a known browser root or profile
  (`isChromiumProfileFolderPath`).
- While a browser runs, everything Pare offers from its cache and profile folders is refused with "quit Chrome first"
  (`InUseBatchCheck`). The open-file check alone is not enough: Chrome holds almost none of its cache files open.
- Disk caches appear under App caches & logs. Only site data may be described as "may sign you out"
  (`CleanCategory.siteData`).
