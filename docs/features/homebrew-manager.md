# Homebrew Manager

Lists formulae and casks, upgrades, uninstalls, adopts manually installed apps into Homebrew, detaches
casks, and runs `brew cleanup`. Code: `Sources/PareCore/Homebrew/`.

## Running `brew`

- GUI apps don't have `/opt/homebrew/bin` on `PATH`, so `BrewRunner` checks `/opt/homebrew/bin/brew`
  then `/usr/local/bin/brew`. No `uname`/`sysctl` needed.
- Every call sets `HOME`, `HOMEBREW_NO_AUTO_UPDATE=1` and `HOMEBREW_NO_AUTOREMOVE=1`, so brew never removes formulae the
  preview did not show.
- stdout and stderr are read concurrently: `brew info --json=v2 --installed` exceeds the 64 KB pipe
  buffer and deadlocks a sequential read.

## Stop and quit

- Stop sends SIGINT to brew's process group, as Ctrl-C does. SIGTERM would leave its downloads and
  installers running. The task screen then reads Homebrew again and says what was done.
- Homebrew does **not** undo a stopped cask upgrade: its rollback does not run on Ctrl-C, and can fail by itself.
  The app can then be missing, with the old version left in `Caskroom/<token>/<version>.upgrading`. The Result names
  such an app and gives `brew reinstall --cask --force <token>` (`CaskRepair`); the Casks row keeps saying so until it is run.
  Stopped while Homebrew still copies the old app, the app is whole, so the Result says only that the upgrade did not finish.
  A cask that had no app before the upgrade gets no command; the Result points to Clean up.
- `HomebrewActivity` knows every running brew process. Quitting while one changes something is asked on the task's screen:
  "Homebrew is still working", `Keep Working` (Return, Esc) or `Stop and Quit`. That stops brew with SIGINT and waits up to
  20 s, with `Don't Quit` until then. Pare then quits, unless the Result has something to repair or a command to run: it stays
  open on that. If brew still runs, "Homebrew has not stopped yet" offers `Don't Quit` or `Quit Anyway`.
  Leave Homebrew can hold the only copy of the app: then "Pare can't quit yet", with no way to quit until the app is back.
  A list update or the removal of a cask record has no screen, so the same question is a notice at the bottom of the window.
  All rules: [task-screens.md](../architecture/task-screens.md#quitting-during-a-task).

## Refresh

Refresh runs `brew update` (3-minute limit, can be stopped), then reloads. Opening the screen never does. It does not start
while another brew command changes something ("Homebrew is busy."), and other work waits until it has ended.
When the update fails, the old list stays and a banner gives its date (`BrewCatalogUpdater`).

## Inventory and outdated

- One `brew info --json=v2 --installed` call. Formulae default to user-requested only
  (`installed_on_request`), with a toggle for dependencies.
- Outdated uses `brew outdated --json=v2 --greedy`. That output has no `auto_updates`, so the flag comes
  from the inventory call. A cask missing there counts as self-updating. Pinned packages are never offered.

## Upgrade policy

- **Upgrade All names every package it upgrades** (`brew upgrade --formula a b`, `brew upgrade --cask c`),
  so the count, the commands and the report are one set. Plain `brew upgrade` also takes some self-updating casks.
- Upgrading a formula also upgrades outdated formulae related to it. The Review says so before, the Result names them after.
- Self-updating casks are listed apart, badged "auto", with their own "Upgrade These".
- brew exits 0 even when it upgraded nothing, so the result comes from reading Homebrew again (`BrewBatchReport`).
  A cask also needs its apps on disk and no new upgrade leftovers, because Homebrew calls a missing app "not outdated".
  Its app must also be a new file (`CaskAppsOnDisk`); when it is the old one, the report says "Homebrew has no newer version of … yet."
- **Update in the Apps tab** goes the same way for an app Homebrew installed. It finds the cask by the app's path and asks
  `brew outdated` first, because an app's own feed can be ahead of Homebrew. With nothing newer it runs nothing, says so with the date
  of Homebrew's list, and the row keeps its update. Otherwise it opens the same Review and report as this tab, over Apps.
- **A cask with a `pkg` is never run by Pare.** Homebrew runs `installer` with sudo for it, Pare never asks for a password, and an
  upgrade that fails halfway rolls back. `BrewOutdatedPackage.needsPassword` is set only when `brew info` lists a `pkg` for exactly
  the version `brew outdated` offers. Other artifacts that may use sudo (`installer` scripts, `uninstall` steps) are not
  certain, so those run.
- Uninstall never passes `--zap`. Its Review says it skips the Trash and can't be undone, and warns when it may quit open apps.

## Review before mutations

Every mutating action, single row or bulk, here or from Apps, is reviewed first: operation, packages, command,
and a warning that Homebrew may quit open apps. Each asks on the task screen (below): an upgrade on the update screen,
the others on Homebrew's own. When a cask needs a password, the Review (known before) or the Result (known from the log) offers the
command for Terminal, naming only the packages that need it. Selection survives filtering and clears only when the inventory refreshes.

## Uninstall Review

Uninstalling casks or formulae, and removing a record only, replace the Homebrew page with a Review
([`task-screens.md`](../architecture/task-screens.md)), and the run stays on that screen (next section). Words:
`BrewUninstallReviewText`, pure. Views: `BrewTaskScreen`, `BrewUninstallReview`.

- One cask shows its groups; several are rows that open; formulae are a plain list. The exact commands are always visible
  (`BrewCommandBlock`), and they are the commands that run.
- **Removed for good by Homebrew** names only what Pare knows: the app with its path; "Its background items" only when the cask's
  steps name a login item or launch items; the leftovers of an unfinished upgrade; "Homebrew's record" for an app that is gone.
- **Stays on this Mac** ("Its data in your Library") is shown only for `BrewCask.deletesOnlyApps`: the receipt showed that apps
  are all the cask deletes. Otherwise the removed group ends with "Anything else its uninstall steps name. Pare can't list that.",
  and a cask without an app says only "What the cask installed".
- Record only (`removesOnlyRecord` for every cask): title "Remove X from Homebrew", one group "Homebrew's record" (with "and the
  app's login item"), button "Remove Record", no warning. In a mixed batch each row says its own truth.
- Warnings sit above the footer buttons and stay in view: "Skips the Trash. Can't be undone.", and "Homebrew may quit open
  apps. Save your work first." when a cask closes apps. The button is destructive and has no Return.
- **Open apps** (`CaskOpenApps`) are named there too: "X is open. Quit it first, or Pare skips it." when the cask has no step that
  quits it, "X is open. Homebrew quits it." when it has. Right before each command Pare looks again, at the running apps and at
  the process list: a cask whose app is open and that Homebrew would not quit gets no command ("X is open. Quit X first."), and the
  others go on. An unreadable process list holds the cask back: "Pare could not check whether X is open."
- Coming back to the tab, or to Pare, asks each cask again whether its app is on disk and open (`refreshReview`): a record removal
  whose app returned becomes an uninstall with its warning. The targets stay as agreed, and a stale list is read again
  only after the Review, because a reload clears the ticks.
- While a Review waits, another uninstall, an upgrade, an adopt, Leave Homebrew and Update in Apps do nothing and the shell
  says "Finish “…” first." with `Show`. An upgrade never publishes a `TaskStatus` from this view model.

## Progress and Result of an uninstall or an adopt

Confirm keeps the screen: Review, Progress, Result. An upgrade's run is the same
`taskRun`, drawn by the update screen (next section). A leave and `brew cleanup` each have their own state and screen (see Leave Homebrew and `brew cleanup`). State: `HomebrewManagerViewModel.taskRun` (`BrewTaskRun`), set from Confirm until Done.
Words and rows: `BrewRunText`, pure, for any batch kind. Views: `BrewRunContent`, `BrewLogDisclosure`, `BrewLogView`.

- **Start.** The run waits for a task in Progress and for work without a task screen (a clean, a restore, Maintenance, another
  Homebrew operation): `taskRunWaitsFor`. A start refused at the last moment leaves the Review as it was, with "Waiting for
  “…”." in the footer; it never shows as a finished run.
- **Progress.** One row per target. The command that runs marks its targets "Working…". A command that ended is "Command
  ended. Not checked yet." (`TaskItem.State.ended`), never "done": only reading Homebrew again says that. A target Pare ran no
  command for says why at once: "Its app is installed again.", "X is open. Quit X first.", "It changed after you confirmed."
  The header says "Homebrew is working…", "Stopping…" or "Checking the result…"; the footer has Stop (`stopOperation`).
- **Show log** is closed, shows the line count, keeps the terminal colours and the 80 ms batching, and opens by itself when a
  line reports a failure or the run ends failed or with errors.
- **Result.** A run that did everything titles itself with the report's first line in the Review's words ("Uninstalled VLC",
  "Adopted 3 apps") and does not repeat that line. Every other end has a title of its own ("Completed with Errors", "Stopped",
  "Operation Failed"), with the first line of the report under it. The other lines are the first rows. Rows come from `BrewBatchReport`: done, also
  done, repair text, "App already gone. Use Clean up in Casks.", "Homebrew has no newer version yet.", the reason of a kept
  target, "Not started. You stopped the run.", else "Not uninstalled. The log says why." When Homebrew could not be read, a
  clean exit is "Homebrew reported no error. Pare could not check.", not done.
- **Homebrew did not stop in time:** title "Homebrew has not stopped yet", "It may still be working.", and every row
  "Not checked. Homebrew may still be working." Until brew ends everything else waits for "Stopping Homebrew"
  ([task-screens.md](../architecture/task-screens.md#one-task-in-progress)); the Result says so, and that quitting Pare and
  opening it again is the way out. Same after `brew cleanup`.
- Repairs and commands that need a password sit above the footer buttons with `Copy Command` (`TaskFooterModel.commands`).
- Done, Back and Esc all run `dismissOperation()`: Apps hears about the change and Homebrew is read again.
- While the run or its unread Result holds the screen, a new uninstall, upgrade, adopt, Leave Homebrew and Update in Apps
  are refused with "Finish “…” first." or "Close “…” first." and `Show`; ticks, Refresh and reloads wait; no `brew cleanup`
  Review opens.

## Upgrades on the update screen

Every upgrade is `TaskKind.appUpdates` on `UpdateTaskScreen`. `UpdateTaskModel` holds the Review and publishes the
status; the run is `HomebrewManagerViewModel.taskRun` with `kind == .upgrade`, for which that view model publishes
nothing, so one run has one owner. Words: `UpdateReviewText`, `UpdateTaskText`, then `BrewRunText` as for any batch.

- **Entry points and ticks** (`HomebrewManagerViewModel+Requests`): a row's `Upgrade` lists and ticks that package;
  `Upgrade All` ticks what it counts and lists the casks that update themselves under "Update themselves", unticked,
  with "Not included" until one is ticked; `Upgrade These` and `Upgrade Selected` list and tick exactly their packages.
  Pinned packages are never listed. `Update` in Apps opens the same screen over Apps with its one cask and the app's path.
- **Commands** come from the ticks through `UpdatePlan.brewSteps`, shown under `Commands (N)` and run as shown.
  `Upgrade All` and `Upgrade These` name every ticked package in one command per kind; a row, `Upgrade Selected` and
  Apps run one command per package, as before. One ticked package is always named alone (`brew upgrade wget`).
- **Needs your password.** Casks with `needsPassword` are listed apart, also when they update themselves. Their ticks start as anywhere
  else and only decide what the one Terminal command under them names (`Copy Command`). They are in no command Pare runs:
  `UpdatePlan.brewSteps` leaves them out and `startUpgrade` refuses them. Upgrade All still counts them. With nothing else to run there
  is no `Upgrade` button, only `Done`. The run carries the ticked ones as `BrewTaskRun.held`: "Not run by Pare." in Progress, then
  "Run the command below in Terminal." on the Result.
- **Review.** Tick, name, `installed → new` (not apricot), formula or cask, "Open" beside a cask whose app runs
  (`openCasks`, from the running apps, no disk read). "Homebrew may also upgrade related packages." with a ticked formula;
  "Homebrew may quit open apps. Save your work first." above the buttons with a ticked cask. `Upgrade N` is off with
  nothing ticked, is not destructive and keeps Return.
- **The list under a waiting Review.** Coming back to the page or to Pare (`refreshReview`), and Confirm itself, check
  the rows against `outdated`: a package that is gone or pinned leaves the Review, and a Confirm that found a change
  starts nothing. `startUpgrade` refuses any target the list does not offer.
- **Progress.** `BrewLogProgress.activeTarget` reads `==> Upgrading <name>` and tells which row of a command spins
  ("Upgrading"); the one before it says "Homebrew moved on. Not checked yet.", the ones after it "Waiting". It is a
  hint: a row is "Upgraded" only from the report.
- **Result.** As for any batch, with "Also upgraded", "Homebrew has no newer version yet.", repairs and password commands
  with `Copy Command`. A failed row says why only when brew's output names the package (`BrewFailureLog`): "Needs your password. Run the
  command below in Terminal." for `Error: <token>: Failure while executing; … sudo …` with sudo's complaint under it, "Could not
  download. Check your connection, then try again." for `Error: <token>: Download failed …`. A wrong checksum, a full disk, a stopped
  download and everything else keep "Not upgraded. The log says why." The reason never decides whether a row is done. The Terminal
  command names only the password rows and the held casks. `Try Again (N)` counts the failures a new try can change
  (`BrewRunText.retryTargets`): not a cask to repair, not one without a newer version, not one that needs a password, and none when Homebrew could not be read.
  It closes the Result and opens a new Review; nothing runs before the user confirms again. Casks that need the password come along in
  their own group.
- **One engine.** The update Review, its run and its unread Result refuse uninstall, adopt, leave, `brew cleanup`,
  Refresh, reloads and ticks (`shownTask`, `listIsHeld`), and every Homebrew task refuses an upgrade, with "Finish “…”
  first." or "Close “…” first." and `Show`, which leads to the page that holds the task.

## Last Used

Casks show `kMDItemLastUsedDate` of the matched app: "—" when unknown, "Orphaned" when no app is
matched. Formulae have no Last Used on purpose: Homebrew keeps no reliable execution history, and Pare
does not guess from shell history or file dates.

## Adopt

`MigrationAdvisor` reads `https://formulae.brew.sh/api/cask.json` (24-hour disk cache), and `AdoptableCasks`
picks the one cask that installs an app to that exact path. Bundle IDs only narrow those casks: others list
an app's ID just to quit it. Variants (`@beta`, `@esr`), App Store apps, casks that install more than apps,
and apps two casks fit are not offered.

Adopting needs Homebrew 7.0.13 (`BrewVersion`): before it, an install that failed after the app step, for example on a
command link, deleted the adopted app for good. With an older or unreadable version the Review says "Update Homebrew first."

Before the Review can run, `AdoptChecker` asks the local Homebrew (`brew info`, no download) for the version
and shows one line per app. Adopting runs `brew install --cask --adopt <token>`. For a self-updating cask
Homebrew does not compare versions, so a later upgrade may replace the app; for others it refuses a different version. When such a cask names no bundle ID
of the app's maker, the Review says "Matched by name only."

### Adopt Review

Adopt replaces the Homebrew page with a Review, and the run stays on that screen (section above). Words:
`BrewAdoptReviewText`, pure. View: `BrewAdoptReview`. Check: `HomebrewManagerViewModel+Adopt.swift`.

- Two groups. **Homebrew takes over**: every app whose verdict can adopt. **Stays as it is**: "Skipped. Homebrew can't confirm
  this app." and "Update Homebrew first." Each row is the app, its cask and the verdict's line. A line that says Homebrew may
  replace or refuse the app, or is too old, is a warning on its own row; rows never fold.
- The title counts what Homebrew takes over ("Adopt 3 apps", "Adopt Tidepool"), or everything asked for while nothing is known.
- Until the first answer every row has a spinner under "Homebrew takes over", the footer says "Checking with Homebrew…", the
  button is off and no command is shown: the command block lists only what will run.
- Nothing adoptable: "Nothing here can be adopted.", button off, no command block.
- `Adopt Apps` is not destructive and keeps Return. It also waits for a task in Progress and for work without a task screen.
- **Asking again.** `refreshReview()` runs `AdoptChecker` once more at two moments only: when the user comes back to the
  Homebrew destination (`TaskCenter.didReturn`), and when Pare becomes the active app while the Review is on screen. An
  answer never starts a check. The check that still runs is cancelled first and its answer is dropped: a cancelled check
  answers "Update Homebrew first." for every app. Meanwhile the last answer stays on screen, each row has its spinner and
  the button is off. Cancel, Back and Esc cancel the check.
- Right before each command `changedCandidate` asks once more; an app whose verdict changed gets no command and its row
  says "It changed after you confirmed."

## Leave Homebrew

The inverse of adopt: stop Homebrew managing a cask but keep the app, so a terminal
`brew upgrade --greedy` can't replace it. `CaskLeaveHomebrew` refuses while the app runs, or
with "Quit the app if it is running" quits it first (see below), stages the `.app` aside, runs `brew uninstall --cask` (never `--zap`)
and puts the app back. `brew uninstall` also follows the cask's own steps: it can quit apps by
bundle ID and remove launch agents or login items, and the Review says so for such a cask. It deletes for good whatever was not staged, so it refuses unless apps are
all the cask installed (`BrewCaskApps`), every one is found at the path Homebrew reports, and the install receipt
(`INSTALL_RECEIPT.json`, which `brew uninstall` follows) names the same apps and deletes nothing else; the button is
hidden otherwise. "Orphaned" needs the same receipt match, and Clean up looks for the app once more right before it runs.
`BrewCask.removesOnlyRecord` alone decides whether only the record goes, for the Homebrew Review and for Apps
(`CaskRecordCleaner`): a cask that deletes launch items or sends a signal does more. A login item may go with the record; both places say so. `brew uninstall` also quits by
bundle ID, wherever that app is, so both refuse with "Quit X first." while a match runs, checked right before the command.
Leave Homebrew does the same for a cask that sends signals; the app has not moved by then, so only the staged copy goes.
While any changing brew command runs, Restore and Undo refuse `.app` items ("Homebrew is busy."), because `brew uninstall`
would delete an app that came back.
Apps are staged in `~/Library/Application Support/Pare/leaving`,
and a copy that can't be put back stays there. While one is there, each start names it in a notice with Show in Finder
(`StrandedAppNotice`); Pare never moves or deletes it by itself. Per cask only, never bulk.

**Second look.** After the copy and right before `brew uninstall`, `refusalBeforeUninstall` asks the process list
(`RunningExecutablesProviding`, which can say "unknown") whether anything runs from the apps being left: every cask, by path,
whole components. A hit names the program, which can be a helper: "Still running from the app: X. Quit it and try again. Nothing was
changed."; an unreadable list says "Pare could not check whether X is open. Nothing was changed." Nothing has moved then, so only the copies go.

**The record is read again.** The list can be old: a cask upgraded in Terminal meanwhile would lose an app Pare never staged. So
right before staging, `confirmRecord` asks Homebrew for the cask again (`CaskRecordReader`, the same read as `CaskRecordCleaner`)
and refuses when it can't be read, can no longer leave, or its version, app names or app paths differ from the list. The install
receipt is read before that and again as the last look before `brew uninstall`: every install writes a new one, so any
difference stops the leave: "Homebrew changed X after Pare listed it. Pare left everything as it is. Close this and try again."

### Leave on the task screen

`TaskKind.leaveHomebrew`, a task of the Homebrew flow. State: `HomebrewManagerViewModel.leaving` (`BrewLeaveTask`), from the
click on the row until Done. Words: `BrewLeaveText`, pure. View: `BrewLeaveScreen`.

- **Review.** Title "Leave Homebrew: <token>", "The app stays · Homebrew stops upgrading it", then "Keeps the app and its
  data.", "Homebrew stops upgrading it.", the cask's own steps when it has any ("Homebrew may quit open apps, and removes
  background items."), and the tick "Quit the app if it is running", off each time. The primary is not red and never has
  Return (`TaskAction.needsClick`): with the box ticked it quits an app.
- **Start.** Waits like an uninstall (`taskRunWaitsFor`); a refused start leaves the Review with "Waiting for “…”.".
- **Progress.** The log, open, and Stop. The force-quit question is an `InlineQuestionCard`: "X didn't quit", "Force quit it?
  Unsaved changes will be lost.", `Cancel` first with Esc and Return, `Force Quit` by click only. Each card answers the
  question it was drawn for (`answerForceQuit(_:to:)`), and only the first answer counts. Stop, and Stop and Quit, answer
  Cancel; Keep Working on the quit question leaves it open. Another page does not answer: the leave waits, and the sidebar shows "needs your answer".
- **Result.** "<token> left Homebrew" with "The app stays."; "Stopped" with "The app stays installed." or "X is still open.
  Nothing was changed."; "Operation Failed" with the whole reason in the content, never cut.
- **A copy Pare still holds.** The staging folder is read before and after the run. A new app in it is named above the buttons,
  "Pare still has a copy of X.app.", with `Show in Finder`, after every kind of end, and the content says what to do with it.
  It is set before the Result shows.
- While the Review, the run or its unread Result holds the screen, the refusals of an uninstall apply in both directions, and
  no leave opens while an upgrade is reviewed, runs or shows its Result.

**Quitting the app** (`CaskLeaveHomebrew+Quit.swift`) ends before anything is staged. `BundleProcessQuitter` (`OpenAppQuitting`)
asks the open app itself, not its background helpers, with a normal Quit and never SIGTERM, and waits up to 10 s. If the app is
still open, for example at "Save changes?", a card on the task screen asks to force quit it; Cancel is the default.
Only a process that was asked, has the same pid and start time and still runs from that bundle is forced. An app opened again
since, or one that survives, stops the leave with "X is still open. Nothing was changed.", and one Pare may not quit (started from
Terminal, or Paseo) with "Quit X first." Stop, or quitting Pare, ends the wait and counts as Cancel.

## `brew cleanup`

`BrewCleanup` previews with `brew cleanup -n` and runs only after confirmation. Before running it
re-runs the preview and refuses when nothing is left, or when it lists a path the user did not see. Never `--prune=all`, never sudo. It deletes
directly, not through the Trash, and has no Undo: Homebrew owns those files, and moving kegs behind
its back would leave stale links.

"Old Versions & Downloads" is a task of the Homebrew flow (`TaskKind.brewCleanup`). State:
`HomebrewManagerViewModel.cleanup` (`BrewCleanupTask`), from the click until Done. Words: `BrewCleanupText`, pure.
Screen: `BrewCleanupScreen`.

- **Review.** "Asking Homebrew what it would remove…", then every path with its size and "Total: about X". Paths wrap
  and are never cut. "Homebrew has nothing to clean up." and "Could not preview Homebrew cleanup: …" have no button but
  Cancel. Cancel, Back and Esc stop a preview that still runs (the task is cancelled, which ends `brew cleanup -n`) and
  read nothing again.
- **Second look.** `Clean Up with Homebrew` never has Return. It turns the footer into "Deletes 6 items (~X). Not via
  the Trash." with `Cancel` and `Clean Up` (`TaskFooterModel.confirm`, drawn by `InlineConfirm`). Esc and Return cancel;
  `Clean Up` needs a click. `confirmCleanup` does nothing unless the question is open over a list on screen.
- **What the run may delete.** `BrewCleanupAction.run(confirming:)` gets the list on screen and asks Homebrew for it again.
  A path that was not on screen stops the run before it deletes anything: the Review comes back with the new list and "The list
  changed after you confirmed. Nothing was deleted. Look at it again." Fewer items are fine, and an empty list ends the task.
  Coming back to the Review from another page also asks again (`refreshReview`): the question closes and the button is gone
  until the new list is there.
- **Start.** Waits for a task in Progress and for work without a task screen (`taskRunWaitsFor`); the Review then stays,
  with "Waiting for “…”." Progress is published in the same step as the click, so nothing starts in between.
- **Progress.** The log, open, and `Stop`. Stop cancels the run, which sends brew SIGINT; Pare waits up to 15 s for brew
  to exit. The button switches off and the header says "Stopping…".
- **Result.** "Homebrew cleanup finished" with "About X freed."; "Stopped" with "What Homebrew already removed is gone;
  the rest is untouched."; "Operation Failed" with "Homebrew cleanup failed: …" in full, which covers the 600 s limit;
  "Homebrew has not stopped yet" with "It may still be working."; or "Homebrew has nothing to clean up." when the second
  list was empty. The log stays one click away. Done reads Homebrew again (`load()`).
- **One owner.** While the Review, the run or its unread Result holds the screen, an uninstall, an upgrade, an adopt,
  Leave Homebrew, a second cleanup and Update in Apps are refused with "Finish “…” first." or "Close “…” first." and
  `Show`; ticks, Refresh and reloads wait. No cleanup Review opens while another Homebrew task or an upgrade
  holds the screen, or the list updates.
- **Quitting** during the run is asked on this screen, as for a batch.
