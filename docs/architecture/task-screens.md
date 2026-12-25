# Task screens

Work that used to open a sheet replaces the content area of the destination that started it. One frame draws every such
task. This page is the contract for the slices that move a flow onto it. Code: `Sources/PareApp/Tasks/`.

## Phases and keys

| Phase | Back | Footer | Esc | Return |
|---|---|---|---|---|
| Review | cancel | extras, `Cancel`, primary | cancel | the primary, only when it is enabled and not destructive |
| Progress | none | `Stop` when the flow gives one, else "Finishes by itself." | nothing | nothing |
| Result | done | extras (`Undo`, `Try Again`), `Done` | done | done |

- The frame adds `Cancel` and `Done` itself; both call `onLeave`. A flow supplies `primary` (Review only) and `secondary`.
- `TaskFooterModel.warnings` are drawn above the buttons, wrap and never scroll away: what can't be taken back.
  `TaskFooterModel.commands` sit above them the same way: what the user has to run in Terminal, with `Copy Command`.
- `TaskItem.State.ended` is the neutral row: the work ended and nothing has checked yet what it changed.
- A destructive primary never has Return, nor one with `TaskAction.needsClick` (Leave Homebrew: not red, but it can quit an
  app). No visible button carries a shortcut: `TaskKeyPlan` decides, `TaskKeyCatcher` listens.
- An open `InlineQuestionCard` takes Esc and Return in every phase, with its safe answer. An armed `InlineConfirm` takes
  both with Cancel. The question wins over the confirm.
- Processes asks in its floating bar (`ProcessQuitBar`), with the same rule: Esc and Return are Cancel, the risky button has
  no key. A click outside the bar is Cancel too and does nothing else on the page (`OutsideClickReader`, `Tasks/Views/`).
  States and texts: [process-monitor.md](../features/process-monitor.md).
- A Review whose primary deletes for good can ask once more in the footer: `TaskFooterModel.confirm` (`TaskConfirm`). The
  primary arms it, and the button row becomes the question with `Cancel` and the deleting button, which needs a click.
  The flow holds the armed state, so a Review that changes can close the question (`brew cleanup`).
- Leaving a running task is a sidebar click. The task keeps its slot, and its screen is there on return.

## `InlineConfirm`

One sentence and one risky button, asked where the button was. It replaced every `.confirmationDialog`: the Maintenance
card (what it deletes or stops, then the exact command and Docker context), Clear History ("Pare can no longer restore
these.") and the footer of `brew cleanup`.

- The view model holds the armed state (`pendingConfirmation`, `isConfirmingClear`, `TaskConfirm.isArmed`). Its confirm does
  nothing without an open question, and asks `busyCheck` again. One question is open per page.
- Arming moves the focus to Cancel. Esc, Return, a click elsewhere on the page and leaving the page answer Cancel; no timer.
  The page adds `inlineConfirmPage(isArmed:cancel:)` for the last two; `TaskScreen` has it.
- The risky button needs a click. The second click of a double click never counts (`RepeatedClick`, shared with the quit bar).
- While a task runs (`waitingFor`) the risky button is off and the waiting line stands under the text.
- `details` wrap and are never cut; at large text the buttons move under them. Maintenance scrolls to the open question.
- Clear History's question opens under the header: `PageHeader` lays its actions out twice (`ViewThatFits`), and the question
  must exist once. A Docker question closes when the Docker context changes under it.

## One task in Progress

- Any number of tasks may wait in Review or Result. One may be in Progress, app-wide.
- Before starting work, a view model asks its `busyCheck` (`BusyCheck`, injected in `AppModelStore.connectBusyChecks`), which
  ends in `TaskCenter.busyLabel(excluding: self)`. Nil means go; a label means do nothing and show
  `TaskBusyText.waiting(for:)`: `Waiting for “Uninstalling 2 of 5”.` A model that is not a flow passes `nil`.
- The check runs at the moment of confirming, not only when the button is drawn: `confirmUninstall`, `quitAndContinue`,
  `removeHomebrewRecord`, `undoUninstall`; `UpdateTaskModel.confirm` (through `startUpgrade`); `CleanupCoordinator.confirm` and `undoLastCleanup`; History restores; `requestRun` and `confirm` of
  Maintenance and its `eject`; `requestClear` and `confirmClear` of History; `requestQuit`, `confirmQuit` and
  `confirmForceQuit` of Processes; `confirmPendingOperation`,
  `confirmLeaveHomebrew`, `startOperation` and `confirmCleanup`. Scans, measuring and list refreshes stay free.
- Pages read `\.runningTaskLabel` from the environment (`TaskCenterReader`) and switch their buttons off with `.waits(for:)`.
  The quit bar of Processes also shows the waiting line next to its warning.
- A start that is refused after Confirm leaves the Review on screen with its waiting line. It never becomes a Result.
- **Work without a task screen yet** (restore, Maintenance)
  does not stop the other pages. An uninstall, from Apps or Homebrew, waits for it: `OutsideWork.label` derives one label from
  what those view models publish, and `TaskCenter.outsideWork` mirrors it. A slice that gives one of them a task screen
  removes it there.
- Every Homebrew operation is a task in all three phases, so `OutsideWork` does not read Homebrew at all: a run counted
  there too would wait for itself. Homebrew's `busyCheck` excuses its own flow and does not read `outsideWork`; only
  the start of a task run reads it, through `outsideWorkCheck`.
- An update Review can hold only rows the user finishes (App Store, the app's own updater). It has no primary and starts no
  work, but it is still the one update task: Homebrew's requests wait for it like for any Review.
- **Two flows, one engine.** Every upgrade is `TaskKind.appUpdates`, published by `UpdateTaskModel`, which holds the
  Review; the run is `HomebrewManagerViewModel`'s batch, and that view model publishes nothing for an upgrade. Each
  side refuses while the other holds the engine: `shownTask` also reads the update Review (`updateReview`), and
  `startUpgrade` refuses while Homebrew has a task. A `BrewTaskRun` carries its `destination`, so an upgrade asked for
  in Apps covers Apps.
- One view model, two kinds of run: while `taskRun` or a started `leaving` is set (`hasTaskRun`), or `cleanup` in any
  phase, the model refuses every other Homebrew request itself, because no sheet blocks the window any more.
- The excuse is by flow, not by destination: two flows can share a destination, and excusing the destination would let both
  run. A weak `TaskCenter` that is gone must count as busy.
- `TaskCenter.running` is the task in Progress, also when it holds no slot.
- An Undo inside a Result is Progress of the same task, not a new one: the flow goes Result, Progress, Result. It restores
  through `HistoryViewModel.restoreForTask`, which skips History's own busy check because the asker holds the slot.
- **Stop** ends a run between two units of work, never inside one. A flow offers it only when there is a unit left to
  stop before, switches it off after the click and says in the footer what still finishes.
- The engine-level guards stay as the second line.

## A flow on a shared engine: the clean

`CleanTaskModel` is one flow type with two owners, both drawn by `CleanTaskScreen`: `AppModelStore.cleanTask` is the
Smart Scan clean (`TaskKind.clean`, over Smart Scan) and `AppModelStore.diskClean` the Disk Analyzer tray's
(`TaskKind.diskReview`, over the Disk Analyzer). A `CleanSource` says whose it is, how its Review is made, how it is
looked at again and whether Clean the Rest is offered. The action bar's button and the tray's Review & Clean call
`open()`; no clean has a sheet, result card or banner any more.

- The Review is a `CleanReview`, frozen by `open()`. `start()` looks again first: if a row left, the Review stays and
  shows it, and nothing starts until the next click. The engine gets `review.findings` and nothing else.
- Both flows share one `CleanupCoordinator`. Each clean that starts raises `cleanSerial` and sets `owner`,
  both before `state`. The flow keeps the serial of the clean it started and follows the coordinator only while that
  serial is the current one. Another clean takes the coordinator's Undo, so the flow's Result stays as a value and loses
  its Undo; Done then leaves the coordinator's state alone.
- `waitingFor` is what keeps the start, or the Undo of a Result, waiting: a scan, labels that have not landed, the
  other page's clean, or the coordinator's `busyCheck`. A clean of one page never shows on the other, never takes more
  than the Undo from its Result, and Done or Cancel there closes nothing here.
- Labels that land (`ScanDashboardViewModel.onActivityLabelsApplied`), a scan that lands (`state` turning `.success`) and
  paths excluded meanwhile (`applyExclusions(of:)`) refresh an open Review, as `didReturn` does. Every exclusion goes
  through `ScanDashboardViewModel.applyExclusions(of:)`, which tells the flow (`onExclusionsApplied`).
- A refresh takes out a row that is excluded, gone, size only, now `.review` when it was frozen as safe, or newly held,
  and takes each remaining row's size from the newest scan, so no total is older than the rows under it. It never adds
  a row.
- Scans under the flow: the covered page takes no clicks, so only the Disk Analyzer's "Run Smart Scan" can ask for one.
  `AppModelStore.runSmartScanFromOtherPage` refuses it with a `ShellNotice` while either flow's Review is open or its
  clean or Undo runs (`scanRefusal`). The rescan after the other page's clean is not refused; it lands under the Review
  and refreshes it.
- The model does not publish `waitingFor`: it sends `objectWillChange` when the scan or the coordinator may have changed
  it, and the screen reads `\.runningTaskLabel` for the tasks of other flows.
- Review: notes, then what a refresh left out, then one closed card per category, biggest first. An opened card draws
  `CleanTaskText.rowStep` rows and adds as many per click, so a category of thousands never lays out at once. Only
  copies and "Deleted for good" are footer warnings. Progress has no Stop: the engine has none.
- Result: the headline is the title; "Cleanup not finished" under it when a delete stopped part-way, nothing otherwise.
  Kept items are one line per reason, each opening to its items. A history failure is a footer warning.
- Clean the Rest (`restOffer`, `openRest()`): offered on this flow's own cleaned Result when `CleanTaskResult.kept` is
  not empty: every path skipped as `inUse` or `useUnknown`, read from the coordinator's `lastResult` when the Result is
  made, not the 20 the screen lists. It waits for a scan newer than the clean (`resultsSerial`) and its labels, and says
  so in the footer; after a cancelled rescan it says to scan again. It opens a Review (`CleanReview.rest`,
  [`cleanup-safety.md`](cleanup-safety.md)) in place of the Result, as Done would: the first clean's Undo stays in
  History. Never after an Undo, an engine error, or once another clean took the coordinator.
- The coordinator's `owner` says whose clean runs. `OutsideWork` and the page activity feeds count no clean: each is
  counted once, as a task.
- After Done the page shows the rescan on the start screen (`areResultsOutdated`), never the rows from before the clean.

**The tray's clean** (`CleanSource.tray`) differs only where the tray does:

- `open()` brings the tray up to the latest scan first (`syncTrayWithLatestScan`): a finding the scan no longer lists or
  only measures now leaves the tray and is named in the Review. It opens nothing while a Smart Scan runs or its labels
  are pending; the tray says "Wait for Smart Scan to finish before cleaning.", and so does the footer when a scan starts
  under the open Review. The Smart Scan page is not covered, so a scan can start there.
- The findings are the user's own picks. A possible only copy, a recently written or a project-held finding that was one
  when the Review opened stays, with its note on the row, and each only copy is a footer warning by name. One that
  became so afterwards is left out as in Smart Scan and stays in the tray. A row another clean took out of the tray
  meanwhile is left out too, whatever an older scan still lists.
- Review: "Each finding is cleaned whole, unselected parts too.", "Includes N Review items.", then one open card,
  "From the tray", whose rows show name and path. Progress and Result are the Smart Scan clean's.
- No Clean the Rest: it is a bulk action and would leave out held findings the user picked by hand. What the clean kept
  stays in the tray, and the tray's own Review & Clean is the second try.
- After the clean the tray loses what was removed and the folder list is measured again, under the Result. Cancel
  returns to the page as it was: it stays mounted under the route.

## Where state lives

- View models stay the source of truth. Each flow derives a `TaskStatus?` from state it already has and publishes it as
  `taskStatus`. `TaskCenter` only mirrors.
- `TaskCenter` (in `AppModelStore.tasks`) holds flows weakly. The publisher must not complete: a completed or released
  flow loses its slot at the next event.
- One slot per destination. The first flow to claim it keeps it until its status goes to nil; a second claim waits and is
  not shown. View models should refuse the second request and say why. Homebrew does: `refusesWhileTaskShows` leaves the
  Review as it is and shows "Finish “…” first." with `Show`, which reveals the destination.
- **One screen per page.** Apps has two flows, the uninstall and an update asked for there. Each refuses while the other holds
  Apps in Review, Progress or an unread Result, with the same notice and `Show`: `AppManagerViewModel.refuses(whileShown:)`
  reads `shownUninstall` before an update is planned and `updateTaskOnPage` before an uninstall opens. An answer from Homebrew
  that arrives after an uninstall opened is dropped, so no Review waits unseen.
- A task covers a sub-page of the same destination. The page returns when the task ends.
- `TaskCenter` never changes the sidebar selection. A task that ends elsewhere only changes its status. `reveal(_:)` asks
  the windows to show a destination; the quit guard and the `Show` of a refused request use it.
- A status must change only when something real did. `@Published` sends in willSet, so a flow derives its status from the
  sent values (`combineLatest` and `removeDuplicates`) and sets the state first when one step changes several properties.
- The store outlives the window: a closed window does not lose a task, and a new window shows it in its slot.
- Assignments of an equal value do not publish.

## The shell

- `DetailRouteHost` keeps the page mounted under a route: invisible, no hit testing, hidden from VoiceOver, and
  `.disabled`, which also switches off its `.keyboardShortcut` buttons and Tab stops. Page shortcuts must stay on
  SwiftUI buttons; an `NSEvent` monitor would not be switched off.
- A route with no screen in `MainShellView.routeScreen` leaves the page as it is.
- The `Processes` button of an attention row goes through `AppModelStore.showProcesses(_:select:)`: it filters the Processes tab
  and changes the selection of its own window only. The attention sub-page stays open behind it.
- `TaskCenter.didReturn(to:)` runs `refreshReview()` when the user comes back to a destination with a Review. A refresh
  that starts work (adopt and `brew cleanup` ask Homebrew again) cancels the one before it and keeps the primary off until
  it has answered; an armed footer confirm closes.
- `ShellNoticeBar` shows `TaskCenter.notice` at the bottom of the content area, on every page. Set it with `show(_:)`. A notice
  with `whileRunning` leaves by itself when no task of that kind is in Progress any more; no notice has a timer.
- Errors with nothing to decide are notices (`ErrorNotices.swift`): an exclusion that was not saved, a failed History or
  diagnostics export. So is the app copy Pare still holds after Leave Homebrew (`StrandedAppNotice`, once per start).
- The newest notice is on top. An error (`staysUntilRead`) that it covers comes back when it goes, the newest first;
  an informational one is dropped. The same failure twice is one notice.
- `announceOnce` has VoiceOver say a notice once, however many windows draw it, and waits for a key window.
- A bar at the bottom of a page or task adds `bottomBar()`; the notice then sits above it. A page under a route does not count.

## The sidebar

- Each row has one trailing mark, chosen by `SidebarMark` from the row's `TaskStatus` and `PageActivity`. The task wins;
  a Review has no mark, so page activity shows through it.

| State | Mark | VoiceOver value | Tooltip |
|---|---|---|---|
| `needsAnswer`, any phase | filled dot, `warning` | "needs your answer" | "Needs your answer." and the label |
| Progress or page activity | system spinner; a ring in 5 % steps when there is a fraction | "working", "working, 40 percent" | the label |
| Result | `checkmark`, `success` | "done" | the label |
| Result with problems | `exclamationmark`, `warning` | "done, some items kept" | the label |
| Review | none | "review open" | the row's own |

- The mark is never apricot. Its slot is always reserved, so the title does not move; the view is mounted only while
  there is a mark, so an idle sidebar animates nothing. The state is the row's VoiceOver value, not an element of its own.
- `SidebarView` observes `TaskCenter` only. A feed must not send a value per progress tick or log line: keep a
  `PageActivity` to a label and, at most, a coarse fraction.
- Page activity is work without a task screen. `AppModelStore.makePageActivityFeeds` derives it from what the view models
  publish: Smart Scan while scanning; Maintenance while an action or an eject runs; Homebrew while it updates its list; Disk Analyzer
  while a folder takes over 0.4 s to measure. A slice that gives one of these a task screen removes its feed.
- Uninstall has no feed: it is a task, from Apps and from Homebrew, as are adopt, Leave Homebrew, `brew cleanup`,
  every upgrade and both cleans.

## Quitting during a task

Until the full guard lands, `TaskQuitGuard` answers `applicationShouldTerminate` with cancel while an uninstall, a
clean (`TaskKind.clean`, `TaskKind.diskReview`) or the Undo of either is in Progress, reveals its destination and shows a `ShellNotice`. The
words are the kind's own (`TaskQuitGuard.notice(for:)`), or `TaskStatus.quitNotice` when the task says something else.
`HomebrewQuitGuard` runs after it, unchanged.

One run gets one question. For a Homebrew task in Progress `TaskQuitGuard` only reveals the page and refuses nothing:
`HomebrewQuitGuard` asks, stops brew with SIGINT and waits for it. A leave that still holds the app keeps Pare open, as before.

## A question in Progress

Leave Homebrew is the first flow with one: an app did not quit. The flow passes an `InlineQuestion` to `TaskScreen` and sets
`TaskStatus.needsAnswer` while it waits. The question is answered once: its buttons carry the question's id, the model drops
the question before it resumes the work, and Stop or quitting answers with the safe answer. Leaving the page is not an answer.

## Adding a flow

1. Conform the view model to `TaskFlow`: `taskStatus`, `leaveTask()` (ignored in Progress), `refreshReview()`.
2. Attach it in `AppModelStore.init`: `tasks.attach(model)`. In `connectBusyChecks`, give it a busy check that passes
   itself as the asker, and take its work out of `OutsideWork`.
3. Build the screen with `TaskScreen(phase:header:footer:question:onLeave:content:)`. Use `TaskGroupCard` in Review and
   `TaskItemList` in Progress and Result (uninstall draws its own grouped rows: it needs a tick per path). Header,
   content and footer share one centred column, 760 pt wide at most (`taskColumn()`); bar backgrounds and hairlines
   span the window.
4. Return the screen from `MainShellView.routeScreen` for its `DetailRoute`.
5. Keep every check, warning and hold reason of the sheet it replaces. Reasons wrap; they are never cut.
6. Add a snapshot scene at 980 × 640, and one at the largest text zoom when the layout is new.

A sub-page uses `SubPageScreen` and `TaskCenter.open(_:in:)` / `closePage(in:)`. It has Back and Esc, no phases, no footer.
The pages:

- `SubPage.attention`: Smart Scan's "Needs your attention" ([diagnostics.md](../features/diagnostics.md)).
- `SubPage.exclusions` and `.projectPaths` (`ExclusionListPage`, `ProjectScanPathsPage`, both a `PathListPage`): opened
  from Smart Scan or from Settings, in the destination that asked, and Back closes that one only. The page under it stays
  mounted, so Back finds its scroll position, ticks and open rows; switching tabs rebuilds the page under, as without a
  sub-page. An exclusion added here reaches the results at once (`applyExclusions(of:)`). The list is read again each
  time Excluded Paths appears, and an unreadable or unsaved list says so above the rows.

No view in `PareApp` uses `.sheet`.

## VoiceOver and motion

- On appear and on each phase change the title gets VoiceOver focus and `TaskHeaderModel.announcement` is posted once.
- A new inline question takes VoiceOver focus and is announced with its safe answer.
- Keyboard focus starts in the content, never on the primary. Header, content and footer are three focus sections.
- A route fades in with an 8 pt rise; a phase change cross-fades the column only. Both go through `MotionPolicy`.
  No looping animation of our own: system `ProgressView` only. Row state changes are not animated above 30 rows.
