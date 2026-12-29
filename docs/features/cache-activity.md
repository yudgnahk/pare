# Cache activity

Labels ("Written to recently", "Last written N days ago", "Last write unknown") come from the newest
write under each shown cache finding (`CacheActivitySampler`, mtime only: `atime` is unreliable on
APFS). Hot labels also drive the default selection (below).

## Decision

- **Cut-offs stay 3 / 30 days** (`CacheActivityClassifier.defaultHotDays` / `defaultColdDays`).
  On 134 cache folders (13.3 GB, 2026-10-07) ages were bimodal: 66 written within a day, 15
  untouched for more than 90 days. N barely moves bytes; M = 30 makes `~/.cache/codex-runtimes`
  (1.5 GB, 58 days) cold.
- **Hot rows start unchecked but stay selectable, one click per row.** The Review says
  they will be re-downloaded. No bulk "include all hot" button. Hard-skipping hot would hide nearly
  all scanned cache bytes (pnpm, Playwright, npm, bun), even at critical pressure.
- Cold `.safe` rows stay preselected; warm rows keep their risk level.

## Selection

Labels land after results appear (Xcode DerivedData first, then largest first, 3 s budget). `ScanSelectionModel.applyHotPaths`
then:

- **Unticks hot rows the user has not clicked.** A row counts as clicked once its folder row (or that
  row's "Include N recent items" menu item) was toggled in this scan; a clicked row keeps whatever the user chose.
- **Nothing is cleaned before the labels land.** The clean stays disabled until then
  (`isLabelingCacheActivity`), so no hot row is sent unlabelled.
- **Leaves unlabelled rows alone.** No label means no change, with two exceptions. In Xcode DerivedData a folder without
  an answer in time counts as recent ("Last write unknown"). A Safe browser cache is then judged by the dates of the
  folder and its direct children, which change whenever the browser adds or drops an entry; unreadable counts as recent.
- **Keeps hot rows out of every bulk tick.** A selected folder never covers its hot members, and
  Select → Safe Items, category and tool-group ticks skip them. A clean takes only the selection, so an
  unticked hot row is never cleaned; its row says why it is held. A hot row is ticked only
  by its own checkbox (a folder row whose members are all hot is that row) or, for hot members of a
  partly hot folder, by that row's context menu ("Include N recent items"). Unticking a category or
  tool group also unticks hot rows inside it.
- **Group checkboxes show unticked hot rows.** A category, tool group or folder with an unticked hot row
  shows partial, even when every other row is ticked; it shows fully ticked only once its hot rows are.
  Clicking a partial group ticks the rows it may take, or unticks the whole group when they already are.
- **Totals follow.** Selected count/bytes on the summary card and `CleanActionBar` subtract hot members of
  selected folders; the clean expands folders without them.
- **Move to Trash (the selection) warns.** With hot rows ticked, the Review says "N items were written to in the last
  3 days, so their apps will download or rebuild them again."
- **Review picks follow the same hold.** A pick (`project-dependency-reclaim.md`, "Review picks") adds through the
  bulk path: a held row is in no pick, and a partly held folder joins without its held members. No pick is offered
  while labels are pending or a scan runs (`arePicksWaitingForLabels`). A row a pick ticked does not count as
  clicked, even if the user had clicked it before, so a hot label that lands later unticks it; a row ticked on its
  own checkbox keeps its tick.
- **The category checkbox follows the same hold**, and is stricter for Review rows (next section).
- **A new scan starts over.** Labels from an older scan are dropped by scan generation, and a new
  scan resets hot and clicked state.

## Category checkbox

One click on a category of the clean list, or on its "N small items" line, ticks all it may tick, Review rows included; once that
is ticked, a click clears the category, held rows too (`ScanDashboardViewModel+SectionTick`, `ScanSelectionModel.toggleGroup`).
Rows past the 100-row cap and folded rows count. Only what the owner filter lists is ticked.

- **Review rows are an allow-list** (`ScanPolicy.mayTickReviewInBulk`). An item of a new rule stays out until it is added there.

  | Taken | Needs its own tick |
  |---|---|
  | dependency folders of projects known to be idle | `dist` and `build`: may hold release files |
  | test browsers (Playwright, Cypress, Selenium), downloaded models (llama.cpp, Buzz) | npx, `pnpm dlx` and pnpm's cache holding them; PDM, renv, Coursier and Deno caches |
  | Safari, Firefox and Chromium disk caches | everything in `Site data` and `Old versions & leftovers` |
  | simulator caches, old pnpm stores | Maven's repository, JetBrains and VS Code state |
  | Adobe peak files and previews, After Effects disk cache, Final Cut render files, Resolve `CacheClip` | Final Cut backups, Zoom recordings, possible only copies |

- **Unknown counts as recent** (`isHeldBack`, also used by the Review picks). A project folder needs an idle label. Any other Review
  row needs a last-write date for every item in it, so one the 3 s budget did not reach stays out. Safe rows keep the rule above:
  no label, no change.
- **While labels are pending or a scan runs, a click takes Safe rows only**, and the tooltip says that Review rows wait.
- **A row it ticks does not count as clicked**, so a hot label that lands later unticks it.
- **A click is worked out from the list as it is now**, so a button drawn earlier cannot tick a row held since.
- **The tooltip and VoiceOver say what the click does** and whether some rows need their own tick. No checkbox is drawn where a click
  would do nothing. There is no keyboard shortcut. `Select → Safe Items` takes no Review row.
- **One small row is listed, not folded** (`CleanListing.minimumFoldedRows`), in the clean's Review too.
