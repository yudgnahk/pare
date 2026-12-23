# Browser Local Storage & personal data policy

**Status:** binding product policy  
**Updated:** 2026-12-23  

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

Local Storage is **not** macOS Keychain, but it is **credential-adjacent**. Large browser reclaim comes primarily from **HTTP cache** and **Service Worker** caches—not from default-wiping Local Storage.

## What Pare cleans by default (SAFE)

- Chromium shader, GPU and code caches under Application Support, which regenerate automatically

## What stays REVIEW (default off in selection)

- Disk caches in `~/Library/Caches` (Chrome, Safari, Firefox, Brave, Edge, Opera): one item per profile and cache folder
- Service Worker data, any Chromium profile (untouched for 3 days)
- Local Storage, IndexedDB and WebSQL of the `Default` profile (3 days)
- Autofill / Web Data of the `Default` profile (30 days)

## Implementation notes

- Rules: `BrowserCachesRule` (REVIEW), `BrowserExtendedArtifactsRule` (SAFE + REVIEW), `BrowserReviewDataRule` (REVIEW).
- Locations, layouts and bundle IDs: `ScanPolicy.browserStores`. `isRebuildableBrowserCache` lifts the 3-day age gate and
  raises the content-walk limits for disk, shader and code caches only, in the scan and the engine alike.
- While a browser runs, everything Pare offers from its cache and profile folders is refused with "quit Chrome first".
  The open-file check alone is not enough: Chrome holds almost none of its cache files open.
- `CleanupEngine.quickClean` only accepts `.safe`.
- UI: selection defaults = all SAFE checked, all REVIEW unchecked.

## User-facing copy (suggested)

> **Browser personal data** may sign you out of websites. Leave these unchecked unless you know you want them removed.
