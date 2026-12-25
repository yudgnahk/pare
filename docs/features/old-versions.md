# Old versions, upgrade backups and leftovers

Rules that offer something a newer copy has replaced. Each kind passes cleanup only through its own `ScanPolicy`
predicate, never through the general allow-lists ([cleanup-safety.md](../architecture/cleanup-safety.md), step 6).
Everything here goes to the Trash. Older copies of whole apps are in [app-manager.md](app-manager.md).

## Old app versions: `VersionSiblingsRule` (`.safe`)

Offers all but the newest two of at least three version-named sibling folders, for example `releases/0.9.0-…`.

- **It must be an install.** `ScanPolicy.isVersionInstall` needs a Mach-O executable or an `.app` within two levels, and no
  user data (`saves`, `worlds`, `instances`, `profiles`, `Documents`, `*.db`, `*.sqlite`) in or above it. A parent
  folder's name is never evidence, so installs made only of scripts are not offered.
- **A running version stays.** `CleanupEngine` checks again, and refuses without a process list or an open-file listing.
- **A linked version stays** (`CommandLinkSources`): one that a symlink in `~/.local/bin`, `~/bin`, `/usr/local/bin`,
  `/opt/homebrew/bin`, a `bin` folder beside or one level above it, or a path in a user LaunchAgent leads to. An
  unreadable folder, link or agent refuses all of them. Old app copies use the same check.
- **`current` and `latest` links** beside the versions keep their target in addition to the newest two
  (`versionSiblingLiveLinkTargets`). A link that leads to no version offers nothing. Alias links in the grandparent folder
  pin the whole group.
- **Staged copies** (`.2026.10.05-…`, `VersionedName.isStaged`) belong to the same family. They are offered beside at least
  one live install and never count among the versions kept.

## Upgrade backups: `StaleUpgradeBackupsRule` (`.review`, never `.safe`)

Walks home dot folders and `~/Library/Application Support/*` (depth 4, 20k entries) for names with a whole `backup`,
`bak`, `upgrade`, `migrat*` or `schema` word plus a version or timestamp. `ScanPolicy.isReclaimableUpgradeBackup` needs
all of: at least 30 days old, a live sibling written after it, and a newer backup of the same store, so the newest is
always kept. The engine lets backup-named paths through only that predicate.

## JetBrains settings folders: `JetBrainsStaleVersionRule` (`.review`)

Settings of an older IDE version can hold scratch files the user wrote, and the IDE may still be in use. The 90-day age
uses `ScanPolicy.effectiveAgeDate`, because a JetBrains migration sets the old folder's date to today.

## Old pnpm stores: `PnpmOldStoreRule` (`.review`, developer)

Asks the confirmed pnpm for `pnpm store path` (`…/store/v<N>`) and offers sibling `v<M>` folders with M < N, whole. A store
whose `links/` holds installed packages is kept, because global tools run from there. With no confirmed pnpm nothing is
reported. The engine asks pnpm again per batch (unknown = refuse) and lets store paths through only
`ScanPolicy.isReclaimableOldPnpmStore`.

## Codex staging leftovers: `CodexStagingRule` (`.safe`)

Reports direct children of exactly `~/.codex/.tmp/bundled-marketplaces` and `~/.codex/.tmp/marketplaces/.staging` named
`openai-bundled.staging-*`, `marketplace-upgrade-*` or `marketplace-add-*`, never `marketplace-backup-*`. They must be
untouched for 30 days and not symlinks, and nothing is offered while Codex or ChatGPT runs. The engine repeats both checks
(`ScanPolicy.isReclaimableCodexStagingEntry`) and never trashes one of the two roots.
