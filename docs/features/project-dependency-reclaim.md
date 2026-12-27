# Project dependency reclaim

`ProjectDependenciesRule` offers `node_modules`, `venv`, `.venv` and `.bundle` of idle projects as
`.review` findings (developer profile). It walks confirmed and manual project roots to depth 8, within an entry and a time
budget, for a dependency folder beside a matching lockfile.

`ScanPolicy.isReclaimableProjectDependency` decides, in the scan and again in `CleanupEngine`. The engine then adds git
evidence, an open-file check on the whole project, and refuses when it has no open-file listing.

## Why

On 2026-09-30 the maintainer's Mac was 98 % full (4.0 GB free of 228 GB). Deleting three SwiftPM
`.build`, three `.venv` and two `node_modules` folders by hand freed 11 GB, and Pare reported none of
them. `.build` is now a project artifact (#44). Dependency folders had been excluded on purpose,
because removing one breaks the project until a reinstall, so they return only behind a strict gate.

## Rules and why each exists

- **Lockfile required.** Restore must be exact. On 2026-10-07, 15 of 16 real dependency folders had
  a lockfile; manifest-only adds no bytes and is the one case where a reinstall can drift.
- **Project activity, never the folder's own mtime.** The folder mtime is the install date:
  `serena/.venv` was 461 days old in a project touched 51 days ago. Activity is the newest of the git
  markers (`index`, `logs/HEAD`) and every file edit under the project, skipping dependency and build
  folders. `FETCH_HEAD` does not count: IDEs fetch in the background. A walk that runs out of budget counts as active.
- **Git markers follow worktrees and enclosing repos.** In a worktree `.git` is a file, so activity
  follows `gitdir:`. Nested projects without their own `.git` use the enclosing repo's markers, so an
  active monorepo protects all its sub-projects.
- **Pressure tiers 14 / 7 / 3 days, never under 72 hours.** Low is below 15 % or 25 GB free, critical
  below 5 % or 10 GB. On a 245 GB disk the percentages bind. Every finding is `.review` and never
  preselected, so a lower threshold costs at most one unchecked row.
- **Minimum size 1 MB.** pnpm workspace members are 0–3 MB symlink farms and test fixtures are empty.
- **Never under a `Library` component or inside a `.app`.** App data and bundled runtimes (for example
  `actions-runner/externals/node20/lib/node_modules`) carry their own dependency folders.
- **Git evidence at cleanup.** A tracked or unignored folder may be vendored on purpose, so only
  ignored-and-untracked or not-in-a-repo folders are trashed.
- **Package file names don't count as sign-in data.** Most `node_modules` folders hold a `session.js` or `login.html`, so
  after the gates above only exact store names refuse a folder (`cleanup-safety.md`, step 10).
- **A nested `.git` keeps the folder.** Editable git dependencies are cloned into `<venv>/src/<name>` and edited there,
  and a reinstall brings back the remote commit, not the edits. Of 148 real dependency folders none held a `.git`:
  npm, pnpm and uv install without one. Bundler's git gems do keep one, so such a `.bundle` is not offered.
- **The 30 s activity budget covers activity checks only.** Time spent checking contents or moving folders does not
  count, or a long batch would refuse its last folders.
- **Pare never writes into a user's project.** A venv with no manifest or lockfile is not
  reported (fail closed); there is no "Save package list" export (maintainer, 2026-10-13).
- **In-use check on the whole project.** A dev server's cwd sits in the project, not in the
  dependency folder. With no open-file snapshot the folder is held back.

## Restore commands shown

`pnpm install`, `yarn install`, `bun install`, `npm ci` (Node); `uv sync`, `poetry install`,
`pipenv install` (Python); `bundle install` (Ruby). Mapped from the lockfile in
`ScanPolicy.projectDependencyRestoreCommands`.

The scan writes the command into the finding's reason. The clean Review reads it back from there, never from the disk, for
one line over every dependency folder in the clean, picked or ticked by hand: "42 dependency folders · 5.9 GB. Reinstall
with pnpm install, npm ci, uv sync." The command most folders need comes first (`CleanReview.dependencies`).

## Review picks

Sets and selection: `ReviewPicks`, `ScanSelectionModel.addFolders`, `ScanDashboardViewModel+ReviewPicks`. Texts:
`ScanDashboardViewModel+ReviewPicksBar`. Screen: `ReviewPicksBar`, above the rows of the open Projects category.

A pick is a named set of dependency folders in the **Projects** category. One click adds the set to the selection,
and its label is what that click adds, on top of what is already ticked.

| Pick | Rows | Offered when |
|---|---|---|
| `All` | every free dependency folder | at least 2 |
| one per folder name (`ScanPolicy.projectDependencyDirectoryNames`) | folders with that name | at least 2 names exist; largest first |
| `Idle 30+ days`, `Idle 90+ days` (`ReviewPicks.idleDayLimits`) | folders of projects not edited for that long | not empty and smaller than `All` |

At most 7 picks. One free folder gives none: its own checkbox is the fast way.

- **Dependency folders only.** A pick takes a selectable `.review` row of `projectArtifacts` whose folder is named
  like a dependency folder. Other Review rows in Projects (`dist`, `build`) may hold release files that no reinstall
  brings back, so they stay one click per row, for the category checkbox too. `.advanced`, diagnostics and size-only rows are never taken.
- **Free means not held.** Recently written, project edited in the last 3 days, activity unknown and possible only
  copies are in no pick. A project without an idle label counts as active even before the labels are applied.
  A partly held folder joins without its held members.
- **The Projects checkbox takes the same folders.** It ticks the Safe rows and every free dependency folder, by the same
  hold rule (`isHeldBack`), and clears the category once all of that is ticked. See
  [`cache-activity.md`](cache-activity.md#category-checkbox).
- **An unknown age is never idle.** Idle days come from the project's newest edit (`projectActivity`).
- **What is listed is what a pick takes.** Picks are built from the Projects section under the active owner filter,
  rows past the 100-row cap and folded small rows included. When the filter hides Projects, a click does nothing.
  Ticks stay when the filter changes; an excluded row leaves the selection and the picks.
- **A click is rebuilt from the list.** The pick is computed again at the click, so a button drawn earlier cannot
  tick a row that is held by now.
- **The label is exact.** `pickAddition` uses the rules of the selected totals; `togglePick` returns how far the
  count and bytes moved.
- **A ticked pick is a checkbox.** With nothing left to add, a click unticks every row of the pick, also one the
  user ticked by hand before. A partly ticked pick only adds. Held members ticked on their own row stay.
- **On screen.** After "Add dependencies" an open pick reads `node_modules +36 · 5 GB`, a ticked one `✓ node_modules 36`.
  `≥` marks a size that was cut short. Below: "3 left out: edited recently or not checked".
- **No chips, one line instead:** "Checking recent activity…" until the labels land, "All 7 dependency folders are recent or unchecked. Tick
  them one by one." when every folder is held. A rescan shows neither.
- **Every row a pick ticks can be seen.** `Show 100 more` opens a long list to its end.
- **VoiceOver** names the click ("Add 36 node_modules folders, 5 GB, to the selection") and says what it did: "36 added.
  184 selected, 6.6 GB." There is no shortcut: a bulk tick of Review rows should not be one key away.
- **One pass per drawing.** `pickPass` walks the rows once for all chips and the line below them.
- **Same clean.** The selection is the only thing a clean takes, so a pick sends the same findings as ticking each
  row by hand, and the engine checks every folder again.

## 300 projects

One pick can tick hundreds of folders. Each limit below keeps a folder when it runs out; none lets one through.

| Step | Limit | When it runs out |
|---|---|---|
| Scan: find folders, read activity, size them | 500,000 entries and 60 s for the whole rule, one after another | Folders not reached are missing; the rule reports "Stopped early" |
| Activity walk of one project (scan and clean) | 20,000 entries and 2 s | Counts as active: no row in the scan, kept in a clean |
| Size of one folder | 10 s, counted in the 60 s | The row shows a lower bound |
| Labels after the scan | 2 s per project, 8 s in all, largest project first | Unknown, so the row is held and in no pick |
| Git at clean time | 20 s for the whole batch, 10 s per call | "couldn't check with git" |
| Activity at clean time | 30 s for the whole batch | "couldn't check for recent edits" |
| Contents of one folder | 250,000 entries and 30 s, no limit for the batch | "too large to check" |
| Open files | 10 s per listing, a new one after 30 s | "couldn't check if in use" |

- **Git grows with the number of repositories**, not of folders: `rev-parse` for each, then `check-ignore` and `ls-files`
  for each. All the `rev-parse` calls come first, so when they alone take 20 s no folder in a repository passes.
- **A project is read three times:** by the scan, for its label and in the clean. The last one must stay, because the
  project can change after the scan. Two dependency folders of one project are walked twice in one clean.
- **A label covers the whole repository**, the gate only the folder's own project. So the packages of a repository with
  more than 20,000 entries are offered by the scan and then held by the label.
- **Unknown is named as unknown.** A held row and a kept folder say "couldn't check for recent edits", never "edited in
  the last 3 days". The clean's Review counts such rows in a line of their own and never folds them. `Clean the Rest` offers such a folder again after a new scan, unless that scan could not check it
  either. A project that was really edited says "too recent" and is not offered again.
- **Measured in CI on 2026-12-25:** all 297 folders that may go passed. Labels took 1.1 s of 8 s, the activity checks
  0.8 s of 30 s, the whole clean 5.6 s. Git took 0.8 s for 20 repositories, so about 12 s of its 20 s for 300.
- **To measure again:** the `MEASURE A10` line of `ManyProjectsBudgetTests`. It has 300 projects (200 with 8 source
  files, 90 with 120, 10 with 1,000), 20 of them in a git repository. `gate_s` counts against the 30 s, `label_s`
  against the 8 s, `git_s` against the 20 s, and `engine_s` is the whole clean, git included.
- **What a real Mac has and the fixture has not:** files not read since the last restart, dependency folders with
  10,000 or more entries, a git repository for nearly every project, projects near 20,000 entries, and other
  programs using the disk. The test is a debug build with coverage, which is slower than the released app.

## Not built yet

See the Phase 12 open items in `docs/roadmap.md`: broken venvs, manifest-only projects with a drift
warning (only if users ask), and an empty-the-Trash reminder at critical pressure.
