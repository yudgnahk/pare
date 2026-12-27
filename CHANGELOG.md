# Changelog

All notable changes to Pare are documented here.

---

## [1.0.0] — TODO(Kelvin): YYYY-MM-DD, fill in at tag time

Changes since `v1.0.0-rc.2`: #99–#146, except #123. Ad-hoc signed, not notarized (`docs/distribution-adhoc.md`).

### Added
- **Apps finds apps in suite folders** (Setapp, Adobe), and Apple's own apps stay hidden until you ask for them.
- Uninstall helps where it used to stop: an app only an administrator can move is handed to Finder and its leftovers cleaned after, a background extension can be asked to quit, and Homebrew's record of a removed app can go too. Privileged helper tools are shown, never moved.
- Check Updates reads current Sparkle feeds, skips betas and updates for a newer macOS, and says how many apps it could check.
- **Several apps can be uninstalled together**, each with Keep data (the default) or Remove found data, and one control for all. The result lists every leftover that was kept, and known data folders of common apps are shown. Shared or uncertain leftovers always need their own tick, one refused app doesn't stop the rest, and everything goes to the Trash (#145).
- Diagnostics also explain large files and database dumps, unfinished downloads, old browser versions, extra Go toolchains, AI models, idle home folders, large npm dependency folders and Docker's memory, each with one line on what to do. Pare never deletes them (#144).
- Disk Analyzer shows volumes it can't measure and unaccounted space at the disk root (#144).
- **Processes tab.** One card says whether the Mac is short of memory, swapping heavily, hot or busy, and which app is behind it, with short trends for memory, CPU and swap and one line for GPU and network. Below it your processes as a tree with Memory and CPU bars: sort by either, search by name or Paseo project, and see programs that run many times under "Many copies". While memory is short the card names up to three heavy apps you may quit; **Select** only ticks one. Paseo agents show their project, idle time and "Open in Paseo". Tick a process and choose Quit…: the bar at the bottom asks, and asks a second time before a Force Quit of anything still running after 5 s. System processes and Pare itself can't be quit, and Paseo agents close in Paseo (#106–#109).
- Smart Scan lists results in familiar categories (App caches, Communication, Developer tools, Projects, AI tools, Site data, Old versions, System) with owner chips under a one-line hero. Diagnostics sit under the hero (#100).
- Diagnostic: warns when iCloud uploads have been stuck on a full quota for 3+ days (#105).
- Install docs: the `brew trust yudgnahk/tap` step Homebrew 7 needs (#99).
- **VM and emulator disks in Diagnostics.** Lima, Colima, minikube and Podman machine disks, Android emulator devices, and Parallels, UTM and VMware Fusion VM bundles show their size and the owning tool's own delete command (or a Finder action for unregistered emulators). Pare never trashes them (#129).
- Diagnostics lists the five largest archives over 200 MB unchanged for 90+ days at the top of Downloads, with advice only (#129).
- History shows space moved to Trash this month and in total (#129).
- Keyboard: ⌘1–⌘7 switch sidebar tabs; ⌘F focuses search in Apps, Homebrew and Disk (#129). ⌘, opens Settings, and Esc closes the Excluded Paths and Project Scan Paths pages.
- Releases can be signed with a stable self-signed certificate, so Full Disk Access survives updates (`docs/distribution-selfsigned.md`). Off until a certificate is installed (#129).
- The sidebar shows which page is working: a spinner while Smart Scan scans, a clean runs, Maintenance runs an action, Homebrew updates its list or Disk Analyzer measures a large folder.
- **Commands left by removed apps can go to the Trash with one button** in Maintenance, only the links, restorable from History. For a link only an administrator may remove, Pare shows the Terminal line.

### Changed
- **One click on a category ticks all of it, Review rows included.** Left for their own tick: recent or unchecked rows, `dist` and `build`, installed tools and saved data, possible only copies, Site data and Old versions.
- **Processes hides macOS's own processes** behind one line with their count, memory and CPU, and names one that is busy. A search still finds them; Apple's apps stay listed.
- **Casks that need your password are listed apart before a Homebrew upgrade**, with the command for Terminal, and Pare doesn't start them. After a run each failed row says when it was the password or the download.
- **A Homebrew uninstall is reviewed on a page.** For each cask it names what Homebrew removes for good: the app, its background items when the cask has steps for them, and the leftovers of an unfinished upgrade. "Its data in your Library stays" is said only when the install receipt shows that apps are all the cask deletes; otherwise the page says that Pare can't list the rest. Removing only Homebrew's record has its own title and no "can't be undone". The warnings and the exact command stay in view, and the button has no Return shortcut. A request made while a Review waits is refused with a notice that leads back to it.
- **A Homebrew uninstall runs and reports on the same page.** After Confirm the page lists every cask or formula with its state, with Stop below and the log one click away; the log opens by itself when something fails. A command that ended is not called done until Pare has read Homebrew again. The Result says for each package whether it is uninstalled and, if not, why: its app is open, its app is installed again, or the run was stopped. A command that needs your password stays in view with Copy Command. You can go to another page meanwhile; the sidebar marks Homebrew, other work waits for the run, and the run waits for a clean, a restore or a Maintenance action. Until you close the Result, Homebrew starts nothing else and says why.
- **Adopting apps into Homebrew is reviewed and run on a page too.** The Review lists the apps Homebrew takes over and the ones that stay as they are, each with what Homebrew said; a line that says Homebrew may replace or refuse an app is a warning on its own row. The button stays off while Pare checks with Homebrew and when nothing can be adopted, and only the commands that will really run are shown. Coming back to the page or to Pare asks Homebrew again, and an app that changed after you confirmed is left alone and says so.
- **Leave Homebrew is reviewed and run on a page too.** The page says what is kept, what Homebrew does on the way, and has the tick "Quit the app if it is running". When the app does not quit, the question to force quit it is a card on that page: Cancel has Return and Esc, Force Quit needs a click, and the sidebar marks Homebrew while it waits. If Pare still holds a copy of the app afterwards, the Result says so above its buttons, with Show in Finder.
- **Old Versions & Downloads (`brew cleanup`) is a page too.** It lists what Homebrew would remove, with full paths and the total. Clean Up with Homebrew asks once more in the footer: "Deletes 6 items (~X). Not via the Trash." Return and Esc cancel, and Clean Up needs a click. Coming back to the page asks Homebrew for the list again. The run shows its log with Stop, and the Result says what was freed, or that it was stopped or failed. While the page is open, Homebrew starts nothing else and says why.
- **Updates in Apps have one screen.** "Update" on a row and the new "Update All" open the same Review. Apps from Homebrew are upgraded by Homebrew, with ticks and the exact commands; a cask that updates itself starts unticked in Update All. The others are listed under "You finish these" with the reason and one button: "Open App Store", or "Open <App>", which launches the app and says "Choose Check for Updates in its menu." A pinned app gets its sentence and no button. Pare no longer opens a download page, and it installs no update itself. When you come back to Pare, a row whose app now has the new version is marked "Updated"; the rest stay under "Still to do" in the result. An uninstall and an update never cover Apps at the same time: the second one says which to finish first.
- **The Smart Scan clean is reviewed and run on a page too.** The Review lists what is cleaned by category, the Result says what stayed and why, and "Clean the Rest" reviews again what was only in use, once the rescan is done.
- **A Homebrew upgrade is reviewed and run on a page too.** Upgrade, Upgrade All, Upgrade These, Upgrade Selected and Update in Apps open one Review: every package with a tick, its installed and new version, and "Open" beside a cask whose app is running. Upgrade All also lists the casks that update themselves, unticked. The commands are one click away and change with the ticks; they are the commands that run. The run shows which package Homebrew works on, and a package is called upgraded only after Pare has read Homebrew again. "Try Again" opens a new Review for the failures that can change; a cask that needs a repair or your password gets its command instead. A package that left Homebrew's list, or was pinned, leaves the Review, and nothing outside the list is ever upgraded.
- **Leave Homebrew looks at the app once more right before Homebrew uninstalls it.** An app opened while Pare copied it, or a process list Pare can't read, stops the leave with nothing changed.
- **The Leave Homebrew button shows its icon.** It used one that macOS does not have, so the button in the cask list was blank.
- A Homebrew run that did everything says so in its title ("Uninstalled vlc", "Adopted 3") instead of "Operation Completed".
- **Uninstall is a page.** It replaces the Apps page with a Review, the run and a Result that is always shown, also after one clean uninstall. The Review groups an app's files by what happens to them (goes to the Trash, your choice, stays on this Mac) with one tick per group and the paths one click away; the Result lists what was kept in the same groups. You can go to another page meanwhile; the sidebar marks Apps. While files move, other cleans, restores, Maintenance actions, Homebrew operations and process quits wait and say what they wait for, and Pare refuses to quit. The run lists every app with its state and can be stopped between two apps; an app that has started always finishes. The Result has Undo, which puts back everything this uninstall moved, says what could not come back and why, and never overwrites a new copy. Launch daemons and privileged helpers, which Pare never moves, get a guide: the Review offers the app's own uninstaller when one is found, and the Result shows which files are certainly the app's, selects only those in Finder, says which one is running and turns each row to "Gone" once you moved it.
- **Smart Scan is about six times faster on a large developer Mac** (81 s to 13 s measured). Folders are sized with bulk file-system calls and helper threads, and rules run side by side. Large caches that used to show "at least" a size now get the full one more often.
- **Rebuildable caches are deleted for good**, so the space comes back at once. Only a fixed list of package, toolchain, AI tool and browser component caches; everything else still goes to the Trash. The confirmation, the result card and History say which is which, and Undo covers what is in the Trash (#143, #145).
- **Browser caches are one item per profile and cache folder**, not one per file, so scans and cleans are faster and recent files are no longer refused. While a browser runs, its data stays and the result says which browser to quit.
- **Xcode DerivedData is one item per project and shared cache**, with its full size, so a clean never leaves half a project. Nothing there is cleaned while Xcode or an Xcode build runs, and the result says so. Projects built in the last 3 days start unticked. A folder there that Xcode did not make is Review, says so, and needs its own tick.
- Each Xcode archive is its own Review item, and its row says it may be your only copy of that build. Projects and archives with names like `LoginDemo` are listed too.
- **Quick Clean and Deep Clean are gone from the app.** A clean takes what is ticked and nothing else, so the bottom bar, the Review and the result agree. Quick Clean was Select → Safe Items plus the Clean button; Deep Clean took every Review item, ticked or not. The Select menu now reads Safe Items and Nothing.
- **A possible only copy needs its own tick**: Xcode archives and a device's last (or last encrypted) backup are never ticked by the Select menu or a category checkbox.
- **The Disk Analyzer names every possible only copy before a clean**, with the reason. Adding a parent folder leaves them out. Clean Selected repeats the reason too.
- Browser disk caches are listed under App caches & logs. "May sign you out" is only said of site data, where it is true.
- **Chrome, Brave, Edge and Opera disk caches are Safe.** They hold only what the browser downloads again, so the first page loads are slower and nobody is signed out. A cache written to in the last 3 days still starts unticked, a running browser still keeps its cache, and they go to the Trash. Safari and Firefox caches stay Review.
- **Smart Scan is shorter.** The "Where space goes" chart is gone, because it repeated the owner chips. Only owners with at least 2 % of the total and 100 MB get a chip, five at most; the rest share one "Other" chip, which replaces the "More…" menu. The bar is hidden when no owner is that big. The chip for developer tools reads "Dev tools".
- **The Smart Scan total says what it is**: "24,58 GB selected", with one line for what is left to review. With an owner chip active, the bottom bar counts the ticked items you do not see.
- A category mark is a full tick only when everything in it is selected, one size replaces "3,32 GB / 3,32 GB", and a category you can only tick row by row has no empty circle.
- **The clean's Review shows one card per category with its size**, and says "selected".
- **After a clean, the old rows are not shown again**: its Result stays until Done, and the page below scans again. Cancelling that scan keeps the Result and its Undo. Cancelling any other rescan keeps the previous results instead of going back to the start screen.
- A folder holding a path you excluded is no longer offered, because Pare always refused to clean it.
- Caches of Arc, Vivaldi, Chromium and Opera GX are kept while that browser runs, and a browser started by automation is recognised by its open profile.
- Browser history, cookies, sessions and Firefox profiles are no longer listed: Pare always refused to clean them.
- A device backup that was renewed after the scan, or became the device's only one, is kept. An unfinished newer backup no longer counts as a newer copy.
- Dependency folders holding a git, Mercurial, Subversion or Bazaar checkout, build folders holding a git worktree, pnpm stores that installed tools run from, and a Maven repository with artifacts that were not downloaded are kept. Coursier's cache is Review: it can hold installed JDKs.
- Package caches with tens of thousands of files, or with source files named like `keychain.rs`, are no longer refused (#143).
- **Old app versions** now include hidden staged copies (e.g. `.2026.10.05-…` beside `2026.09.18-…` in `~/.local/share/cursor-agent/versions`); a staged copy is never one of the two versions kept, and a folder with no live version offers none.
- **Old app versions** with a `current`/`latest` symlink beside them (e.g. `~/.local/share/devin/cli/_versions`) are now offered instead of skipped: the link's target is kept in addition to the newest two, and a link that resolves to no version offers nothing.
- **Old versions are Safe.** Old app versions kept side by side, and older copies of an app also installed in a newer version, are marked Safe and go to the Trash. Older app copies could not be cleaned before. Files inside an app that are only named like sign-in data no longer hold it back; real cookies, passwords and keychains still do. An older app copy counts only when the newer one is proven to work on this Mac: its minimum macOS, its processor type, an intact signature and, if downloaded, your approval to open it. A beta never replaces the stable app when its name says beta. A version that a command link or a launch agent uses is kept. Apple's apps, running apps and copies without that proof are only listed, never counted or ticked.
- Cleanup fails closed when the open-file check (`lsof`) is unavailable: folders, App Support and risky cache items are held back instead of trashed. A folder holding sign-in or app-state files is skipped whole (#101).
- Chromium `Service Worker` data (Chrome, Edge, Brave, Arc, Opera) is Review with a 3-day age gate; no clean path trashes it while it is labelled Safe, and the skip says why (#104, #118).
- iCloud Drive (`~/Library/Mobile Documents`, `CloudDocs`) is never cleaned and no longer searched for installers (#105).
- Smart Scan: categories start collapsed; the Largest items card is gone (activity labels, Exclude from Scans and reveal feedback moved to the rows); one clean button, for the selection (#120).
- Settings folders of older JetBrains versions are Review, not Safe: they can hold scratch files (#145).
- Shorter text on every screen (#110–#115, #119).
- Playwright, Cypress and Selenium browser downloads in `~/Library/Caches` are Review, not Safe, so they start unticked (#122).
- Restart Finder asks first, because it stops any copy in progress.
- Flush DNS is gone from Maintenance: clearing the system's DNS cache needs admin rights, so it could not do what it said.
- **A Maintenance action that did nothing says "Nothing done" and why**, for example when Mail and Safari are open or Pare lacks Full Disk Access. "Partly done" names what was skipped.
- Settings → Developer tools says "Not the real pnpm" when a file is another program, and "docker" no longer breaks over two lines.
- Memory and swap use memory units, as Activity Monitor does: a 16 GB Mac reads 16 GB, not 17.18. Disk sizes are unchanged.
- Smart Scan and Processes agree on heavy swap: both speak up from 4 GB. Smart Scan used to warn from 1 GB while Processes said "All normal."
- Docker System Prune names everything it deletes (stopped containers, unused networks, dangling images and build cache; never volumes), asks first and shows the exact command; it is hidden while Docker is not running (#129).
- The two "Docker Build Cache" actions from rc.4 are gone, because a `builder` alias in Docker's config.json can send `docker builder prune` to any CLI plugin (#141).
- Processes stop sampling while their window is minimised or covered, and each window samples on its own (#129).
- The Disk Analyzer sorts by size, largest first (#129).
- **The Disk Analyzer starts with one click**: Home Folder, your startup disk by its name, or Choose Folder…. Measuring can be cancelled, which goes back to the last folder. The Kind column hides while the details pane, which names the kind, is open.
- **Excluded Paths has Add Folder…**, so a folder can be excluded without finding it in a scan first. It leaves the results on screen at once, and a folder that can't be saved says so.
- Small grey text (bundle IDs, descriptions, paths, dates) in Apps, Homebrew, History and the Homebrew pages is easier to read in both appearances.
- Uninstall asks "Clean leftovers of …?" whenever no app will move, also with several apps selected.
- The Full Disk Access card says what to do: "Open Full Disk Access", then "Turn on Pare in the list, then reopen it." On macOS 27.3 and later it lists the five steps macOS now needs, with "Open Privacy & Security". It no longer offers Rescan before the first scan.
- The Full Disk Access card says what is true: "Scans work without it, but miss some browser data, backups and other apps' files." After a scan Pare names what it could not read, for example "Couldn't read Chrome, Desktop and Downloads.", in place of a count of locations. A browser profile or backup folder that macOS refuses is no longer skipped without a word.
- An item no scan rule covers now says "Pare only cleans what Smart Scan checked. Show in Finder to remove it yourself." The second sentence is left out for macOS files and for data Pare protects, such as VM disks.
- Uninstall opens at once and shows "Checking leftovers…"; Move to Trash waits until the check ends (#131).

### Fixed
- Dependency folders on an external disk follow that disk's own free space. macOS reports 0 there, which Pare took for a full
  disk, so its last check before cleaning accepted projects idle for 3 days instead of up to 14.
- **Homebrew's Upgrade All counts and upgrades the same packages.** Casks that update themselves have their own section and button, pinned casks are left alone, and the result says what was really upgraded, uninstalled or adopted. The Review says that Homebrew may also upgrade related packages.
- **The Disk Analyzer no longer counts the whole disk twice** when it measures the startup disk: macOS has a hidden folder there that leads back to the disk itself.
- Sizing a folder no longer waits for cloud folders whose contents are not on this Mac.
- **Quitting never cuts a clean, an uninstall or an Undo short.** ⌘Q or a logout shows the running task and asks: Keep Working, or Quit When Done. If something was kept or failed, Pare stays open so you can read it. A restore from History asks you to quit again when it is done.
- **Every Homebrew operation has a Stop button.** Stop ends the current command the way Ctrl-C does, says what was done and reloads the list. Quitting while Homebrew works asks on that page, and Stop and Quit waits for it to stop. Pare never quits while it still has to put an app back.
- **An upgrade that loses an app is never called a success.** Stopping Homebrew, or a failed rollback, can leave a cask's app missing or its upgrade unfinished. Pare checks the disk, says which and gives the command that repairs it. For an app that was gone before the upgrade it points to Clean up instead.
- **Update in Apps no longer says "Updated" when nothing changed.** For an app from Homebrew it now asks Homebrew first, says when Homebrew has no newer version yet, and otherwise opens the same Review as the Homebrew screen, which warns that open apps may be closed. An upgrade counts only when the app on disk was really replaced.
- **Quit and Continue ends only the app.** A program from inside the app that something else started, such as a `python3` job in Terminal that runs from Xcode, is left running, and Pare names it.
- Leftovers of an app that is gone stay when Pare can't read the list of installed apps, because the app may only have been moved.
- Check Updates no longer compares an App Store app with its iPhone version, or offers one that needs a newer macOS.
- Leave Homebrew says when Homebrew also quits open apps or removes the app's background items, and stops with "Quit X first." when Homebrew would end a running copy without asking.
- **Adopt offers only the cask that installs that app.** It used to match Chrome to another product, and Slack and Firefox to their beta and ESR casks. App Store apps and unclear matches are left out. The Review names the cask and says when Homebrew may replace the app, or when only the name matched.
- **Adopt needs Homebrew 7.0.13 or newer.** Older versions could delete the app for good when adopting it failed; Pare then says "Update Homebrew first."
- **Refresh on the Homebrew screen runs `brew update` first**, with a 3-minute limit and Stop. The screen shows when the list was last updated, and says so when it could not be. Opening the screen never runs it.
- Uninstalling from the Homebrew screen says that it skips the Trash and can't be undone, and when it may quit open apps or remove background items.
- **Removing Homebrew's record of a gone app never closes another copy of it.** Homebrew quits by app ID, wherever the app is, so Pare says "Quit X first." while one runs. "Removes only Homebrew's record" is said only where nothing else can go; when the app's login item goes too, Pare says so. Restore and Undo refuse to bring an app back while Homebrew works, because Homebrew could delete it for good.
- A cask that needs your password shows the command to run in Terminal, with Copy Command.
- Homebrew's bottom bar shows only with a selection, and an unknown last use is "—", not "Never".
- The Casks tab shows the installed version, not the newest one.
- A build folder inside a Go module cache under any name (`GOMODCACHE=$PWD/tmp/pkg/mod`) is no longer offered or trashed, and a folder holding a Go cache two levels down (`.cache/go/build`) is no longer offered as Safe (#125).
- A second scan in the same session no longer misses new files or lists deleted ones (#116).
- Recently written cache rows are unticked wherever they rank, not only in the top 40 (#103).
- A background `git fetch` no longer keeps an idle project "active" (#102).
- A `.cache/go-build` is never trashed, even inside a folder that holds it (#104, #118).
- A Go build or module cache under any name (e.g. a project's `tmp/.cache`) is recognised by its contents and never trashed (#122).
- App Manager refuses uninstall leftovers reached through a symlink (#101), and lists only installed apps; the Homebrew badge follows the install, not the name (#100).
- Dry runs are no longer recorded in History (#119).
- Exclusions match whole path components (excluding `com.spotify.client` no longer hides `com.spotify.client.helper`), and Exclude from Scans on a row excludes only that row's items, not its parent folder (#120).
- Processes: vitals no longer truncate; the quit bar no longer covers the last row and ignores repeat quits; near-equal processes keep a stable order; VoiceOver reaches row controls (#129).
- Totals cut short by sizing limits are marked "at least" on categories and tools; a cleanup spanning volumes no longer records a reclaim it could not measure (#129).
- History drops the "empty the Trash" hint once nothing from that cleanup is left in the Trash (#129).
- Icon-only buttons have VoiceOver labels; Maintenance cards have equal height (#129).
- A Podman disk is no longer matched by name to a machine whose config records a different disk, so its advice never names a live machine (#141).
- **The Result says why items were skipped**, one line per reason, with the items behind it. History shows the same for that clean.
- **History marks restored items and has Restore All**, for app uninstalls too. What stayed says why and can be tried again.
- Undo and Restore never overwrite or merge: if a new copy is already there, the old one stays in the Trash.
- Restore only takes the item Pare put in the Trash, not a later one with the same name. It waits until a running clean is done, and says when a disk isn't connected.
- History exported as JSON leaves out skipped items.
- A restored launch agent says it starts again at the next login.
- A skipped folder says "not ignored by git" only when git answered; otherwise "couldn't check with git".
- An item put back by Undo or History no longer counts as "came back".
- When an exclusion cannot be saved, the row stays and the app says so.

### Safety
- Check Updates stops reading an app's update feed after 5 MB and counts that app as not checked.
- **Leave Homebrew no longer force quits an app that is asking about unsaved changes.** It asks the app to quit, waits up to 10 s, and force quits only after you confirm a second time.
- Leave Homebrew could delete the app it promised to keep when Homebrew had renamed it, and Clean up could delete a live app shown as orphaned. Pare now follows Homebrew's install receipt, refuses unless every app is found and nothing else would be deleted, and keeps the staged copy when it can't be put back (#145). Pare does not quit before the app is back, and says at start when it still holds one.
- npx and `pnpm dlx` folders are Review and never deleted for good: a tool can keep your only copy of its data there (#143).
- An exclusion list that can't be read stops the cleanup instead of counting as empty (#143).
- Each permanent delete is written to History before it starts, and one that stops half-way is shown as unfinished (#143).
- Cleanup re-checks match cache locations as whole path components: a project's `tmp/`, a `GPUCache` or `ShaderCache` outside a browser profile, or a lookalike such as `pnpm-old` or `opencode-backup` is no longer cleanable (#128).
- Maintenance runs `docker` only from the copy confirmed in Settings → Developer tools; an unconfirmed or changed docker is never launched (#130).
- Maintenance runs no Docker plugin or alias: it detects Docker with `docker context inspect` and `docker version` under a 3 s timeout, never `docker info` (#141).
- Docker System Prune shows only when the current Docker context is a local `unix://` socket; the confirmation names the context, and the prune is refused if the context changed since (#141).
- Uninstall lists leftovers that hold virtual machines (UTM, Docker, nested `.utm`/`.pvm`/`.vmwarevm`) as report-only, and so are containers too large or unreadable to check; cleanup refuses a folder that holds a VM bundle (#129).
- VM homes (Lima, Colima, minikube, Podman, Android AVDs) and anything inside a VM bundle are never cleaned (#129).
- Return cancels the Docker prune, Clear History and Homebrew Clean Up questions; uninstall and Leave Homebrew have no Return shortcut (#129).

---

## [1.0.0-rc.2] — 2026-11-10

Release candidate `release/2026-10`: pull requests #37–#80 (#38–#69 via `integration/2026-10-07`, merged in #73).

### Release candidate fixes (2026-10-13)
- App Manager uninstall skips a leftover that another process has open and names the holder; with no open-file listing it removes nothing (#80).
- Opened from Finder, Pare still finds uv, pnpm, Go and git in Homebrew, `~/.local/bin`, `~/.cargo/bin` and the pnpm/Volta/mise/asdf folders (#80).
- Old-version cleanup never touches never-clean paths and says why a version was kept; diagnostics no longer change cleanable findings during deduplication; a cut-short Go cache keeps its "at least" (#80).
- Project discovery keeps only the outermost project folder at any depth, and tidies roots already saved; excluding a root no longer hides the projects inside it (#77).
- Smart Scan: warm full scan ~35 s → about 5–7 s on an idle Mac (release build) and peak memory ~700 MB → ~130 MB. Listing-only walks read directories with `readdir`, the Go build- and module-cache sizes are remembered, and project discovery skips `$HOME`, app bundles, SDKs and toolchain trees (#71, #76). Results appear without the post-scan stall (#37).
- App Manager uninstall matches leftovers on bundle-ID boundaries (uninstalling Chrome no longer touches Chrome Canary), only reports system launchd jobs, unloads user launch agents before trashing them, and records the uninstall in History so it can be undone (#75).
- A folder holding a report-only finding or a never-clean location is never trashed as a whole (#72).
- The git ignore check has a 20 s total deadline and fails closed (#72), and a scan now says when git couldn't check a build folder; tiny-file queues have a 20 s deadline (#74).
- Homebrew commands run with `HOMEBREW_NO_AUTOREMOVE=1`, so cleanup, uninstall and upgrade never remove formulae the preview did not show; brew runs time out and can be stopped (#74).
- Version managers (fnm, proto, rye, juliaup, swiftly…) and pinned/aliased versions are never offered as old versions (#74).
- The in-use check decodes lsof's `\xNN` escapes, so non-ASCII paths are recognised as open (#74).
- `make release-adhoc` builds an ad-hoc signed `Pare.app`, zip, DMG and SHA256SUMS without an Apple Developer account (#70); see `docs/distribution-adhoc.md`.

### Safety
- Build, `dist` and `target` folders are reclaimed only when git ignores them and tracks nothing inside, checked again at cleanup time (#41).
- Go build and module caches are reported as a working set and never cleaned; Go trims them itself (#46).
- The Launch Services rebuild is gone, and orphaned launch agents are report-only (#47).
- Database maintenance vacuums SQLite safely: integrity check first, WAL truncated, enough free space required, apps that own the database must be quit (#48).
- OpenCode sessions, database and credentials, and Google identity caches, are never cleaned (#49).
- Cleanup skips anything another process has open, and says so when the open-file check is unavailable (#50).
- Caches that grow straight back after cleaning are no longer proposed for Quick Clean (#63).
- PareCore resources load without crashing when the bundle is misplaced; one locked database no longer stops the rest of maintenance; dev builds keep Full Disk Access across rebuilds (#42).

### Scan coverage
- Package-manager and toolchain trees (Go modules, Cargo, pub cache, Flutter SDKs, runner toolchains) no longer count as projects (#38).
- Totals count each path once when rules overlap; the CLI no longer lists Chrome IndexedDB twice (#39).
- A scan that hits its time limit says which part is incomplete instead of reporting nothing (#40).
- SwiftPM `.build` and other hidden build caches are reclaimed when their project manifest sits beside them (#44).
- Project discovery refreshes daily or on Rescan, and finds Node, Flutter and PHP projects (#45).
- Old upgrade backups are offered for review once the app has moved on (#56).
- Old app versions kept side by side are offered for review; the newest two and any running version are kept (#57).
- Folder sizing has a deadline; slow folders show "at least" instead of a guess (#58).
- Abandoned Codex marketplace staging folders can be cleaned while Codex is not running (#59).
- pnpm store versions the current pnpm no longer uses are offered for review (#61).
- Dependency folders (`node_modules`, `venv`, `.venv`, `.bundle`) of idle projects: offered for review in the developer profile (#69, #78), never pre-selected. Needs a lockfile, git-ignore evidence, an idle project and an in-use check; a `venv` without a lockfile is not reported, and Pare never writes into a project.

### Diagnostics
- Deleted-but-open files and swap usage are explained, with how to get the space back (#51).
- Crash loops and runaway logs are reported, explain-only (#52).
- Pare says when the Mac recently ran out of memory and which process was largest (#53).
- Launch agents stuck in a restart loop are flagged (#55).
- Folders full of tiny files that waste disk blocks are explained (#62).

### App
- After a cleanup, the estimate is shown next to how much space the disk actually gained, with an empty-the-Trash hint (#54).
- The sidebar disk meter shows purgeable space, swap and APFS local snapshots (#60).
- The Homebrew tab previews `brew cleanup` and runs it after confirmation (#64).
- Smart Scan says what grew since the last complete scan (#66).
- The largest cache items show how recently they were written; display only (#67).

### Docs
- The reference cleanup tool is described neutrally (#43); changelog (#65); product decisions recorded in `docs/architecture` and `docs/features` (#68).

### Notes
- `FileSystemUtils.directorySize` counts hidden files on purpose (it no longer skips them), so project and cache sizes include dot-files such as `node_modules/.pnpm`.

---

## Pre-release baseline — 2026-06-29

Feature set before the release candidates; never tagged. Entries above supersede it where they differ.

### Scan Rules (36 unique rules in `RuleCatalog.all`)

**Baseline — runs for every user**
- User Caches — `~/Library/Caches/` (3-day age gate)
- Temporary Files — `~/Library/Caches/TemporaryItems/` and system temp dirs
- Logs & Crash Reports — `~/Library/Logs/` and `DiagnosticReports/` (1-day gate)
- Browser Caches — Chrome, Safari, Firefox, Brave, Edge, Arc, Opera render caches
- Browser Extended Artifacts — GPU/shader caches (safe) and session/storage data (review)
- Browser Personal Data — history, cookies, form data across all major browsers (30-day gate)
- Installer Files — `.dmg`, `.pkg`, `.iso`, `.xip` and installer ZIPs in Downloads/Desktop/iCloud Drive (7-day gate)
- Stale App Versions — detects duplicate `.app` bundles by bundle ID; flags older copies
- Project Artifacts — `node_modules/`, `target/`, `venv/`, `dist/`, and 10 other patterns in user project trees (7-day gate)
- iOS / iPadOS Backups — groups by device; flags old or redundant backups (30-day gate)
- Productivity App Caches — Slack, Zoom, Google Drive FS, Dropbox, Teams, OneDrive, Office caches; Zoom recordings flagged as review (3-day / 30-day gates)
- Orphaned Launch Agents — plists in `~/Library/LaunchAgents/` whose binary no longer exists (30-day gate)

**Developer profile — adds above plus**
- Xcode DerivedData, Archives, Simulator Caches
- VS Code caches, duplicate extensions, stale workspace storage
- JetBrains caches, stale IDE versions (90-day gate), review-required state
- Docker Desktop logs + VM disk image visibility
- AI Tool Caches — Cursor, Claude, Windsurf, GitHub Copilot, Continue, Tabnine
- Homebrew download cache
- Polyglot package manager caches — pip/Poetry/uv, gem/Bundler/rbenv, Gradle/Maven/Ivy2, Cargo/rustup, Go module cache
- Project Artifacts v2 — Spotlight-discovered project roots with opt-out checkboxes
- Wrong-platform binaries — Windows/Linux executables in Downloads and JetBrains plugin trees

**Designer profile** — adds Adobe and Figma caches + render preview review items

**Video builder profile** — adds Final Cut Pro, Premiere, After Effects, DaVinci Resolve caches

### App Features

- **Scan dashboard** — unified scan across all categories; Quick Clean (safe-only), Deep Clean (safe + review with confirmation); per-rule progress (title + index/count); force-rescan
- **Full Disk Access coaching** — detects likely missing FDA; Settings status + empty-scan guidance with System Settings deep link
- **Metrics** — total reclaimable space, per-category summary cards, large file breakdown (≥ 50 MB), by-tool attribution with top 10 files per app
- **Project scan paths** — manual project roots for artifact purge; Spotlight discovery for Project Artifacts v2 (managed via Settings / discovery store)
- **Device Backups card** — shows each stale backup with device name, iOS version, size, and date
- **App Manager** — full app inventory with size/install date/last-used; update detection (Sparkle + MAS); uninstaller with leftover scan; Homebrew cask detection
- **Homebrew Manager** — formulae, casks, outdated packages with streaming upgrade log; Migrate tab matches installed apps to Homebrew casks
- **Disk Analyzer** — async tree scan (depth 4, top 50 per node); proportional size bars; Reveal in Finder / Move to Trash on hover
- **Maintenance tab** — five one-shot system actions with live streaming log: Flush DNS, Rebuild Launch Services, Restart Finder, Vacuum SQLite databases (Mail/Safari/Messages), Docker System Prune (shown only when Docker daemon is running)
- **History / Audit log** — complete record of every cleanup run; expandable per-item detail; export as JSON or CSV
- **Exclusion list** — prefix or exact-path exclusions; persisted across launches

### Safety model

- Three risk levels: **Safe** (auto-clean), **Review** (confirm before clean), **Advanced** (detect-only; never deleted — e.g. Docker VM disk image)
- Every path is re-verified by `ScanPolicy` at cleanup time as a belt-and-suspenders check
- Minimum age gates per category prevent flagging files that are actively in use
- All cleanup uses `FileManager.trashItem` — nothing is permanently deleted; full undo via History tab
- `CleanupTransaction` records persisted to `~/Library/Application Support/Pare/transactions/`

### Distribution

- Requires macOS 13 Ventura or later
- Universal binary (Apple Silicon + Intel)
- Distributed as a direct-download `.dmg` (ad-hoc signed until a Developer ID is in place; not yet notarized) (no Mac App Store — sandboxing is incompatible with full-disk scanning)
- Full Disk Access recommended: grant in System Settings → Privacy & Security → Full Disk Access
