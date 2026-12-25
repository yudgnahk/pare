# Phase 6 — Developer Ecosystem Breadth

Polyglot package-manager caches, Spotlight project discovery, and project artifacts.

## Package-manager caches

All `.safe` unless noted; the installed runtimes and binaries next to them are never touched.

| Rule | Targets | Never touched |
|---|---|---|
| `PythonCachesRule` | `~/Library/Caches/pip`, `~/Library/Caches/pypoetry/{cache,artifacts}`, `~/.pyenv/cache` | Poetry's `virtualenvs`, `~/.pyenv/versions`, `site-packages` |
| `UvCacheRule` | every uv cache root, `.advanced` (see below) | — |
| `RubyCachesRule` | `~/.gem/ruby/*/cache`, `~/.bundle/cache`, `~/.rbenv/cache` | `~/.gem/ruby/*/gems`, `~/.rbenv/versions` |
| `JavaBuildCachesRule` | `~/.gradle/caches`, `~/.gradle/wrapper/dists`, `~/.ivy2/cache`; `~/.m2/repository` is `.review` | — |
| `RustCachesRule` | `~/.cargo/registry/{cache,src}`, `~/.cargo/git/{db,checkouts}`, `~/.rustup/downloads` | `~/.cargo/bin`, `~/.rustup/toolchains` |
| `GoCachesRule` | `~/Library/Caches/go-build`, `~/go/pkg/mod`, report-only (see below) | always never-clean |
| `PnpmOldStoreRule` | old pnpm stores, `.review`: [old-versions.md](old-versions.md) | the active store |

- Reported as **whole folders with no age gate**, because the big ones are always in use: npm's `_cacache`, Yarn, pnpm,
  CocoaPods, SwiftPM, Bun, Cargo, rustup downloads, Homebrew and AI tool caches such as OpenCode.
- `~/.npm/_npx` and pnpm's cache while it holds `dlx` installs are `.review` and Trash-only: a tool run from there can keep
  your only copy of its data beside its code (`ScanPolicy.holdsInstalledTools`).
- Which of these are deleted for good: `ScanPolicy.permanentlyDeletableCachePaths`, see
  [cleanup-safety.md](../architecture/cleanup-safety.md).

`~/.m2/repository` is `.review`. While it holds artifacts that were not downloaded it is size only and `CleanupEngine` keeps
it, because they may be the only copy. The signs: a `maven-metadata-local.xml` (`mvn install`, `publishToMavenLocal`), or a
version folder with a `.pom` and no `_remote.repositories` beside it (`sbt publishM2` before 2.1). Maven 3 writes that record
for every download; a repository with Maven 2 downloads looks the same and is kept too.

## uv

Report-only (`.advanced`): uv must clean its own cache to respect its locks. Reclaim will come as a native
`uv cache prune` action ([roadmap](../roadmap.md)).

- `CacheRootResolver` looks in the platform cache folder, `XDG_CACHE_HOME` (absolute only, else `~/.cache`, where Homebrew's
  uv keeps it), `UV_CACHE_DIR` and `uv cache dir` (confirmed uv only). One finding per physical folder.
- It rejects dangerous roots (`/`, direct children of `/`, bare home, bare `~/Library`) and checks the tool's output (one
  absolute line, no NUL, bounded length).
- `~/.cache/uv` is deliberately **not** in `developerPackageCacheMarkers` or `reconstructibleCachePathMarkers`, and
  `PythonCachesRule` and `UserCachesRule` skip uv, so no `.safe` finding can report it a second time.
- `ToolCacheDescriptor` also describes pip, Poetry and pyenv; only uv uses it so far.

## Go caches

A working set, not waste: `GOCACHE` and the whole `GOMODCACHE` are `.advanced` with
`FindingAnnotation.workingSet(selfTrimDays:)` (Go trims the build cache after 5 days, the module cache never).

- `ScanPolicy.isNeverCleanPath` refuses both trees anywhere, plus the places `go env` reports (`GoCacheLocations`,
  confirmed go only, resolved once).
- A Go cache under another name is found by its content (`ScanPolicy.isGoCacheLayout`: the first line of Go's build-cache
  README, or a `cache/download` folder). `ProjectArtifactsRule` never reports or enters a folder that is one, sits in one
  or holds one within two levels. The engine refuses it, and the walk before a removal catches deeper ones.
- Old toolchains in the module cache are only explained: [diagnostics.md](diagnostics.md).

## Folders in `Library/Caches` that are not plain caches

`ScanPolicy.reviewRequiredUserCacheFolders` lists them by exact name, directly under `Library/Caches`. `UserCachesRule`
labels them, and the engine refuses a `.safe` label at or under them (`requiresReview`).

- `.review`: test browsers (Playwright, Cypress, Selenium), downloaded models, installed packages (PDM, renv, Coursier) and
  saved data (Deno).
- `.advanced`, size only: `JetBrains` (Local History) and `ms-playwright-mcp` (signed-in profiles).
- Never-clean: macOS daemon state (`neverCleanUserCacheFolderNames`) and Poetry's folder except `cache` and `artifacts`
  (`isProtectedPoetryPath`).

## Xcode

- **DerivedData** is one finding per folder (`ScanPolicy+Xcode.swift`). Projects (`<Name>-<28 letters>`) and Xcode's four
  shared caches (`ModuleCache`, `SDKStatCaches`, `SymbolCache`, `CompilationCache`, with or without `.noindex`) are
  `.safe`. Any other name is `.review` and a possible only copy.
- **Archives** are one `.review` finding per `.xcarchive`, up to three levels down. The row says it may be the only copy.
- **Simulators:** only `CoreSimulator/Caches`, never `Devices`.
- DerivedData folders get their activity label before other caches, so recently built projects start unticked.
- The reasons, and what happens while Xcode runs: [cleanup-safety.md](../architecture/cleanup-safety.md).

## Files for other platforms: `WrongPlatformBinariesRule` (`.safe`)

- Windows and Linux installers and programs of at least 512 KB directly in `~/Downloads`.
- Whole native folders (`win32/`, `linux-arm64/`, …) in npm, Yarn, pnpm and Bun installs, VS Code, Cursor and Windsurf
  extensions, and JetBrains. `win32` or `linux` alone needs a macOS folder beside it, except in JetBrains plugins; names
  such as `win32-x64` always match.
- Not scanned inside package caches that are reported whole, and `PackageManagerCachesRule` skips these folders, so
  nothing counts twice. They have no age gate: they can't run on macOS.

## Project discovery — `ProjectRootDiscovery`

- Spotlight (`NSMetadataQuery`, home scope, 10 s timeout, partial results kept) looks for signal
  files: `Package.swift`, `Cargo.toml`, `go.mod`, `pyproject.toml`, `setup.py`, `Gemfile`, `pom.xml`,
  `build.gradle(.kts)`, `package.json`, `pubspec.yaml`, `composer.json`, `Package.resolved`.
- `*.xcodeproj` is not a signal: Xcode creates them inside DerivedData. Spotlight does not index `.git`.
- Paths through `Library`, `System`, `Applications`, `node_modules`, `vendor`, venvs, Trash,
  `site-packages`, `go/pkg/mod`, `.pub-cache`, Cargo registry and git, `fvm/versions` and runner
  toolchains (`_work/_tool`) are dropped.
- Nested roots collapse into the outermost one at any depth (component-wise: `/a/proj-2` is not inside `/a/proj`).
  Roots already in `project-roots.json` are collapsed the same way on the next discovery. A root the user
  excluded never swallows the roots inside it, and manual roots neither swallow nor are removed: the rule's
  walk already skips a discovered root it reaches within depth 8, and a deeper one stays scanned.
- **Decision (maintainer, 2026-10-13):** keep `package.json` as a signal, but keep only outermost
  project folders: drop every hit inside `node_modules` and every root inside another discovered
  root, at any depth. Switching to lockfiles was rejected because it misses lockfile-less projects.
  On 2026-10-07, 1,875 of 2,080 `package.json` hits were inside `node_modules` (`mdfind` 0.5 s).
- Roots persist in `~/Library/Application Support/Pare/project-roots.json`, refresh every 24 h or on
  Rescan, and can be unchecked or added by hand in the Project Roots card.

## Project artifacts — `ProjectArtifactsRule`

Walks confirmed roots (depth 8) and reports whole folders, never descending into a match:
`__pycache__`, `.cache`, `.parcel-cache`, `.turbo`, `.nx`, `.next`, `.nuxt`, `.gradle`, `.pytest_cache`,
`.mypy_cache`, `.ruff_cache`, `.tox`, `.eggs`, `target`, `build`, `dist`, `coverage`, and the hidden
caches below.

- **7-day age gate** on the newest of the folder and its direct children, since builds rewrite files inside (e.g. `.build/build.db`).
- **`build`, `dist`, `target`, `coverage` need git evidence**: ignored and nothing tracked inside,
  checked with one git query per scan and again at cleanup. `build` and `dist` stay `.review`
  because some projects commit release output.
- **Hidden caches need their manifest beside them**: `.build` (`Package.swift`), `.dart_tool`
  (`pubspec.yaml`), `.angular` (`angular.json`), `.svelte-kit` / `.vite` / `.expo` (`package.json`),
  `.serverless` (`serverless.*`). `.swiftpm` (committed schemes) and `.terraform` (backend state) are
  deliberately absent.
- Dependency folders (`node_modules`, `venv`, `.venv`, `.bundle`) are not artifacts. They have their
  own rule: [project-dependency-reclaim.md](project-dependency-reclaim.md).
