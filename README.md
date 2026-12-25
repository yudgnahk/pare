# Pare

A safety-first disk cleanup app for macOS 13+, built for people who write code.

Pare finds caches, build output and leftovers you can safely reclaim, explains what each item is,
and cleans only what you choose. Caches that rebuild themselves are deleted at once; everything else goes to the Trash,
where you can undo it.

## What it does

- **Smart Scan**: 60 rules for app, browser, developer, AI tool and system caches, logs, installers, old app versions and leftovers. Each finding is marked Safe, Review or Advanced.
- **Familiar categories**: App caches, Communication, Developer tools, Projects, AI tools, Site data, Old versions and System, each with a line on what cleaning costs. Rows carry their app, project or tool name and icon, and owner chips filter them. Review rows and anything written or edited in the last 3 days start unticked.
- **Developer depth**: package manager caches (npm, pnpm, Yarn, Bun, Cargo, CocoaPods, SwiftPM, Homebrew), Xcode, JetBrains and VS Code leftovers, and dependency folders of projects you have stopped working on, checked against git before they are offered.
- **Diagnostics**: notes about problems Pare will not clean for you, such as heavy swap, memory pressure, files held open after deletion, or a launch agent stuck in a restart loop.
- **App Manager**: uninstall apps together with their leftovers, and check for updates.
- **Processes**: what is using memory and CPU, as a tree, with Quit.
- **Disk Analyzer**: browse what takes space, and send items to review.
- **Homebrew** and **Maintenance** tools, plus **History** to undo past cleanups.

## Safety model

- Only Safe items are selected for you. Review items need you to tick them; Advanced items are report-only.
- Every path is re-checked against the same policy at cleanup time, not just at scan time.
- Items in use by a running process are skipped.
- A fixed list of rebuildable caches (npm, Yarn, Cargo, Gradle, Homebrew, pip and similar) is deleted for good, so the
  space comes back at once. Everything else goes to the Trash, and History can put it back. Pare says which is which
  before you confirm.
- Maintenance and Homebrew actions such as `docker system prune` and `brew cleanup` run the tool's own command, skip the
  Trash and say so first.
- Some things are never touched: Docker's VM disk and volumes, Go's module and build caches, and
  your project folders themselves.

See [`docs/architecture/cleanup-safety.md`](docs/architecture/cleanup-safety.md) for the full model.

## Install

Download the latest `.dmg` from [Releases](https://github.com/yudgnahk/pare/releases), or use Homebrew:

```bash
brew tap yudgnahk/tap
brew trust yudgnahk/tap      # Homebrew 7+ only; older Homebrew skips this step
brew install --cask pare
```

Builds are universal: Apple silicon and Intel Macs, macOS 13 or later.

Current builds are **ad-hoc signed and not notarized**, so macOS blocks the first launch:

1. Open the app once and dismiss the warning.
2. Go to **System Settings → Privacy & Security**, find "Pare was blocked", click **Open Anyway**.
3. Grant **Full Disk Access** when Pare asks. Scans work without it, but miss some browser data, backups and other
   apps' files.

Only install builds from the official Releases page. See [`docs/distribution-adhoc.md`](docs/distribution-adhoc.md).

## Build from source

Requires macOS 13+ and Swift 5.9+ (Xcode or Command Line Tools).

```bash
make build      # compile
make run-app    # build, sign and launch the app
make test       # run tests (needs Xcode or a swift.org toolchain for XCTest)
make run PROFILE=developer   # command-line scan, for quick diagnostics
```

## License

Source code: [MIT](LICENSE). The Pare name, logo and icon are not covered by the license;
see [TRADEMARK.md](TRADEMARK.md). If you ship a fork, please give it a different name and icon.
