# App Manager

Lists installed apps with size, install date and last use; uninstalls with leftovers; checks for
updates. Code: `Sources/PareCore/AppManager/`, `StaleAppVersionRule`.

## Discovery and metadata

- `/Applications`, `/System/Applications` and `~/Applications` are walked three levels deep (`AppFolderWalk`: Setapp, Adobe),
  never into a bundle or a linked folder, plus an `NSMetadataQuery` for app bundles elsewhere. A link is hidden when its target is listed.
- A name without a visible character falls back to the next one, then the file name (`AppDisplayName`).
- Size uses `totalFileAllocatedSizeKey` over the whole bundle (`kMDItemFSSize` is single-file only).
- Last used is `kMDItemLastUsedDate`; missing shows "—". MAS apps have `Contents/_MASReceipt/receipt`.
- Apps under `/System/` are SIP-protected (`ScanPolicy.isSystemApp`): hidden until "Show system apps", never removable.

## Uninstall leftovers

Everything goes to the Trash. Leftovers are keyed by bundle ID, on dot boundaries (`ScanPolicy+AppLeftovers.swift`); matches
by name or updater suffix are weaker, so they are listed with a reason and never preselected:

| Location | Pattern |
|---|---|
| `~/Library/Application Support`, `Caches`, `Containers`, `WebKit`, `HTTPStorages`, `Application Scripts` | `{bundleID}/` |
| `~/Library/Preferences` | `{bundleID}.plist`, `{bundleID}.*.plist` |
| `~/Library/Logs` | `{bundleID}/` |
| `~/Library/Cookies` | `{bundleID}.binarycookies` |
| `~/Library/Saved Application State` | `{bundleID}.savedState/` |
| `~/Library/LaunchAgents`, `/Library/LaunchAgents`, `/Library/LaunchDaemons` | `*{bundleID}*.plist` |
| `/Library/PrivilegedHelperTools` | `{bundleID}`, `{bundleID}.*` or named in the app's `SMPrivilegedExecutables`: shown only |
| `~/Library/Group Containers` | `*.{bundleID}/`, listed separately, never preselected |
| `~/Library/Application Support`, `Caches`, `Logs` | `{app name}/`, exact spelling, never preselected |
| `~/Library/Caches` | `{bundleID}.ShipIt/`, `{app name}-updater/`, never preselected |
| `~/Library` folders in `KnownOwners+Apps.swift` | known apps only (e.g. `Application Support/Google/Chrome`): shown only, with Show in Finder, unless already listed by name |
| `/Library/Application Support`, `Caches`, `Preferences` | `{bundleID}`, `{bundleID}.plist`: shown only, Pare never asks for admin rights |

A name counts only when it is not generic, not from a shared suite (`ScanPolicy.appSuiteVendors`), not a macOS
folder, and no other installed app has it as its name, as the first words of its name or in its bundle ID. Other apps come from the app folders plus
Spotlight (`SystemAppIdentities`); when either can't answer, nothing is matched by name. `uninstall` repeats the
check for every name match.

Group Containers are shared across an app suite (`ScanPolicy.isGroupContainer`), so they get a
"Shared Data" warning: remove only when uninstalling every related app.

### What is offered, shown only, or left out

- Exact names can be preselected. `<id>.*` names never are, and they are left out when a longer installed bundle ID claims
  them (Chrome and Chrome Canary).
- IDs with fewer than three parts, and `com.apple.*` outside `/System`, match exact names only (`allowsDerivedLeftovers`).
- While another installed copy has the same bundle ID (`AppUninstaller.otherCopies`), every leftover is shown only and only
  the app itself moves.
- Symlinks are never offered.
- Shown only: excluded paths, `/Library/LaunchAgents` and `/Library/LaunchDaemons`, and anything that is or holds a
  never-clean location or Docker's VM disk. Containers, Group Containers and Application Support folders are also searched
  for VM bundles (`ScanPolicy.scanForVMBundle`, 20k entries); one too large or unreadable to finish is shown only, with that
  reason.

### Checks at uninstall

All of the above is checked again right before the move.

- The whole uninstall is refused when the app runs, anything inside the bundle is open, the exclusion list can't be read,
  there is no open-file listing, or the undo record can't be written first.
- A leftover with anything open at or under it is skipped; the rest still go.
- User launch agents are unloaded from `gui/<uid>` first (`LaunchctlAgentUnloader`, 5 s). If that fails, the plist stays. The
  open-file listing is taken again once after an unload.
- The `CleanupTransaction` is written before the first move and after each one (`UninstallHistory`). A failed save shows
  "Undo could not be fully saved".

## Uninstall choices

One task screen handles one or several apps (`UninstallBatch`, `UninstallBatchRunner`, `UninstallTaskScreen`; frame:
[`task-screens.md`](../architecture/task-screens.md)). It replaces the Apps page: Review, Progress, Result. The user can go
to another page at any time; the task waits or runs on, and the sidebar marks Apps.

- **Keep data** (default) ticks caches, logs and saved state.
- **Remove found data** also ticks Application Support, Containers, Preferences, WebKit, HTTP storage, Cookies
  and Application Scripts. HTTP storage counts as data because it can hold sign-in cookies.
- Group Containers, launch agents and names that only start with the bundle ID always need their own
  tick. Report-only items can't be ticked.
- Ticking a leftover by hand turns the choice into "Custom"; "All apps" resets every app.
- **Groups** (`UninstallGroups`, pure). An opened app shows its files by what happens to them, not as one list of paths.
  Every leftover is in exactly one group:

  | Section | Group | Members | Tick |
  |---|---|---|---|
  | Goes to the Trash | The app | the bundle; absent when it is gone or can't move | fixed on |
  | | Caches, logs, window state | what Keep data ticks | by choice |
  | | Settings and data | what only Remove found data ticks | by choice |
  | Your choice | Background helper | user launch agents | own tick |
  | | Shared with related apps | Group Containers | each path its own tick |
  | | Might belong to another app | derived names, name matches | each path its own tick |
  | Stays on this Mac | System files | launch daemons, system launch agents, privileged helpers ([guide](#system-files)) | none |
  | | one group per other reason | exclusion list, VM disks, another copy, known data folders, … | none |

  - A group tick is on, off or "some". It calls `settingLeftover` for each member (`settingGroup`), so the ticked paths
    and the "Custom" rule are those of path ticks. Report-only paths are never in a group that can be ticked.
  - **Shared with related apps** and **Might belong to another app** have no group tick (`needsPathTicks`): a path is ticked
    only where it is shown, with its reason and never cut. `setGroup` ignores these two kinds. The group's line reads
    "2 of 14 ticked" and "3 MB of 16 MB". Up to 5 paths open by themselves, once per task; more wait behind "Choose…".
    A long list draws 100 paths and "Show N more"; a ticked path further down is always drawn (`UninstallPathLists`).
  - A group row says what its members warn about without being opened: "Can hold sign-ins.", "May run a helper you still
    use", "Matched by app name only", and why a path stays. "Show paths" opens the path lines in place.
  - Another installed copy: a line names it, and every leftover is under Stays.
  - A closed row of several apps reads "App + 3 items". One app starts opened.
  - What is open (`uninstallOpenKeys`) lives in the view model: a tab switch keeps it, the end of the task drops it.
- **The Apps list.** A clean, its Undo and a restore from History mark it stale; it is read again when the tab opens.
  Uninstall, Quit and Continue and Undo drop a list scan that is still running, and none starts while files move: a scan lists the apps first and then measures them for up to a minute, so its answer would bring a removed app back.
  The list is read again right after an Undo and otherwise when the task closes (`dropOlderScan`, `needsReload`).
- Apps are uninstalled one after another, each with its own checks and History record. A refused app
  never stops the rest.
- Two copies of one app in a batch: both bundles go, their shared data stays.
- The Result is always shown, also after one clean uninstall. It says "N items kept" and lists every leftover that stayed,
  ticked or not, in the groups of the Review (`keptGroups`), each with its reason and Show in Finder; a path the Review
  never listed is under "Other". One app's row starts opened; a row with nothing kept has no chevron. "Try Again" checks
  leftovers again and keeps the ticks.
- Coming back to a Review from another page reads every bundle and its leftovers again (`refreshReview`); ticks made by hand
  stay, and Uninstall waits for the new check. Nothing is re-read while a run is on.
- `AppManagerViewModel` has no state of its own for the task: `UninstallTaskText.status` derives the `TaskStatus` from
  `uninstallBatch`, `uninstallState`, `uninstallOutcomes` and `uninstallRecords`. Quit and Continue, a leftover pass and an
  Undo are Progress too.
- **Progress** lists every app with its state (`UninstallRowState`, pure): waiting, moving, or its outcome (done, kept,
  failed). Several apps get a bar by finished apps; one app gets a bar without an amount.
- **Stop.** `UninstallBatchRunner.run` asks `shouldContinue` before each app and nowhere else: the app that is moving
  always finishes, with its record, its launch agents and its checks as in any run. After the click the button is off and
  the footer reads "Stopping. Finishes the app it is on." The apps that were not started read "Stopped before this app.
  Nothing was removed." and Try Again takes them. A run of one app has no Stop, and neither has Quit and Continue or the
  last app of a run: there is nothing to stop before.
- **Undo** in the Result (`undoUninstall`) puts back every History record of this task, newest first, also those written by
  Try Again and Quit and Continue. It calls `HistoryViewModel.restoreForTask`, which ends in the same `CleanupEngine.restore`
  as History's buttons: nothing is overwritten or merged, and History shows the same marks.
  - It is Progress: the sidebar marks Apps, every other task waits, the task can't be left, and a quit is asked about
    as during the uninstall.
  - It waits, with the reason in the footer, while another task or work without a task screen runs, while Homebrew is
    busy, and while this task removes a Homebrew record. Checked again at the click.
  - After it the title reads "Put back 41 items" or "Put back 38 of 41". Each app's row says what came back; what stayed
    is listed under it with the restore's reason, three lines at most, then "N more in History." A second Undo asks only
    for what can still work (a new copy in the way, an unreadable Trash, a disk that was away). What left the Trash is
    not asked for again.
  - A record that History restored meanwhile is left alone: the title reads "Already put back" and "It was restored before. Undo
    changed nothing." When only a part was back, the rest is put back and the header adds "N items were back already."
  - A record that can't be read counts as not put back and says "Try History". An app whose undo record was not fully
    saved keeps "Undo could not be fully saved. See History."
  - **What does not come back:** a launch agent that was unloaded is not loaded again; its file is back and the header
    says "Background items start again at your next login." A removed Homebrew record stays removed, and its line "If
    you restore the app, Homebrew won't update it." stays on the row. An item emptied from the Trash is gone.
  - The apps that are back are listed at once, so the next check protects their data; then the Apps list is read again
    and the Homebrew tab is told. Try Again after an Undo starts a Review without the apps that are back; what an Undo
    left in the Trash stays restorable in History.
- **One at a time.** Uninstall, Quit and Continue and Remove From Homebrew wait while a clean, an Undo, a History restore, a
  Maintenance action or a Homebrew operation runs: the button is off and the footer reads `Waiting for “Cleaning”.` While an
  uninstall runs, those wait in the same way. Checked again at the moment of confirming (`busyCheck`).
- **Quit.** ⌘Q or a logout during the run is cancelled; the window goes to Apps and asks: "Pare is still moving files",
  `Keep Working` or `Quit When Done`. The second quits after a Result that leaves nothing to do; with kept items, system files
  still there or running, or a Homebrew record not yet gone (or still being asked about), Pare stays open and says so
  ([task-screens.md](../architecture/task-screens.md#quitting-during-a-task)). Closing the window does not stop the run; a new window shows it.

### Ways out of a refusal

- **Needs an administrator** (`AppBundleState`): the bundle or its folder isn't writable. Pare never asks for a password; the user moves
  the app in Finder. When Pare becomes active again and the app is gone, `cleanLeftovers(ofRemoved:)` runs the same leftover
  checks, with the names read when the app was listed. A missing disk or linked folder is not "gone", and a copy found elsewhere keeps the data.
  When the list of installed apps can't be read (Spotlight off or still indexing), nothing moves.
- **Quit and Continue** (`BundleProcessQuitter`): asks only the app's own processes in that bundle, the app first, then what it left.
  `BundleProcessOwner` climbs the parents of each one up to launchd; a program that something else started, for example a `python3` job
  in Terminal that runs from Xcode.app, gets no signal, the app is not asked to quit either, and the app's row names it.
  Each one is re-checked right before the signal, never forced, and the whole uninstall is checked again after it.
- **Suite folders**: only the app moves. A folder left empty stays, because Undo puts the app back there; the result names it.

### System files

Files in `/Library/LaunchDaemons`, `/Library/LaunchAgents` and `/Library/PrivilegedHelperTools` are root-owned. Pare shows
them and never moves them, asks for no password and writes nothing in `/Library`. The task guides the user instead
(`SystemFilesSection`, `SystemFilesGuide`). None of this changes what the uninstall takes, delays the Uninstall button or
counts in `isClean`.

- **Whose file it is** (`SystemItemAdvisor`, read-only). Shared is checked first, and any doubt is unsure:

  | Class | Evidence | Shown as |
  |---|---|---|
  | shared | another installed copy has the same bundle ID; `AssociatedBundleIdentifiers` names another installed app; the program is inside another installed app; another installed app declares the helper in `SMPrivilegedExecutables` | "Also used by Lumen Notes. Leave it." |
  | owned | the program exists and is a plain file, and: the file is exactly `<bundleID>.plist`, or the program is inside this app, or `AssociatedBundleIdentifiers` names only this app, or the label is in this app's `SMPrivilegedExecutables` and the file is `<label>.plist`. A helper tool: named in this app's `SMPrivilegedExecutables` | no note |
  | unsure | everything else: a `<bundleID>.*` name alone, a plist that can't be read, a link, a missing program, a program behind a linked folder, an associated ID of an app that is not installed, a label that is not one word | "Might belong to another app. Check before you remove it." |

  - Nothing follows a link (`SystemItemReader`: `lstat`, `O_NOFOLLOW`, files up to 1 MB).
  - The classes are read once, when the leftover check of the Review ends, while the app is still there. They are never
    read again after the app moved: its `Info.plist` and programs are in the Trash then.
- **Running now** (`SystemItemRunCheck`): `launchctl print system/<label>`, or `gui/<uid>/<label>` for a system LaunchAgent.
  A row says "Running now" only when the answer names this file (`path`, or `program` for a helper) and has
  `state = running` or a `pid`. Loaded is not running, and no answer claims nothing. 2 s per call, 8 calls per check.
- **The vendor's uninstaller** (`VendorUninstallerFinder`): an `.app` that is a real folder with an `Info.plist`, whose name
  has `Uninstall` or `Uninstaller` as a whole word.
  - Inside the app: `Contents/Resources`, `Helpers`, `SharedSupport`, `Library`, three levels, 2,000 entries.
  - Beside the app, only when nothing was found inside: the app's own folder when that is a folder inside an applications
    folder, and `Utilities` of each applications folder. The candidate's bundle ID must share the first two components
    with the app's; both need three or more, and a generic pair (`com.apple`, `com.github`, `com.example`, …) never matches.
    Its name must share a word with the app's name, so an uninstaller for another product or a whole suite is not offered.
  - Two candidates, or a search cut off at the cap, give no button. Never a `.pkg`, a script or a link.
  - Pare opens it only on the click, after reading it again: a candidate that changed since it was shown is not opened.
- **Review**: the row says "Has system files Pare can't move." and, when an uninstaller was found, names it and offers
  `Open Uninstaller`: it has to run while the app is still there. The files stay listed under "System files".
- **Result** (also a Review of an app that is already gone): the files with what they are ("Starts with the Mac", "Starts
  when you log in", "Helper with administrator rights"), then the steps that apply, numbered when there are several:
  the uninstaller, `Show in Finder`, "Restart the Mac. The helper keeps running until then." The uninstaller is looked for
  again, so one that went to the Trash inside the app is not offered.
  - `Show in Finder` selects the owned files that are still there, one selection per folder
    (`SystemFilesGuide.finderSelections`). Shared and unsure files are never in it. An unsure row has its own Finder
    button to look at the file; a shared row has none.
  - "Only want it to stop? Turn it off in Login Items & Extensions." opens System Settings.
  - "Not in Pare's Undo. Use Put Back in the Trash."
  - The kept list leaves these files out; the guide lists them.
- **Re-check**: when Pare becomes active and when a run ends, each file is looked at again and launchd asked again
  (`recheckSystemFiles`). A file that is certainly absent reads "Gone"; when every owned file is gone the title reads
  "SYSTEM FILES REMOVED". The restart line shows only while a job of an owned file was reported running. Nothing is read
  per render.
- **Nothing to press** in Progress, during an Undo, and for an app an Undo put back: the row keeps the warning only.
- Not built: a Homebrew cask whose receipt has uninstall steps is not pointed to the Homebrew tab from here.

### Homebrew

After a removal, "Remove From Homebrew" runs `brew uninstall --cask` (`CaskRecordCleaner`) only when the install receipt proves the
cask had nothing but apps, all of them gone, and no launch items to delete. The list and the disk are read again right before it.
Otherwise the line points to the Homebrew tab. An app an Undo put back is not asked about, now or after a later run. An app restored
later works, but Homebrew no longer updates it.

The screen stays a Result while the record goes, so Done can close it. A removal that fails after that is said by a shell notice;
with the Result open the row says it. It counts as Homebrew at work: Uninstall, like everything else, waits with
"Waiting for “Removing Homebrew's record”."

Homebrew-managed apps are detected from the caskroom receipt (`HomebrewCaskroom`).

## Stale app versions — `StaleAppVersionRule`

Groups bundles in `/Applications` and `~/Applications` by `CFBundleIdentifier` and reports every copy whose build number is
below the newest. A copy is `.safe` when `ScanPolicy.oldAppCopyRefusal` has no objection; otherwise it is `.advanced`, so it is
never counted or tickable, and says why it is kept. The predicate needs all of:

- A real bundle, no symlink, not Apple's: keeping an older Xcode next to a new one is often intentional.
- `CFBundleVersion` and `CFBundleShortVersionString` both plain numbers and both lower than those of another real copy.
- That copy is proven to work here (`NewerAppCopyCheck`; unknown = no): every minimum macOS it names is met, an arm64 or
  x86_64 slice runs on this CPU (Intel on Apple silicon only with Rosetta installed), `codesign --verify --deep --strict`
  passes within 30 s, and a downloaded copy has the user's approval to open.
- That copy is not a beta by name, unless the old one is too (`isPreviewAppName`).
- Nothing runs from the old copy, and no command link or launch agent leads into it.

`CleanupEngine` sends every `.app` in those two folders through the same predicate, whatever its label, always to the Trash.

## Update checks — `OutdatedChecker`

Sparkle (`SUFeedURL` appcast) and Mac App Store (iTunes lookup, batches of 25) run in parallel with a
network timeout. The app is never launched to check. Feeds may name the version in the enclosure or in elements; a build is compared with
`CFBundleVersion`, a bare version with the short version. Items on a channel or for another macOS are skipped. A store answer counts only
when it is the Mac app (`kind: "mac-software"`, not the iPhone app with the same ID) and its minimum macOS is met. The check always ends
with "N of M apps could be checked".

A feed is read as it arrives and dropped once it passes 5 MB (`OutdatedChecker.feedByteLimit`, `CappedFeedReader`); that app then counts
as not checked. `UpdateInfo.feedURL` is the address the feed was really read from, after redirects, and `isFeedSecure` is true only when
that last address is `https`. The App Store has no feed, so both keep their defaults there. Pare adds nothing about the user or the Mac to the request.

## Update routes — `UpdatePlanner`

`Sources/PareCore/AppUpdate/`. `UpdatePlanner` turns what was already read (the apps with their update answers, and Homebrew's state) into
an `UpdatePlan`: one `UpdatePlanItem` per app, each with one `UpdateRoute`. It reads nothing and runs nothing, and Pare downloads and
installs no update itself. Apps' Update and Update All plan with it (`HomebrewManagerViewModel.planUpdates(of:)`); see the next section.

| What was read | Route | Reason on the row |
|---|---|---|
| Homebrew's cask put the app there and lists a newer version | `.homebrew(package)`: Pare runs `brew upgrade` | none |
| The store answered with a newer version | `.appStore(page)` | "From the App Store." |
| The app's own feed has a newer version | `.ownUpdater` | "It has its own updater." |
| Homebrew's app, feed is newer, Homebrew could not be read | `.ownUpdater` | "Pare couldn't ask Homebrew about this app." |
| Homebrew's app, feed is newer, Homebrew lists nothing newer | `.ownUpdater` | "Homebrew has no newer version of X yet." and the list's date when known |
| Homebrew's app, pinned | `.ownUpdater` | "X is pinned in Homebrew, so it stays as it is." |
| No newer version from the feed, the store or Homebrew | no row | |

- A cask is an app's only when it names the app's exact path (any letter case), or names no path and carries the app's name at the top of
  an Applications folder. Only apps the inventory marked as Homebrew's are asked about at all. Anything else keeps its own route.
- Homebrew's word alone is a newer version only for a cask that does not update itself: its list goes stale as soon as such an app updates.
  With the feed's word too, the cask is offered and `updatesItself` is set, so a bulk action can leave it out.
- Homebrew's Outdated list becomes the same rows through `plan(packages:apps:)`: pinned packages are left out, and a cask shows an app
  only at a path it names.
- `UpdatePlan.brewSteps(for:)` builds commands only with `BrewBulkPlanning`: one package is named alone, several become one command per kind.
  Two apps of one cask are one package.

## Update and Update All in Apps

Code: `AppManagerViewModel+Updates.swift`, `UpdateTaskModel+Handoff.swift`, `UpdateHandoff.swift`, `UpdateHandoffList.swift`. Contract of
the screen: [`task-screens.md`](../architecture/task-screens.md).

- A row's "Update" and "Update All" (beside "Updates only", for every app with an update now) open the update screen over Apps: the same
  Review with one row or many. Homebrew is read once for all of them, and only when one is Homebrew's. While it is asked the row or the
  button shows a spinner and a second click does nothing. Nothing opens by itself any more: no store page, no download page, no Finder.
- **Homebrew upgrades** have ticks, and the ticks build the commands, as in Homebrew's tab. In Update All a cask that updates itself
  starts unticked; a single row's Update ticks the app the user asked for. One app is named alone, many are one command.
- **You finish these** are the rows Pare does not run. Each has its reason and at most one button, which says only what it does:

| Route | Button | What it does | Said after |
|---|---|---|---|
| `.appStore(page)` | "Open App Store" | opens the `macappstore:` page Pare built from the store's answer, else the store's Updates page | "Opened the App Store. Update X there." |
| `.ownUpdater`, own updater, Homebrew unreadable, nothing newer in Homebrew | "Open X" | launches the bundle at the listed path, when it is still there | "Opened X. Choose Check for Updates in its menu." |
| `.ownUpdater`, pinned in Homebrew | none | the sentence only | |

- Pare presses nothing in the other app and changes none of its settings (PLAN conflict 11). An address that is not the store's is never
  opened. A bundle that is gone, or did not open, is said on the row.
- A plan with only such rows has no primary button and no commands: the rows, and `Done`.
- When Pare becomes active again, and when the screen shows again, it reads the Info.plist of these rows only (`BundleVersion.read`) and
  marks a row "Updated" when the bundle holds the offered version or a higher one (`UpdatePlanItem.isUpdated(to:)`): the build when the
  feed named a build, else the short version. Anything else leaves the row as it is.
- Progress and Result keep these rows under "Still to do", with their buttons. Try Again takes them along.
- Homebrew busy is still one sentence above the list: "Homebrew is busy. Try again in a moment." The other old sentences are now row
  reasons, from `UpdateRefusal`.
- Titles say "Update N apps" / "Update X" and the primary "Update N" over Apps; Homebrew's tab keeps "Upgrade". The Result's words are
  Homebrew's ("Upgraded X").
- After Done or Cancel the Apps list checks the bundles of the apps that had an update and reads itself again when one changed, so a
  finished app loses its badge (`reloadAfterUpdates`).
- Uninstall and update share Apps: see "One screen per page" in `task-screens.md`.
