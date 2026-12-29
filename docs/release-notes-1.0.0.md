# Pare 1.0.0

<!-- Paste everything below this comment into the GitHub release for v1.0.0. -->

Pare is a free, open-source (MIT) disk cleanup app for macOS 13 or later. It finds caches, logs,
installers, old app versions, build leftovers and idle project dependencies, and marks each finding
Safe, Review or Advanced. Caches that apps rebuild are deleted at once, so the space comes back right
away; everything else goes to the Trash and can be put back from History. Pare also has an App Manager (uninstall with leftovers), a Disk Analyzer, a Homebrew
manager, a Processes tab and a few Maintenance actions.

Universal build: Apple silicon and Intel.

> **Ad-hoc signed, not notarized.** Pare has no Apple Developer ID, so macOS blocks the first launch
> until you approve it once (step 2 below). Only install builds from this releases page.

## What's new since rc.2

- **Processes tab:** what is using memory and CPU, as a tree, with system cards and Quit.
- **Space comes back at once.** A fixed list of rebuildable caches (npm, Yarn, Cargo, Gradle, Homebrew,
  pip and similar) is deleted for good. Pare says what is deleted and what goes to the Trash before you
  confirm, and Undo covers everything in the Trash.
- **Uninstall several apps together**, each with Keep data (the default) or Remove found data. Pare lists what it kept.
- **Old versions are Safe:** older copies of an app and old versioned installs, always through the Trash.
- **More explained in Diagnostics:** large files, unfinished downloads, old browser versions, AI models,
  idle home folders and Docker memory, each with one line on what to do.
- **Smart Scan** lists results in familiar categories, starts collapsed, and has one Clean button.
  It cleans what is ticked and nothing else; Quick Clean and Deep Clean are gone.
  The clean is reviewed and reported on one screen; "Clean the Rest" tries again what was only in use.
- **Safer cleanup:** if Pare can't check which files are open, it holds back folders and app data
  instead of trashing them. Browser Service Worker data needs review and is never ticked for you.
  iCloud Drive is never cleaned.
- **VM and emulator disks** (Lima, Colima, minikube, Podman, Android emulators, Parallels, UTM,
  VMware Fusion) and old archives in Downloads show up in Diagnostics with advice. Pare never
  deletes them.
- **Docker** actions run only the docker you confirm in Settings → Developer tools, only on a local
  Docker context, and ask first with the context name.
- The two **Docker Build Cache** actions from rc.4 are gone, because Docker's config can send
  `docker builder prune` to any plugin.
- **Keyboard:** ⌘1–⌘7 switch tabs, ⌘F searches, ⌘, opens Settings. Return never confirms a destructive question.
- History shows how much went to the Trash. The uninstall screen no longer freezes on large apps.
- Shorter text everywhere. Full list: [`CHANGELOG.md`](https://github.com/yudgnahk/pare/blob/master/CHANGELOG.md).

## 1. Install

**DMG.** Download `Pare-1.0.0-adhoc.dmg`, open it and drag **Pare** to **Applications**.
To check the download, put `SHA256SUMS` in the same folder and run
`shasum -a 256 --ignore-missing -c SHA256SUMS`.

**Homebrew.**

```bash
brew tap yudgnahk/tap
brew trust yudgnahk/tap      # Homebrew 7+ only; older Homebrew skips this step
brew install --cask pare
```

Homebrew 7 needs the `brew trust` step for third-party taps such as this one.

## 2. First launch: Open Anyway

1. Open Pare from Applications. macOS says it can't verify the app. Click **Done**.
2. Open **System Settings → Privacy & Security**, scroll to **Security**, and click **Open Anyway**
   next to "Pare was blocked". Enter your password, then click **Open**.

You need this once per installed version, whether you installed from the DMG or Homebrew.

## 3. Grant Full Disk Access

Scans work without it, but miss some browser data, backups and other apps' files. Pare shows a card, **Full Disk
Access is off**, and after a scan names what it could not read.

**macOS 13 to 27.2.** Click **Open Full Disk Access** on the card, turn on Pare in the list, then reopen it.
If Pare is not in the list, click **+** and choose `/Applications/Pare.app`.

**macOS 27.3 and later.** Click **Show Steps** on the card and follow them:

1. Open Privacy & Security, then Full Disk Access. **Open Privacy & Security** on the card opens the first.
2. Click +, then choose Pare in Applications.
3. Click Bypass System Protections, not Choose Folders. Click OK for each of the three warnings.
4. Click Turn On Full Disk Access, enter your password, click Modify Settings.
5. Click Quit Now, then open Pare again.

Choose Folders gives Pare only the folders you pick.

**After every update, grant it again.** An ad-hoc signature changes with each build, so macOS
treats the new version as a different app. Remove the old Pare entry (select it, click **−**), then
add the new one.

## Safety

- Only Safe items are selected for you. Review items need a tick; Advanced items are report-only.
- Every path is checked again at cleanup time. Items another process has open are skipped.
- Only rebuildable caches on a fixed list are deleted for good. Everything else goes to the Trash with
  Undo, including every app you uninstall. If your exclusion list can't be read, nothing is cleaned.
- Maintenance and Homebrew actions that run the tool's own command (for example `docker system prune`,
  `brew cleanup`) also skip the Trash; they say so before they run.
