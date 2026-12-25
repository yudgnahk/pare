# Pare UI: "Tidewater"

The look, the tokens and the screen rules. The hex values in `AppTheme` (`Sources/PareApp/Theme/`) come from here and from
`docs/brand-guide.html`; change them together.

## Direction

**Calm seafoam, a touch of sunlit apricot.** Seafoam is the brand primary. The one warm accent, apricot, marks *what you can
reclaim* and nothing else. Everything else is quiet mist (light) or ink-navy (dark), with native materials and generous
whitespace. Cool = your disk, warm = space you can take back, green = done.

### Palette (light / dark hex)

| Token | Light | Dark | Use |
|---|---|---|---|
| `base` | `#F2F5F4` | `#0D1520` | Page ground |
| `panel` | `#FFFFFF` | `#1A2B3C` | Cards |
| `panelSecondary` | `#E8EEEE` | `#152030` | Nested wells |
| `textPrimary` | `#14202B` | `#E4EDF2` | Body, titles |
| `textSecondary` | `#43566A` | `#A9BCC9` | Supporting copy |
| `textTertiary` | `#53677A` | `#8FA3B2` | Meta, eyebrows |
| `accent` (text-safe seafoam) | `#17706A` | `#5CC8BC` | Links, active text |
| `accentBright` (decorative) | `#3FB3A7` | `#5CC8BC` | Ring/used arc, glows |
| `accentDeep` | `#0F5A55` | `#238C82` | Gradient foot |
| `ctaTop → ctaBottom` | `#1F8A80 → #0F5A55` | `#5CC8BC → #3AA99D` | Scan button fill |
| `warm` (decorative apricot) | `#EFA06B` | `#F2AE7E` | Reclaimable arc, warm bloom |
| `warmText` | `#9A4A12` | `#F4B58A` | Reclaimable labels |
| `success` / `warning` / `review` | `#1A7542` / `#8F5500` / `#B8352A` | `#57DB94` / `#F7BD4F` / `#FA7A6B` | Status |

Each color is an adaptive `ThemeSwatch`. `ThemeContrastTests` holds text tokens at ≥ 4.5:1 on `base`, `panel` and
`panelSecondary` in both modes, and the CTA fill at ≥ 3:1 (large text) against `onAccent`.

### Type scale (points before `DisplayScale`)

`display 44 bold rounded` (hero numbers) · `heroTitle 26 bold rounded` · `pageTitle 21 bold rounded` ·
`sectionTitle 16 semibold rounded` · `body 14 medium` · `caption 13 medium` · `micro 12 semibold` ·
`eyebrow 11 bold, tracking 1.1, uppercase`. Numbers use `.monospacedDigit()` so count-ups don't jitter.

### Spacing / radius / elevation

- Spacing: 4 · 8 · 12 · 16 · 24 · 32 · 48 (`xs…xxxl`); page gutters 28 × 22.
- Radius: 8 (controls) · 10 (rows/chips) · 12 (wells) · 16 (cards) · 24 (hero surfaces), all `.continuous`.
- Elevation: `subtle` = y 2 / r 6 at `shadowCard × 0.6`; `raised` = y 8 / r 16 (+ 1 px top highlight);
  `floating` = y 12 / r 28 (bottom action bar, hero CTA).

### Motion

| Token | Curve | Used for |
|---|---|---|
| `quick` | easeOut 0.18 s | Hover, press |
| `standard` | spring 0.38 / 0.86 | Selection, toggles |
| `gentle` | spring 0.55 / 0.88 | Hero entrance |
| `reveal` | spring 0.6 / 0.9 + 0.05 s stagger | Results cards |
| `countUp` | easeOut 1.1 s | Byte totals |
| `ringFill` | spring 1.1 / 0.9 | Disk/progress rings |
| `breathePeriod` | easeInOut 2.4 s each way, repeat | CTA halo while idle (`BreathingHalo`) |

Looping or travelling motion must go through `MotionPolicy` or `motionAwareAnimation`, which skip the animation when
**Reduce Motion** is on.

A loop on an idle screen is a Core Animation layer animation, never a SwiftUI `repeatForever`: SwiftUI redraws on the
main thread every frame, and the old blurred halo cost about 17 % CPU that way, even with the window covered.
`BreathingHalo` is one radial `CAGradientLayer` (no live blur) that the render server scales. It loops only while
`MotionPolicy.shouldLoop` allows it: window visible, app active, Reduce Motion off. Hover brightens it with one short
fade. The disk ring animates only when its share moves by half a percent of the disk, so the 30 s free-space poll does
not replay its spring. Budget: at most 1 % CPU on an idle tab.

## Shared parts

- Each `ScanCategory` has a `CategoryStyle` and each sidebar `AppDestination` a `DestinationStyle` (swatch + SF Symbol),
  drawn by `IconTile` (18/22/28/56 pt). Every page uses `PageHeader` with its destination's tile.
- The sidebar uses `SidebarMaterial` (`NSVisualEffectView`) with a faint accent tint, not a solid fill.

## Smart Scan screen

- **Start:** `DiskUsageRing` around the Scan button; the same ring counts finished checks while scanning.
- **Results:** `ScanSummaryHero` (selected size, and a button for what is left to review: it opens the category with the most
  unticked Review bytes and scrolls to it, drops an owner chip that hides it, and ticks nothing), diagnostics, then the category list,
  collapsed at first. The floating `CleanActionBar` has the one clean, for the selection, and the
  `Select` menu (`Safe Items`, `Nothing`). Nothing cleans an unticked row.
- **Owner chips** (`OwnerChipsBar`): `All`, then at most 5 big owners, largest first, then `Other`. The bar wraps onto a
  second line (`FlowLayout`) and never scrolls, so all chips, at most 7, stay visible. Big means at least 2 %
  of the `All` total and at least 100 MB (`OwnerChipFolding`, folded once per scan or exclusion from the unfiltered rows).
  `Other` is a normal filter: every owner below the line plus folders with no known owner, so `All` = big chips + `Other`.
  Its tooltip says what it holds. No owner big: no bar and no filter. A filter whose owner folds moves to `Other`, or to
  `All` when its rows are gone. A filter never changes ticks or what a clean takes. While it hides ticked items the
  action bar says `N selected · M outside {filter}`; the second part is a button back to `All`.
- **The clean opens its Review on the task screen** (`CleanTaskScreen`, [`task-screens.md`](../architecture/task-screens.md)):
  one closed card per category, biggest first, with what goes to the Trash above them and what is deleted for good pinned
  above the buttons. No default key on the destructive button. The Disk Analyzer tray's Review & Clean opens the same screen over its own page,
  with one open card of the tray's findings, each with its path.
- **Its Result is the same screen:** the headline as title, kept items one line per reason, and Undo, Open Trash and
  Clean the Rest in the footer. Clean the Rest opens a second Review and is off, with its reason, until the rescan is done.
- **Review picks** (`ReviewPicksBar`): chips above the rows of the open Projects category, in the owner chips' style, that
  wrap and never scroll. The lead label has the Review tag's colour; a ticked chip has `Fill.selected` and an accent check.
  Rules: [`project-dependency-reclaim.md`](../features/project-dependency-reclaim.md), "Review picks".
- **Long lists open in steps.** A category and its fold of small items draw 100 rows; `Show 100 more` (or the smaller
  rest) draws the next ones, until every row is on screen. A new scan starts at 100 again.
- **Big things first, little text.** Categories are listed by total size, largest first, `Size only` last, ties in
  category order; ticks never move one, an owner filter may. A header shows its total, `X of Y` only while partly ticked
  (VoiceOver always says what is selected). Only the warning categories show a subtitle (Site data, Old versions, Size
  only); the other lines are the header's tooltip and hint. A project row shows its activity or hold reason, its path
  in the tooltip, and on screen only when two rows share a title.
- **A category mark** covers every row in it, Review included, and has no checkbox when a click would do nothing.
- **After a clean or undo** the old rows are outdated (`areResultsOutdated`): `ScanDashboardViewModel.screen` is
  `.start`, which draws the rescan, until a scan finishes. The Result stays on the task screen above it. Cancelling that
  scan never brings the rows back. Cancelling any other rescan keeps the previous results and fetches the activity labels
  it dropped.

## Text

Page subtitles have at most 6 words, or are left out. One sentence per info line. Say "Trash + Undo" once per screen.
Details go into `.help` tooltips. Always keep: Review tags, hold reasons and counts, every task Review and in-place question,
the Review, only-copy, reinstall and left-out lines of the clean Review, and the Full Disk Access and scan-warning cards.

## Screenshots

`docs/design/screenshots/ui-wow/*.png`, rendered without screen-recording permission:

```bash
make build
PARE_SNAPSHOT_DIR=<new dir> PARE_SNAPSHOT_ONLY=01-,02-,03-,03b-,05b-,07- .build/debug/PareApp   # DEBUG builds only; quits when done
```

- Copy over only the pictures already in the folder. Run it outside the agent sandbox.
- `05b` lists the folder the app is started from: start it in a folder of invented files, never the repo or your home.
- A snapshot run stays off the desktop: no Dock icon, no activation, and the app's own window is ordered out. Scene
  windows sit far off screen.
- Scenes are in `Sources/PareApp/Debug/SnapshotRenderer.swift`, canned data in `SnapshotFixtures`; nothing is scanned or
  cleaned. The disk usage in the ring is the real startup volume.
- Materials are replaced with opaque fills, because offscreen capture can't blur. Committed PNGs have a reduced palette, so
  gradients show slight dithering that the app doesn't have.
