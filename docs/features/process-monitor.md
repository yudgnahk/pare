# Process monitor (Processes tab)

Shows which branch of processes holds memory and CPU, e.g. `Paseo Daemon` → six `Claude Code`
agents → one `code-review-graph serve` and one `gitnexus mcp` each. A process can be asked to quit (see Quit).

## Decisions (maintainer, 2026-10-13)

- **Memory is `phys_footprint`** (`proc_pid_rusage`, `RUSAGE_INFO_V2`), the figure Activity Monitor
  shows. **Resident** (`ri_resident_size` from the same call, no extra syscall) is in the tooltip and
  VoiceOver as "in RAM now"; see below. **CPU %** is user + system CPU time between two samples over the wall time between
  them; 100 % is one core. CPU reads "—" until a second sample exists, and a baseline older than 10 s
  (tab left and reopened) is discarded.
- **Current user only:** effective and real uid both equal `getuid()`. Zombies are skipped.
- **Raw command lines are never shown, logged or stored.** `KERN_PROCARGS2` is read once per process
  lifetime, only to derive a name, then dropped. The UI model holds the derived name and executable
  basename only; `ProcessMonitorTests.testModelNeverContainsRawArguments` guards this. Script names
  come only from plain path-like arguments (no URLs, `key=value` or query strings), and only an
  allow-listed subcommand (`serve`, `mcp`, `start`, …) is appended.
- **Paseo is optional.** When `~/.paseo/agents` exists, a `callerAgentId=<uuid>` in an agent's
  arguments is looked up as `~/.paseo/agents/<cwd-slug>/<uuid>.json` (cwd, `lastStatus`,
  `lastActivityAt`; the session title is not read). Missing folder, missing file, symlink, file over 256 KB or bad JSON: shown
  as a plain process, silently. Results are cached per uuid and re-read when the file's mtime changes;
  misses are retried after 30 s.
- **Sampling runs only while the tab is visible**; leaving the tab, or hiding or covering its window, cancels the task.
  See Sampling and drawing.

## Sampling and drawing (2026-12-26)

- **Every 3 s with Pare in front, every 8 s behind another app** with the window visible. 8 s stays under the 10 s
  baseline limit of `ProcessMonitor` and `SystemVitalsMonitor`, so CPU % and quiet time survive. The interval counts
  from the end of the last sample. When Pare comes to the front, the next sample is due 3 s after the last one: at once if that has passed.
- **One publish per sample.** `ProcessMonitorViewModel` publishes one value, `ProcessScreenModel`, holding verdict, readings,
  history, rows, bar scales, copies and counts. It is drawn from `ProcessScreenInputs` (the last sample plus what the
  user set), and every change goes through `update(_:)`. A failed process read still publishes the fresh readings, over the last tree.
  The quit policy judges the whole tree off the main thread, and its answers are published with that same tree.
- **Rows are values.** `ProcessRowModel` carries formatted texts, made at sample time; the row view is `.equatable()`, so
  an unchanged row is not drawn again. It holds no path beyond the `.app`, and no arguments.
- **Bars** share one scale: memory against the heaviest top-level branch or an eighth of physical memory,
  CPU against the busiest one or one core, whichever is larger.
- **Nothing in the list animates on a sample**: the card clears any animation around it, and the bar shape has no animatable data.

## Rows (2026-12-26)

One line each: checkbox or lock, disclosure, icon, name, Paseo project, process count, one state, then memory and CPU with
their bars.

- **State:** `running` (dot and word), `idle 41 min` or `quiet 47 min`.
- **Bars** (`ShareBar`): any value above zero draws at least 2 pt; no CPU reading draws none. The CPU bar turns to the warning
  colour from one whole core. A ticked row has an apricot wash, memory bar and number.
- **Icons** (`ProcessIconView`): the outermost `.app` of the executable path through `AppIconCache`, loaded in `.task`; a
  process of its parent's app shows none; outside an app, a symbol on a quiet tile.
- **Controls appear when needed.** The pointer shows a checkbox and `Quit` on rows that may be quit, and `Open in Paseo` on
  agents. With something ticked or a question open (`ProcessScreenModel.isSelecting`), every row shows its checkbox, or a lock
  with the policy's reason in its tooltip. The reason also ends the row's own tooltip and VoiceOver value. Every control is
  in the context menu and in the VoiceOver actions too. They use the name's room, so the numbers never move.
- **Room** (`ProcessColumns`, list width against the text scale): from 820 pt both bars; from 480 pt a short memory bar and
  buttons as icons; under that no bars and no icons. A name line drops its state first, then cuts and drops the project, then the
  count; the tooltip keeps project and state. The indent stops growing where a name would have under 12 characters.
- **Unreadable:** with an older list on screen, a line above it says so. Without one, the list card says it below the health
  card; with no readings either, the whole page does. Both offer Activity Monitor.

## macOS's own processes (2026-12-26)

About 445 of the 547 processes of a Mac are part of macOS. They can't be quit from Pare, so the list hides them at first and one
line under the rows stands for them: `macOS · 445 processes · 3.1 GB · 12% CPU`, with `Show` or `Hide`. The choice lasts for
the session.

- **Who:** only a process the quit policy blocks as `.systemProcess`. An unknown executable is not macOS and stays, and so does
  everything of the user, also when macOS started it. Apple's own apps (Safari, Mail, Terminal: `ProcessPolicy.isBundledApp`) stay
  listed with their lock, because the user opened them; their widgets do not.
- **What runs under a hidden process moves up** (`MacOSProcessSplit`): to its nearest listed ancestor, else to the top level, sorted
  there by its own branch. The macOS parent is not kept as context, because its total would count processes the line counts too.
- **Totals stay whole.** A listed row still shows its full branch, which is what `Quit` is about. When that counts hidden processes,
  the tooltip says `Not listed under it: 1 process of macOS.`
- **The line counts each macOS process once,** by its own numbers, so it never includes what moved up. The toolbar counts the listed ones.
- **A busy one is never silent:** while they are hidden, the line names the busiest one from 50 % CPU (`ProcessHolders.minCPUPercent`):
  `siriactionsd 96%`. The line does not scroll with the rows and stands above the quit bar. The health verdict, the bar scale and
  Many copies read the whole tree.
- **A filter finds them:** a search, a chip and a request from Smart Scan look through every process, so the line is away meanwhile.
- **Display only.** Eligibility, ticks, questions, suggestions and force quit read the whole tree (`ProcessMacOSQuitTests`). While a
  question is open, a click on the line only cancels.
- **Two orders** are kept (`ProcessScreenInputs.ordered` and `listed`), each held on its own, so showing or hiding never reorders the
  other rows.
- **Cost:** only listed rows are formatted. 547 processes, 445 of macOS, debug build: 14 to 18 ms hidden, 78 to 104 ms shown; the split
  and the second order add about 2 to 3 ms. The `MEASURE P11` lines of `ProcessScreenCostTests` measure it again.

## Paseo agents (2026-12-06)

A Paseo agent row shows its project (last folder of `cwd`), "idle 52 min" when `lastStatus` is
`idle` (from `lastActivityAt`), and "Open in Paseo". The link is `paseo://h/<serverId>/agent/<agentId>`
(checked against `buildAgentDeepLink`/`parseAgentDeepLink` in Paseo 0.19.1); `serverId` comes from
`~/.paseo/server-id` (regular file, no symlink, ≤ 256 B, `[A-Za-z0-9_-]{1,64}`). The link is opened
with the app found for bundle id `sh.paseo.desktop`, so no other app claiming `paseo://` receives it.
An unreadable server id just activates Paseo; without Paseo installed the button is hidden.
Pare only reads `~/.paseo`.

## Quiet time

Other rows show "quiet 7 min" once a whole branch has stayed under 0.1 % CPU for 2 minutes.
`ProcessMonitor` keeps the monotonic start of each process's quiet run; a busy sample, an exited
process, a reused pid (new start time) or a discarded baseline (> 10 s gap, i.e. the tab was closed)
ends it. A branch is as quiet as its most recently busy process, so time only counts while the tab is open.

## Naming

`ProcessNamer`, in order: `claude` → Claude Code, `codex` → Codex; an interpreter (node, bun, deno,
python, ruby, perl, php) running a script → the script name (generic `index`/`main`/`cli` names fall
back to the npm package or folder), plus an allow-listed subcommand; a safe rewritten `argv[0]` title
(Electron's "Paseo Daemon"); the innermost `.app` name; the executable name.

## Tree

`ProcessTreeBuilder` links processes by ppid. A process whose parent is not ours (launchd, another
user) or has exited is a root; a ppid loop is cut at its lowest pid. Branch totals include the
process itself; siblings sort by branch memory.

## Memory vs Resident (2026-10-14)

Memory (footprint) includes pages macOS has compressed or moved to swap; Resident is what is in RAM
right now. On a machine under memory pressure idle processes are mostly compressed, so the two
diverge: a Paseo tree measured 6.22 GB footprint but 3.09 GB resident, and 18 idle
`code-review-graph serve` servers 1.41 GB footprint but 0.09 GB resident. Quitting those servers
frees swap and compressor space, not 1.41 GB of RAM.

- **One column (2026-12-26): Memory.** Resident is "in RAM now" in the row's tooltip and VoiceOver, since it only matters
  when quitting. There is no "compressed/swapped" number: footprint − RSS is not the compressed amount, as
  RSS also counts shared pages (frameworks, mapped files) that the footprint leaves out, so the
  difference can be negative or misleading. Both figures are kernel-reported as they are.
- Rows sum both figures over their branch. Resident sums can over-count pages shared between processes.

## Many copies

`ProcessKindSummary` totals processes by derived name (`ProcessNamer` output only, never arguments)
across the whole forest, since MCP servers sit one per agent in different branches. Chips
above the tree (`gitnexus mcp ×18 · 860 MB`) show kinds with at least 2 processes and 100 MB
footprint, heaviest first, at most 6; resident memory is in the tooltip. A chip puts its name in the search field, so a
search by that name can also find a process the chip does not count (an executable or project of the same name).

- The chips sit in the list card behind `Many copies N`, closed at first. They wrap, and a name longer than a line is cut in
  its middle, never the numbers.
- **They open by themselves** (`ManyCopiesDisclosure`) only when the verdict is about memory or swap
  (`SystemHealth.isAboutMemory`) and one kind holds 1 GB or more. A sample never closes them. The user's choice lasts for the
  session: chips closed during such a verdict stay closed; chips closed in calm may open again.
- While the order is held, the chips neither open nor change, because every line of them moves the rows below.

## Machine readings (2026-12-06)

Read-only, sampled with the tree only while the tab is visible; no root, no spawned process.

| Reading | Source |
|---|---|
| CPU | `HOST_CPU_LOAD_INFO` tick deltas, all cores (rows count one core as 100 %) |
| GPU | IOAccelerator `PerformanceStatistics["Device Utilization %"]` (undocumented key; missing → "—") |
| Memory | `HOST_VM_INFO64`: internal − purgeable + wired + compressed, of `hw.memsize`; tag from `kern.memorystatus_vm_pressure_level` |
| Swap | `sysctlbyname("vm.swapusage")`; "heavy" from 4 GB (`HeavySwap`, the limit [diagnostics](diagnostics.md) use too) |
| Network | `NET_RT_IFLIST2` 64-bit counters of the primary physical interface only (VPN tunnels would double count) |
| Heat | `ProcessInfo.thermalState` |

Memory, swap and process sizes use `ScanReportPresenter.formatMemory` (1 GB = 1024³); disk space and
network rates use `formatBytes` (1000³).

## Health card (2026-12-26)

One card above the list: the verdict (below), three meters, suggestions while memory is short, and one quiet line.

- **Meters:** Memory, CPU and Swap, each with its number, a tag in plain coloured text (`Pressure`, `Critical`, `Heavy`) and
  a sparkline of `VitalsHistory`. Scales: physical memory; 100 %; twice `HeavySwap.limitBytes` or the highest reading, with a
  dashed line at the limit. The line takes its tag's colour.
- **A missing reading** shows "—" and leaves a gap; a reading alone between gaps is a dot, never a line. The dot at the end
  marks the current reading, so it is missing when that reading is.
- **GPU and network** are one line at the bottom, without history: `GPU 12% · Network ↓ 1.2 MB/s ↑ 80 KB/s`.
- **Not here:** free space is in the sidebar; heat shows only as a verdict.
- **Tint** for warning and critical only (`HealthStyle.wash`). It and the verdict animate when the severity changes; numbers and
  lines never do.
- **Narrow:** when the page content is under 820 pt times the text scale, the meters move below the verdict.
- **VoiceOver** reads one element, "Mac health: …", with every number and tag, GPU and network last (`HealthFormat.spokenCard`);
  each suggestion is a button of its own after it.

## Suggestions (2026-12-26)

`Heavy, can quit`: up to three apps the user may want to tick while the verdict is about memory or swap
(`SystemHealth.isAboutMemory`). Under a heat or CPU verdict there are none.

- **Who** (`QuitSuggestions`): a top-level branch whose published eligibility is `.allowed` (none means no), with its
  executable in an `.app` and a branch footprint of 500 MB or more. Quiet ones first, longest first, then by memory.
- **A chip shows facts, never advice:** quiet time (from 2 minutes, as in a row), else CPU, and the memory.
- **`Select`** ticks the row, like its checkbox, and scrolls to it. It never asks or quits, and nothing is ticked beforehand.
  A ticked chip reads `Selected` and never unticks. A search or focus that hides the row ends.
- **One line:** as many chips as fit, 200 pt each times the text scale; the rest are left out. The eyebrow moves above
  them when only one fits.
- **Held** while the order is held (the pointer over the chips counts too), and during a quit and its result: none is
  added or reordered and the card keeps them even if the verdict changes. One that ended or is no longer `.allowed`
  leaves with the next sample. Picked in `ProcessScreenInputs.taking`, one pass over the roots.
- **Nothing is announced** by itself. VoiceOver reads a chip as `Xcode, quiet 47 min, 1.28 GB. Select.`

## Health verdict (2026-12-26)

`SystemHealth` gives a title and one line. The most severe line wins (critical, warning, notice); a tie goes to the upper row.

| When | Title | Line |
|---|---|---|
| pressure critical / warning | Memory is critically low / under pressure | memory holders |
| thermal serious or worse | Your Mac is running hot | CPU holder |
| swap ≥ `HeavySwap.limitBytes` | Heavy swap: N GB | memory holders, plus "and the disk is nearly full" under `LowDisk` |
| CPU ≥ 90 % for 3 samples in a row | CPU is busy | CPU holder |
| pressure or swap unread | Health partly unknown | the first one missing |
| otherwise | All normal | Nothing needs quitting. Without a process list: Memory, swap and heat are fine. |

Low disk alone gives no verdict: the sidebar meter shows it. Holders (`ProcessHolders`) are top-level branches by
derived name: at most two with 10 % of physical memory each, or the busiest one from 50 % CPU. Two of one name read
"Two node processes hold 7.5 GB." None: "No single app stands out." GPU and network never change the
verdict. `VitalsHistory` keeps 60 readings in memory, cleared after a 10 s gap (the tab was left); a missing reading
stays missing.

## Sort and search

- **Toolbar** (`ProcessListToolbar`): the search field (⌘F; Esc in it clears), the count (`19 processes` as listed, or `3 of 51 · 351 MB`
  of all of them, with matches counted once) and Many copies. With large text the field takes its own line. The layout follows the list's width,
  never the length of a text, so typing cannot drop the keyboard focus.
- **No match:** `No process named “figmaa”.` with `Clear`.
- **Small window, large text:** when both cards do not fit, the page scrolls and the list keeps 280 pt times the text scale.

- **Sort:** a click on the Memory or CPU header, always descending; an arrow marks the current one and VoiceOver reads
  "Memory, sorted descending".
- `ProcessTreeSorter`: siblings at every level by branch memory or CPU, descending; without a CPU reading, by
  memory. Given `keeping` places, rows stay put and new processes go to the end of their level.
- **The order holds** while the pointer is over the table (not the toolbar) or the suggestions, the list has the keyboard, something is ticked or a quit question is open;
  values keep updating. The next sample after that sorts again. Choosing a sort applies at once.
- `ProcessSearch`: every word must be found, ignoring case and accents, in one process's name, executable name or
  Paseo project. Matches keep their subtree; ancestors stay, opened, with their true totals. The result is for
  display only: quit eligibility always reads the whole tree, and ticks hidden by a search stay. Arguments are not
  kept, so they cannot be searched. A match starts closed; rows opened during a search do not change the tree behind it.

## Keyboard and VoiceOver (2026-12-26)

| Key | In the list |
|---|---|
| ↑ ↓ | Move the ring over the rows on screen; ↓ on the last one goes to the macOS line |
| → ← | Open or close a branch; ← on a leaf or a closed branch goes to its parent |
| Space | Tick or untick a row that may be quit; nothing on any other. On the macOS line: show or hide, as Return does |
| ⌘⌫ | Ask about the ticked rows, or about the row with the ring when nothing is ticked |
| Return | `Cancel` in a question; on an agent, Open in Paseo |
| Esc | `Cancel` in a question, else clear the search, else the ticks |

⌘F goes to the search field. Tab goes from there to the list, which is one stop. The column headers and the bar's buttons are
stops only with Keyboard Navigation on (System Settings → Keyboard), like every button on a Mac.

- **The list is an AppKit view** (`ProcessListKeyReader`), because on macOS 13 `.focusable()` works only with Keyboard
  Navigation on. It gets keys only as first responder, so typing in the search field never reaches a row.
  It must handle Tab itself: SwiftUI does not, and the focus would never leave the list.
- **The ring belongs to a process** (`ProcessRowFocus`), one per window. When that process ends or a filter hides it, the ring
  moves in the same publish: to the closed branch that hides it, else to the next row below, else above. Keys act only on the row
  with the ring (`ProcessListCommand`), through the same functions as the mouse, and none confirms a quit.
- **The macOS line is a stop of the ring** (`ProcessRowFocus.isOnMacOSLine`). When a filter takes the line, the ring goes to the row above;
  when no row is listed, it goes to the line.
- **A row with the ring** shows what the pointer would. A locked one also says why, beside its name or, without room, on a line of
  its own.
- **A question takes the focus from the list and gives it back** when it is answered. `Cancel` gets the focus only with Keyboard
  Navigation on. Without it the window keeps the focus, because SwiftUI would hand it to the search field; Return and Esc still
  answer `Cancel`.
- **The list lets go** when the focus or the window's key state leaves, or the tab closes: no ring, and the order is free. Coming back
  finds the same process. Only a key or arriving by Tab scrolls to the ring and moves the VoiceOver cursor there; a sample does neither.
- **A move of the ring** publishes once and formats nothing again (`ProcessScreenModel.ringing`); only the two rows are drawn.
- **VoiceOver:** a row is one element with its numbers, state, level and lock reason as value, and every control as an action.
  Announced once each: a new severity of the verdict, a question, a result.

## From Smart Scan

A `Processes` button under "Needs your attention" calls `ProcessMonitorViewModel.show(pids:seenAt:)`.

- With pids, the list shows only those processes and their ancestors (`ProcessSearch.picking`), and a line says so:
  `Showing 2 processes from Smart Scan.` with `Show All`. Typing, a chip, Esc in the field or `Show All` ends it.
- Without pids (swap, memory shortages) it clears any search and sorts everything by memory.
- **It never ticks or quits anything.** Ticks the user made stay.
- **A pid alone is not proof.** The finding has no start times, so a process counts only when it started no later than the
  scan did (`ScanDashboardViewModel.lastScanStart`). One that is gone, came later under the same pid, or started while the
  scan ran is counted as `1 more quit or restarted since.`; when none is left, the list says so.
- Nothing is called gone before a new sample: until then the line reads `Looking for 2 processes from Smart Scan.`

## Quit (2026-12-06)

Rows get a checkbox and `Quit` only when `ProcessQuitPolicy` says `.allowed`; otherwise a lock and the reason (see Rows).
Quitting is asked and answered in the floating bar (see The quit bar): once to quit, and once more to force quit what
is still running after 5 s.

- **Blocked:** pid ≤ 1; no or relative executable path; `ScanPolicy.isSystemExecutablePath` (`/System`,
  `/usr/libexec`, `/usr/sbin`, `/sbin`, `/Library/Apple`, by component after canonicalising); Pare
  (its pid or an `.app` with bundle id `com.yudgnahk.pare`), processes started by Pare and Pare's
  ancestors; any non-Paseo process with a Paseo agent under it.
- **Close in Paseo, never by signal:** Paseo's own processes (outermost `.app` is `sh.paseo.desktop`,
  or the pid in `~/.paseo/paseo.pid`), every agent and everything under them, MCP servers included.
- **Right before each signal** `ProcessQuitter` re-reads the process (start time must match, uid and
  ruid must be the user's, not a zombie), re-runs the policy on the live path and walks the live ppid
  chain both ways between the process and Pare, and up to any Paseo process. Apps get
  `NSRunningApplication.terminate()`, others SIGTERM. Force quit (`forceTerminate`/SIGKILL) is only
  accepted for a process that was asked politely first and still matches. macOS has no pidfd, so a
  pid reused between the check and the signal remains a microsecond window.
- Only the ticked process is signalled, not its subtree; the question's memory figure counts its branch,
  since apps take their helpers with them. For a process with children the tooltip says that they may stop too.
- **While a question is open** each sample checks its targets again. One that is no longer `.allowed` leaves the question;
  when none is left it closes as `Nothing was quit` with the reason. A force quit target that has exited counts as quit.

### The quit bar (2026-12-26)

`ProcessQuitBarModel` turns one state into texts, buttons and keys; `ProcessQuitBar` draws it. `ProcessScreenInputs.quitBar`
picks the state: a running quit, then the open question, the last result, the ticks.

| State | Title | Lines | Buttons |
|---|---|---|---|
| ticked | `2 selected · 2.2 GB` | names, also of ticks a search hides | `Clear` `Quit…` |
| question | `Quit Xcode and Figma?`, `Quit 3 processes?` | names from three on; `Unsaved work may be lost. Frees up to 2.2 GB, 1.1 GB of it in RAM now.` | `Cancel` `Quit 2` |
| quitting | `Quitting 2…` | `Waiting up to 5 seconds for them to close.` | `Quitting`, off |
| force question | `Figma didn't quit`, `2 didn't quit` | names from two on; `Force quit loses its unsaved work.` | `Cancel` `Force Quit` |
| result | `Quit Xcode · about 1.3 GB freed`, `Nothing was quit` | first problem and `2 more.` | `Done` |

- **At most five names**, then `and 2 more`; the tooltip has them all. The warning wraps and is never cut.
- **Nothing destructive has a key.** Return and Esc answer `Cancel`, wherever the focus is. ⌘⌫ only asks, and still deletes text in a
  text field. The second click of a double click never confirms, because `Quit 2` appears where `Quit…` was.
  For the same reason neither risky button takes a mouse click at once: `Quit` after 0.5 s, `Force Quit` after 1 s, because it
  appears by itself where the waiting button was (`ClickArming`).
- **Cancel** is also a click elsewhere, another tab and a closed window. The click that cancels does nothing else on the
  page: `OutsideClickReader` swallows it, and `toggleSelection` and `toggle` only cancel while a question is open. No timer answers.
- **One question at a time.** A second request while one is open, or during a quit, is ignored. A row's `Quit` asks about that
  row, marks it and leaves the ticks alone.
- **Force quit** is offered only for `quitter.survivors` that are still `.allowed`, and only while a window shows the tab. Cancel
  leaves the result: `Figma is still running.`
- **Result:** one entry per process (`ProcessQuitResult`); a force quit updates the entries of the quit before it. It stays
  until `Done`, a new tick or leaving the tab. One that ends after the tab was left waits there.
  An errno goes to the log only.
- **Freed** is the drop of the Memory meter from the sample before the signal to the first one after the wait. No drop or no
  reading: no number.
- **Busy:** while a task runs, the button is off and the bar says what it waits for. A question refused at the last moment ends as
  a result with that line.
- **VoiceOver** hears each question and each result once (`ProcessMonitorViewModel.announce`); a sample that only shortens a question says nothing.
