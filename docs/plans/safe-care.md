# Safe Care: design note

Status: proposal, no code. Roadmap: Product backlog, "Safe Care". It changes what a single click
deletes, so every open question below is Kelvin's call before any build.

## Goal

A user who does not want to read categories gets a safe cleanup in at most three clicks:
scan, confirm, done. It never touches `.review` or `.advanced` items, and everything goes to the
Trash with Undo, exactly like today.

## How it differs from what ships

| | Quick Clean (today) | Safe Care (proposed) |
|---|---|---|
| Entry | Chevron menu in the clean bar, after a scan | One button on the Smart Scan start screen and in the menu bar later (Pro) |
| Scan | User runs Smart Scan first | Runs the scan itself |
| Selection | All `.safe` items except hot caches and active projects | Same set, nothing else |
| Extra | None | Optional light maintenance step |
| Engine | `CleanupEngine.quickClean` | The same call, no new delete path |

## Screens

1. **Start.** Smart Scan empty state gets a second button, "Safe Care", under "Run Smart Scan".
   One line under it: "Cleans safe items only." Click 1.
2. **Scanning.** The existing hero progress. Nothing to decide.
3. **Confirm sheet.** Reuses `CleanConfirmationSheet` with the Quick Clean config: estimated space,
   item count, held-back hot items, the Spotlight warning when it applies. One optional checkbox,
   off by default: "Also run light maintenance". Click 2: "Move to Trash".
4. **Result.** The existing done banner (space moved to Trash, Undo, "empty the Trash" hint), plus the
   maintenance lines if that box was ticked. Click 3: "Done", or nothing.

If the scan finds nothing safe, step 3 is replaced by "Nothing safe to clean" and a link to the
full results. If Full Disk Access is missing, the FDA card shows first and Safe Care waits.

## Light maintenance (candidates)

Only actions that delete nothing and need no admin rights:

- Clear the directory service cache (today's Flush DNS action).
- Nothing else by default. Restart Finder interrupts the user; database vacuum needs apps quit; Docker
  prune deletes permanently and stays a separate, confirmed action.

## Rules it must keep

- Selection is computed by the same code as Quick Clean, so the two can never disagree.
- Hot caches, recently active projects and anything `CleanupEngine` re-checks and refuses stay out.
- No auto-run, no schedule in the free app (scheduling is Pro and still needs a confirm step).
- History records it as a normal cleanup; Undo works the same.

## Open questions for Kelvin

1. Is Safe Care a new button, or a rename of Quick Clean with the scan built in? A second button adds
   a choice; a rename changes a flow testers already know.
2. Should the confirm sheet be skippable after the first run ("Don't ask again")? Recommendation: no;
   the sheet is the only place the user sees the size before files move.
3. Light maintenance: keep the checkbox, or drop the step until there is more than one harmless action?
   Recommendation: drop it for the first version.
4. Hot caches: Quick Clean leaves them out. Should Safe Care do the same, or offer "include N recent
   caches" in the sheet? Recommendation: same as Quick Clean, no extra control.
5. Where else does it live: the menu bar (Pro), the CLI (`pare care`)? Both are post-1.0 and need
   their own confirm step.
