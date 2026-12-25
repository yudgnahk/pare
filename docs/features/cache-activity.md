# Cache activity

Labels ("Written to recently", "Last written N days ago", "Last write unknown") come from the newest
write under each shown cache finding (`CacheActivitySampler`, mtime only: `atime` is unreliable on
APFS). Hot labels also drive the default selection (below).

## Decision

- **Cut-offs stay 3 / 30 days** (`CacheActivityClassifier.defaultHotDays` / `defaultColdDays`).
  On 134 cache folders (13.3 GB, 2026-10-07) ages were bimodal: 66 written within a day, 15
  untouched for more than 90 days. N barely moves bytes; M = 30 makes `~/.cache/codex-runtimes`
  (1.5 GB, 58 days) cold.
- **Hot rows start unchecked but stay selectable, one click per row.** The confirmation sheet says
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
  Clicking a partial group ticks its non-hot rows, or unticks the whole group when they already are.
- **Totals follow.** Selected count/bytes on the summary card and `CleanActionBar` subtract hot members of
  selected folders; the clean expands folders without them.
- **Move to Trash (the selection) warns.** With hot rows ticked, the sheet says "N items were written to in the last
  3 days, so their apps will download or rebuild them again."
- **Review picks follow the same hold.** A pick (`project-dependency-reclaim.md`, "Review picks") adds through the
  bulk path: a held row is in no pick, and a partly held folder joins without its held members. No pick is offered
  while labels are pending or a scan runs (`arePicksWaitingForLabels`). A row a pick ticked does not count as
  clicked, even if the user had clicked it before, so a hot label that lands later unticks it; a row ticked on its
  own checkbox keeps its tick.
- **A new scan starts over.** Labels from an older scan are dropped by scan generation, and a new
  scan resets hot and clicked state.
