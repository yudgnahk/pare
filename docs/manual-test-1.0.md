# Manual test script — Pare 1.0 candidate

Replaces the script in the #79 PR body. Run it on the ad-hoc **DMG** build from the release page
(for example `Pare-1.0.0-rc.7-adhoc.dmg`), installed in `/Applications`. Do not use `make run-app`:
it signs differently and skips Gatekeeper.

Record for each step: pass/fail, scan time, Pare's memory, finding count, and a screenshot of anything odd.

## Prep (main account)

- **`lsof` works:** `/usr/sbin/lsof -p $$ >/dev/null && echo ok` prints `ok`.
- **Test cache** (an old, Safe cache folder):
  ```bash
  d=~/Library/Caches/com.example.pare-test
  mkdir -p "$d" && dd if=/dev/zero of="$d/blob.bin" bs=1m count=20
  touch -t 202610010000 "$d/blob.bin" "$d"
  ```
- **Test project** `~/pare-test/proj`: a git repo with `Package.swift`, an ignored `.build/`, a tracked
  file inside `build/`, and `.cache/go-build/` holding one file. Age it past the 7-day gate:
  `find .build .build/* -maxdepth 0 -exec touch -t 202610010000 {} +`.
- **Throwaway process:** `cp /bin/sleep /tmp/qtest-sleep && /tmp/qtest-sleep 3000 &`
- Step 6 cleans every Safe item on the Mac. Rebuildable caches (npm, Cargo, Homebrew and similar) are
  deleted for good and download again when needed; the rest goes to the Trash (Undo, History → Restore).
  Don't empty the Trash until the run is over.

## Steps

**0. Gatekeeper on a fresh user account.** Create a new standard user (System Settings → Users &
Groups), log in, and download the DMG **with a browser** (a copied file has no quarantine flag and
skips Gatekeeper). Check `xattr -p com.apple.quarantine ~/Downloads/Pare-*.dmg` prints a value, then
`shasum -a 256 --ignore-missing -c SHA256SUMS`. Drag Pare to Applications and open it.
*Expected:* macOS blocks it ("can't verify"); **Done** → System Settings → Privacy & Security →
**Open Anyway** → password → **Open**. Pare launches without crashing. Next launch opens directly.
Repeat steps 1–2 here, then return to the main account for the rest.

**1. Full Disk Access.** Before granting it, open Pare, look at the card, then run Smart Scan.
*Expected:* the card "Full Disk Access is off" appears with **Not Now**, and has no Rescan before the first scan.
Settings shows the same card without Not Now. While a clean, an uninstall, an Undo, a restore, a
Maintenance action or anything of Homebrew runs, the **Open …** button is off and its tooltip says, for example,
"Waiting for “Cleaning”. macOS quits Pare at the last step."

- *macOS 13 to 27.2:* the card says "Scans work without it, but miss some browser data, backups and other apps'
  files. Turn on Pare in the list, then reopen it." and has **Open Full Disk Access**, which opens that list. Remove any old Pare entry (**−**), add
  `/Applications/Pare.app` if it is not listed, turn it on, quit and reopen Pare.
- *macOS 27.3 and later:* the card says "Scans work without it, but miss some browser data, backups and other apps'
  files. macOS 27.3 needs five steps." and has **Show Steps**. The open card lists the steps below, **Open Privacy &
  Security** beside step 1, the line "Choose Folders gives Pare only the folders you pick." and **Hide Steps**. Follow the steps and
  compare every name in steps 2 to 5 with the real dialogs; report each difference.
  1. Open Privacy & Security, then Full Disk Access.
  2. Click +, then choose Pare in Applications.
  3. Click Bypass System Protections, not Choose Folders. Click OK for each of the three warnings.
  4. Click Turn On Full Disk Access, enter your password, click Modify Settings.
  5. Click Quit Now, then open Pare again.

  Before step 5, check once: quit Pare without granting and reopen it. The steps are open again.
  Run Pare once from another folder (for example Downloads): step 2 reads "Click +, then choose Pare (in ~/Downloads)."
  and **Show Pare in Finder** appears beside it.

Run Smart Scan without the grant: the scan works, and the card above the results now starts with the places it could
not read, for example "Couldn't read Chrome, Desktop and Downloads." (at most three names, then "and N more"). Click
**Not Now**: one warning line says the same, ending "without Full Disk Access." No line counts "locations".

After the grant the card is gone, the steps are closed, and protected Library locations show up after a rescan.
A place that is still unreadable then is named without asking for the grant again.

**2. Smart Scan.** Run Scan; watch Pare in Activity Monitor.
*Expected:* a warm scan takes about 12–15 s on a Mac with large Go, Node and browser caches (less with
few developer tools, up to 20 s when busy) and memory stays under about 250 MB. Results show in categories (App caches, Developer tools, …), all collapsed; diagnostics
sit under the hero; no Largest items card. The big number says "selected", with at most one line under it
("… more to review"). A scan that stops early says so. Rescan, then Cancel: the previous results and ticks stay.

**3. Rescan sees changes (#116).** Add a 10 MB file to the test cache folder and Rescan; then delete
it and Rescan again.
*Expected:* the folder's size goes up, then back down, within the same app session. `~`, `.app`
bundles and SDKs (`~/flutter`, conda) are not listed as projects; nested projects show only the
outermost one.

**4. Test project.**
*Expected:* the ignored `.build` is offered; `build/` with a tracked file is **not** offered; the
project's `.cache` holding `go-build` is **not** offered; Go's own caches are report-only. Advanced
items and diagnostics can't be ticked.

**5. Hot and held rows (#102, #103).** Write to any existing cache folder
(`touch ~/Library/Caches/<some-folder>/x`) and Rescan. Expand its category.
*Expected:* that row starts unticked and says "Written to recently", and **Select** → **Safe Items** and
its category checkbox leave it unticked. The bottom bar has **Select** and one **Clean …** button, no other menu. Click the checkbox of **Projects** or **App caches & logs**
until it ticks: Review rows are ticked too, but not a recent one, `dist` or `build`; the next click clears the category. Idle-project dependency folders (`node_modules`, `.venv`) are
Review, never pre-ticked, and a project whose only recent git activity is a `git fetch` counts as idle.

**6. Clean smoke test (#101).** Step 3 made the test folder look recently written, so age it again with
`touch -t 202610010000 ~/Library/Caches/com.example.pare-test/blob.bin ~/Library/Caches/com.example.pare-test` and Rescan.
Then make sure `com.example.pare-test` is listed as Safe, then choose **Select** → **Safe Items**,
press **Clean …**: the Review replaces the page. Read it and confirm. It says how many items are selected, what moves
to the Trash, and what is deleted for good above the buttons, then one closed card per category with its size.
*Expected:* the test folder goes to the Trash (it is not on the permanent list); the Result shows
the space freed and **Undo**. Done shows the rescan and no old rows; cancelling that rescan keeps them away.
The Result does **not** say "couldn't check if in use".
`log show --last 15m --predicate 'subsystem == "Pare" AND category == "cleanup"' | grep -c 'snapshot unavailable'`
prints `0`. **Undo** puts the folder back.

**7. Refused items show a reason.** Run `tail -f ~/Library/Caches/com.example.pare-test/blob.bin`
in Terminal and leave it running. Rescan, then **Select** → **Safe Items** and **Clean …** again.
*Expected:* the folder is still listed as Safe (not "came back"), and it stays. The Result says
"1 item skipped: in use."; click the line to see the folder and `tail`. Other reasons have their own
line. If something else was cleaned, History shows the same lines on that record. **Clean the Rest** is in the footer:
off with "Clean the Rest waits for “Scanning”." until the rescan and its labels are done. Stop `tail`, click it: a
Review titled "Clean the Rest" lists only the test folder, the ticks on the page are as before, and confirming moves
it to the Trash. Repeat, and `touch` the folder before clicking: the Review says "1 item left out: written to
recently." and has only Done. Repeat once more and cancel the rescan: the footer says "Scan again to clean the rest."

**8. Never ticked for you (#104, #105, #118).** With Chrome (or Edge/Brave/Arc) used for a
while, expand Site data. Browser disk caches are under App caches & logs: Safe for Chrome, Brave, Edge and Opera
(unticked when written to in the last 3 days), Review for Safari and Firefox.
*Expected:* `Service Worker` folders appear only as Review, stay unticked after **Select** → **Safe Items**,
and stay in place after the clean.
Nothing under `~/Library/Mobile Documents` (iCloud Drive) is listed. OpenCode data, Google identity
caches and the Docker VM disk (if present) can never be ticked.

**9. Processes tab.**
*Expected:* a process tree with Memory and CPU, each with a bar; CPU reads "—" for the first sample, then
numbers. A click on either header sorts by it. The health card shows a verdict, Memory, CPU and Swap with a short trend,
and one line for GPU and network (an unknown value reads "—"). "Many copies" chips appear when a process runs 2+ times, and clicking
one expands those branches.
macOS's own processes are hidden: the last line reads `macOS · … processes · … GB · …% CPU`. **Show** lists them and the count at the top
grows by as many; **Hide** takes them away and ticks stay. Hidden, a search for `trustd` still finds it.
Point at `qtest-sleep`: a checkbox and **Quit** appear and no number moves. Tick it → **Quit…**:
the bar at the bottom asks `Quit qtest-sleep?` and no window opens. Return, Esc, a click on another row and another tab each
cancel, and that click ticks and opens nothing. Double-click **Quit…**: it only asks. Then **Quit**: it exits, and the bar says
`Quit qtest-sleep` until **Done**.
Force quit: run `/bin/bash -c 'trap "" TERM; while :; do sleep 1; done' &`, search `bash` and **Quit** the row of that PID (in its
tooltip). After 5 s the bar turns red with `bash didn't quit`. **Cancel** leaves it running; asked again, only **Force Quit** ends it.
Ask a third time and click the waiting button now and then until the bar turns red: that click force quits nothing.
While something is ticked, Pare itself and, after **Show**, system processes (for example anything under `/usr/libexec`) show a lock whose tooltip gives
the reason ("Can't quit: Part of macOS.", "Can't quit: This is Pare."). With Paseo running, agents
show their project, and "Open in Paseo" under the pointer; they get a lock too ("Close it in Paseo.").
Keyboard, with Keyboard Navigation off and then on (System Settings → Keyboard): ⌘F, type `qtest`, Tab. *Expected:* a ring on a row, with its
checkbox and **Quit**. ⌘⌫ asks about it; letters and Space then change nothing, also not the search text; Return cancels and the ring
is back. ⌘F: Space and ⌘⌫ edit the text; Esc clears it. Tab again: ↑ ↓ move the ring and scroll it into view, above the bar at the bottom
too; → opens a branch, ← closes it and goes up to its parent; Space ticks; ↓ on the last row
reaches the macOS line, where Space shows its processes; on `Finder` Space does nothing and the row reads "Part of macOS.". ⌘⌫ asks about
the ticked rows; Esc cancels, Esc again unticks. Tab and ⇧Tab leave the list. Kill the process under the ring from Terminal: the ring goes to a
neighbour. With the ring shown the order stays; it sorts again after the focus leaves or another app is in front.
VoiceOver (⌘F5): a row is read as one element with its numbers and, if locked, the reason; its actions (VO-⌘-Space) hold everything the pointer
shows. ↑ ↓ in the list read the new row. A question and its result are read once; samples say nothing for a minute.
Suggestions: with memory under pressure or 4 GB of swap (open large apps until then), *Expected:* `Heavy, can quit` names
up to three apps of 500 MB or more that have no lock. **Select** ticks that app's row, scrolls to it and reads `Selected`;
no question opens, and a second click changes nothing. Quit the app from the Dock: its chip goes within a few seconds.
In the smallest window and with the largest text no chip is cut off.

**10. Maintenance → Vacuum SQLite Databases.** Open Mail and Safari, then run it. Quit Safari only and
run it again. Quit both and run it once more.
*Expected:* first "Nothing done" with "Skipped Mail and Safari: still open."; then "Partly done" with
"Skipped Mail: still open."; then "Done". (On a Mac that never used Mail, only Safari is named.)

Then run Restart Finder. *Expected:* it asks first ("Stops any copy in progress."); Return cancels. With Keyboard Navigation
off and then on, open the question again: Return and Esc each cancel.
Under Fix glitches, run the other four cards one by one. *Expected:* only Universal Clipboard asks first; each ends "Done", or
"Stopped" for Universal Clipboard or Input Menu. Notifications, the input menu, a paste from an iPhone and Space in Finder still work.

Left behind: open a downloaded `.dmg`, then Maintenance. Open a file from it and come back through another tab; close the file, come
back again and click **Eject**. *Expected:* "In use by …" without a button, then "Ejected"; the volume is gone from Finder and the
`.dmg` is still there. Run `ln -s /Applications/Gone.app/Contents/gone ~/.local/bin/pare-gone` and come back: `pare-gone` reads "Gone is
gone.", and **Show in Finder** selects the link. Click **Move to Trash**. *Expected:* it asks first; after the second click the row reads
"Moved to Trash". In History, **Restore** puts the link back (`ls -l ~/.local/bin/pare-gone`). Delete the link.

**11. History.** Open History after steps 6–7.
*Expected:* each real cleanup from this session is listed with its items; none carries a
**DRY RUN** tag (dry runs are no longer recorded). Expand the step 6 entry: **Restore** on an item
puts it back if it is still in the Trash. Empty the Trash and put a folder with the same name in it: the row then
says "Not in Trash" and that folder stays. Export as JSON and CSV both save a file. With the text at its
largest (⌘+), a click on **Export** still opens its menu, also with Keyboard Navigation on and Space on the button.

**12. Homebrew and App Manager.** Homebrew: preview `brew cleanup` (don't run it on your main Mac).
App Manager: uninstall a small throwaway app only.
*Expected:* the cleanup preview lists exactly what it will delete, and a run can be stopped.
On a spare Mac, open that preview, `brew upgrade` a formula in Terminal, then confirm: the list comes back with the old version
in it and "The list changed after you confirmed.", and nothing is gone yet.
On a spare Mac, upgrade a large cask and press Stop right after the log says "Removing App": the Result does not say
"Upgraded", names the missing app, and its `brew reinstall --cask --force …` command brings the app back.
Uninstall shows an app's files in groups: "Goes to the Trash", "Your choice", "Stays on this Mac". "Show paths" opens a
group and lets you untick each leftover; unticking one makes the group's box a dash and the choice "Custom", and a click on
the dash ticks the whole group again. Ticking a group never ticks a path of another group. "Background helper", "Shared
with related apps" and "Might belong to another app" (`<bundle-id>.*` items) start unticked under both choices. The last two
have no box of their own: with up to 5 paths they are open, with more they say "Choose…", each path has its own box and its
reason, and the line counts "1 of 3 ticked". "Remove found data" and "All apps" tick none of them, and VoiceOver reads the
reason with each path. System
LaunchAgents/LaunchDaemons are under "System files" with no tick; a running app is refused; a leftover held open by
`tail -f` is skipped with "In use by tail"; History lists the uninstall and **Restore** there puts it back: open Apps, and the app is listed again without a Refresh.
Uninstall replaces the Apps page: Esc and Back cancel the Review, go to another tab and back during the run and it is still there, and the Result stays until Done, also after one clean uninstall. Open a group, go to another tab and back: it is still open. The Result lists what was kept in the same groups, each with its reason and Show in Finder. While it runs, ⌘Q asks "Pare is still moving files" on that page (see 12b), and Clean, Undo, Restore, Run and Quit… on the other tabs are off with "Waiting for …".
Stop and Undo, with three throwaway apps: start the uninstall and click Stop during the first app. The button goes off, the footer reads "Stopping. Finishes the app it is on.", the first app is in the Trash and the other two read "Stopped before this app. Nothing was removed." and are still in /Applications. With one app there is no Stop. In the Result click Undo: the rows read "Putting back…", ⌘Q asks "Pare is still moving files", Return keeps Pare open, then the title reads "Put back N items", the app is in /Applications again with its leftovers, the Apps list shows it after Done (press Undo, then at once Quit and Continue on a refused app and Done: that app does not come back into the list), and History marks the record's items "Restored". Uninstall again, put a new copy of the app in /Applications, then Undo: the title reads "Put back X of N", the row says "A new copy is already there. The old one stays in the Trash.", nothing was overwritten, and after removing the copy a second Undo puts the old one back. Uninstall again, press Restore for it in History with the Result still open, then Undo in the Result: it reads "Already put back" and changes nothing. Uninstall again, empty the Trash, then Undo: every item reads "No longer in the Trash." and Undo is gone. Start a clean in Smart Scan while a Result is open: Undo is off and the footer names the clean. An app with a launch agent: after Undo its plist is back, the header says "Background items start again at your next login.", and `launchctl list` does not show it until then.
System files, with an app that installs a launch daemon or a privileged helper (a VPN or a disk tool on a spare Mac): the Review row reads "Has system files Pare can't move." and, when the app ships an uninstaller, names it with `Open Uninstaller`; the button opens that uninstaller and nothing else, and finding it opens nothing. Do not run it; uninstall with Pare. The Result lists the files in words, with "Running now" only on a daemon that `sudo launchctl print system/<label>` shows as `state = running`. A file another installed app uses reads "Also used by …. Leave it." and a `<bundle-id>.*` file Pare can't place reads "Might belong to another app. Check before you remove it."; press `Show in Finder` and check that neither is selected, and that there is one Finder window per folder. Move the selected files to the Trash and **write down Finder's exact prompt for a root-owned file** (it was not confirmed when this was built; if Finder refuses instead of asking, the step's words are wrong: report it). Come back to Pare: the rows read "Gone", the title "SYSTEM FILES REMOVED", and "Restart the Mac. The helper keeps running until then." shows only if the daemon was running. `Open` goes to Login Items & Extensions. Undo in the Result: the app is back, the row keeps only the warning, and the system files are still in the Trash (Put Back there). At no point does Pare itself ask for a password.
Also: a running app offers "Quit and Continue". Run a program from inside that app's bundle in Terminal at the same time: the app's row
says "… is using …. Quit … first.", and both the program and the app keep running. An App Store or pkg app says "Needs an administrator", and after moving it to the
Trash in Finder the Review asks "Clean leftovers of …?" and offers "Clean Leftovers", also when other apps in the Review still need an administrator (while Spotlight still indexes it says it can't tell, and moves nothing); a small cask offers "Remove From Homebrew" and `brew list --cask` no longer has it.
Update: `brew install --cask` an app, then Check Updates in Apps. On a row marked "brew" with an update, **Update** either says
"Homebrew has no newer version of … yet." and the row stays, or opens the upgrade Review with "Homebrew may quit open apps." After an
upgrade the row shows the new version; "Upgraded" never appears while the version is still the old one.
Move the app of another small cask from `/Applications` to `~/Applications` and open it there. Homebrew → Casks calls it orphaned;
**Clean up** then says "Quit … first." and the app stays open.
Open an editor installed as a small cask and type without saving. Homebrew → Casks → Leave Homebrew, tick "Quit the app if it is running": after
10 s Pare says it "didn't quit". Return cancels, and the app and your text are still there. Again with **Force Quit**: the app closes, stays in
Applications, and `brew list --cask` no longer has it.
Open the app of a small cask that has no `quit` step (`brew cat --cask <token>`), then Homebrew → Casks → Uninstall it with a second
cask: the Review says it is open, the Result keeps it with "… is open. Quit … first.", and the second one is gone.
With an outdated cask: open its Leave Homebrew Review, run `brew upgrade --cask <token>` in Terminal, then confirm in Pare. It stops with
"Homebrew changed … after Pare listed it.", the app opens, and `brew list --cask` still has it.
Copy any small app to `~/Library/Application Support/Pare/leaving/test/0/` and open Pare: it says it still has a copy, and
**Show in Finder** selects it. Delete the `test` folder and reopen Pare: no message.

**12b. Quitting while something runs.** No window or alert opens in any of these; the question is a card on the task's page.
- Homebrew: `brew install --cask` a large app, uninstall it in Pare and press ⌘Q from another tab. The window goes to Homebrew and asks
  "Homebrew is still working". Return keeps it running. ⌘Q twice shows one question. **Stop and Quit** shows "Stopping Homebrew",
  then Pare quits; `pgrep -fl brew` is empty. Again with **Don't Quit** while it stops: Pare stays open with the Result.
  On a spare Mac, upgrade a large cask and choose **Stop and Quit** right after "Removing App": Pare stays open with "Pare did not
  quit." and the Result has the `brew reinstall --cask --force …` command.
- Uninstall an app that Homebrew installed, press **Remove From Homebrew** in the Result and go to Maintenance and Smart Scan at once:
  their buttons are off with "Waiting for “Removing Homebrew's record”.", the Homebrew row is marked, and both end by themselves.
  Again with Done right after the click, on a cask whose `quit` step names an app that you open meanwhile: when it fails, a notice
  names the app and the reason. Open another app's uninstall Review at once: Uninstall is off and the footer says what it waits for.
- Leave Homebrew, at "didn't quit": ⌘Q, then Return. The force quit question is back and still open. ⌘Q and **Stop and Quit**: the app is
  still in Applications and `brew list --cask` still has it.
- A clean of several GB: ⌘Q, **Quit When Done**. Pare quits by itself when the clean ends; reopened, History lists the clean. Again with a
  file of it held open by `tail -f`: Pare stays open, says "Pare did not quit." and `Show` leads to the Result.
- An uninstall of an app with a file in `/Library/LaunchDaemons`, or of one that Homebrew installed: ⌘Q, **Quit When Done**. Pare stays
  open with "Pare did not quit.", and the Result still shows the steps for the system files or "Homebrew still lists this app."
- Windows, during a clean: close the window (⌘W) and press ⌘Q; minimise it and quit from the Dock; hide Pare (⌘H) and quit from the Dock.
  Each time one window comes up with the question, and only one.
- No window at all, on macOS 13 too: start a clean, press ⌘W, then right-click Pare in the Dock and choose **Quit**. A new window opens on
  the clean's page with the question. Choose **Quit When Done** in a clean that will keep something (`tail -f` as above) and press ⌘W again:
  when the clean ends, a window opens and says "Pare did not quit." Press ⌘W with nothing running and click Pare in the Dock: one window opens.
- Logout, during a clean: macOS says Pare interrupted the logout, and the question is there. Nothing is lost, and a second logout after the
  clean goes through. **Write down what macOS says and whether it waits.**
- Homebrew → Refresh, then ⌘Q at once: a notice at the bottom asks the same as the card. A restore of many items from History, then ⌘Q:
  "Pare is still restoring. Quit again when it is done.", which goes away by itself.
- Nothing running: ⌘Q quits at once, also with a Review or a Result open.

**12c. Clicks that come too soon.** With the window at its smallest size, tick only the test folder and double-click **Clean** on Smart
Scan's bar, on its lower half; then triple-click it, then click twice quickly while moving the pointer a little. *Expected:* each time the
Review opens and stays, nothing is cleaned. After a moment one click on the Review's button starts the clean. With VoiceOver on, its button
works as soon as you reach it.

**13. Opened from Finder; Disk Analyzer and Settings in light and dark.** Quit Pare, open it from
Applications and Scan. Switch appearance and visit every tab.
*Expected:* uv cache and Go caches (report-only) appear as they do from Terminal. Disk Analyzer only
adds items a Smart Scan finding covers, and every delete asks first. Listed caches
(npm, Homebrew and similar) are deleted for good, as in Smart Scan; the rest goes to the Trash.
Disk Analyzer opens with Home Folder, Macintosh HD (your disk's name) and Choose Folder…. Open the disk: the total is close to
the used space (not twice it), and other disks are listed without a size. Press Refresh, then Cancel: the measured list is back.
Select a video in Movies: "Pare only cleans what Smart Scan checked. Show in Finder to remove it yourself."; select System: only the first sentence.
No screen crashes or shows clipped text in either appearance.
⌘, opens the Settings page from any tab. Settings → Excluded paths → Manage… and Project scan paths → Manage… each replace the page; Esc and **‹ Settings** go back.
Open both from Smart Scan too: on the results, scroll down, tick a row and open a category, then open each page and press Esc: scroll position, ticks and open category are unchanged. In **Add Folder…**, ⌘, only beeps.
After a scan, add a folder with listed caches (for example `~/.npm`) in Excluded paths → **Add Folder…** (⇧⌘. shows hidden folders):
Smart Scan drops its rows and the total at once. Remove it again; the next scan lists it.

**14. Maintenance → Docker (#130, #141).** Needs Docker Desktop. Before you start, quit Docker
Desktop and Forget docker in Settings → Developer tools if it is confirmed.
- Open Maintenance. *Expected:* no Docker System Prune card.
- Start Docker Desktop and wait until it says it is running. Settings → Developer tools: docker reads
  "Not confirmed"; click **Confirm**, and it reads "Confirmed". Open another tab, then Maintenance
  again. *Expected:* the Docker System Prune card appears.
- Click **Run** on it. *Expected:* the card asks "Docker System Prune?" and says "Deletes stopped containers, unused networks, dangling
  images and build cache for good. Volumes stay.", then "Runs `docker system prune -f` on Docker context
  `desktop-linux`." (your current context, as `docker context show` prints it). Return cancels;
  so do Esc, **Cancel**, a click elsewhere on the page and another tab. A double click on **Run** only opens the question.
  Nothing is pruned.
- Quit Docker Desktop, open another tab, then Maintenance again. *Expected:* the Docker card is gone,
  with no error and no delay for the other cards.
- Start Docker Desktop and open Maintenance at once, while Docker is still starting. *Expected:* no
  Docker card, and the other actions still work. Once Docker says it is running, open another tab
  and then Maintenance: the card is back.

## Cleanup

Delete `~/pare-test`, `~/Library/Caches/com.example.pare-test`, `/tmp/qtest-sleep` and the test user,
and empty the Trash.
