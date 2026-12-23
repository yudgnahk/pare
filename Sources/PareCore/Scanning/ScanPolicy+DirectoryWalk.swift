import Foundation

// MARK: - Walk of a folder before it is removed

extension ScanPolicy {

    /// Entry/time budgets for the walk under a directory finding.
    public static let directorySensitiveWalkEntryBudget = 10_000
    public static let directorySensitiveWalkTimeBudget: TimeInterval = 2.0

    /// Budgets for `sourceNamedCachePaths`: about five times a real 45,000-entry Cargo source cache, walked in under 5 s.
    public static let sourceNamedCacheWalkEntryBudget = 250_000
    public static let sourceNamedCacheWalkTimeBudget: TimeInterval = 30.0

    /// Budgets for proven project folders and old pnpm stores: six times the largest of 130 real ones (39,000 entries).
    public static let provenFolderWalkEntryBudget = 250_000
    public static let provenFolderWalkTimeBudget: TimeInterval = 30.0

    /// Budgets for one device backup, which holds a file per photo and message attachment.
    public static let deviceBackupWalkEntryBudget = 1_000_000
    public static let deviceBackupWalkTimeBudget: TimeInterval = 120.0

    /// Budgets for `isRebuildableBrowserCache` folders: five times a real 50,600-entry Chrome cache.
    public static let browserCacheWalkEntryBudget = 250_000
    public static let browserCacheWalkTimeBudget: TimeInterval = 30.0

    /// Budgets for a proven old app copy: six times the largest of 30 real apps (7,700 entries).
    public static let oldAppCopyWalkEntryBudget = 50_000
    public static let oldAppCopyWalkTimeBudget: TimeInterval = 10.0

    /// Home-relative package and toolchain downloads. `~/.npm/_npx` and pnpm's cache stay out: both hold installed
    /// tools that can save the user's data beside their own code.
    public static let packageDownloadCachePaths: [String] = [
        ".npm/_cacache",
        ".bun/install/cache",
        ".cargo/registry/cache",
        ".cargo/registry/src",
        ".cargo/git/db",
        ".cargo/git/checkouts",
        ".rustup/downloads",
        ".gradle/caches",
        ".gradle/wrapper/dists",
        ".ivy2/cache",
        ".bundle/cache",
        "Library/Caches/Yarn",
        "Library/Caches/CocoaPods",
        "Library/Caches/org.swift.swiftpm",
        "Library/Caches/Homebrew",
        "Library/Caches/pip",
    ]

    /// Caches full of other people's source, where a name like `keychain.rs` or `session.o` says nothing about user data.
    /// The ones added here stay on the Trash route.
    public static let sourceNamedCachePaths: [String] = packageDownloadCachePaths + [
        xcodeDerivedDataPath,
        ".m2/repository",
    ] + poetryDownloadFolderNames.map { "Library/Caches/pypoetry/" + $0 }

    /// Lowercased names of real browser and shell stores, refused even inside a source-named cache.
    static let userStoreFileNames: Set<String> = [
        // Chromium
        "cookies", "cookies-journal", "extension cookies", "safe browsing cookies",
        "history", "history-journal", "login data", "login data-journal", "login data for account",
        "bookmarks", "bookmarks.bak", "current session", "last session",
        // Safari and Firefox
        "history.db", "cookies.binarycookies", "bookmarks.plist", "lastsession.plist",
        "cookies.sqlite", "logins.json", "sessionstore.jsonlz4",
        // Shells and REPLs
        ".bash_history", ".zsh_history", ".python_history", ".node_repl_history", ".psql_history",
        ".mysql_history", ".sqlite_history",
        // AI tool prompts
        "history.jsonl",
        // Exported by browsers and scripts. `session.json` and `login.json` stay out: pages and translations use them.
        "cookies.txt", "cookies.json",
    ]

    /// `session`: a signed-in Telegram client.
    static let userStoreFileExtensions: Set<String> = ["keychain", "keychain-db", "session"]

    private static let sourceNamedCacheComponents: [[String]] = sourceNamedCachePaths.map {
        $0.lowercased().split(separator: "/").map(String.init)
    }

    /// True at or under one of `sourceNamedCachePaths` in `home`; never for a parent, a similar name or another home.
    public static func isSourceNamedCache(
        _ url: URL,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Bool {
        guard let relative = lowercasedComponents(of: url, below: home) else { return false }
        return sourceNamedCacheComponents.contains { relative.starts(with: $0) }
    }

    /// Outcome of a bounded descendant check for sensitive / app-state markers.
    public enum DirectorySensitiveContent: Sendable, Equatable {
        /// No marker found within budget.
        case clear
        /// A descendant path matched a sensitive or app-state marker.
        case found
        /// Work of the user's own that no tool can bring back.
        case userWork(UserWorkInFolder)
        /// Entry or time budget ran out before the tree was fully checked — treat as unsafe.
        case budgetExhausted
        /// The folder, or with `refusesReadErrors` anything inside it, could not be read — treat as unsafe.
        case unreadable
    }

    /// How a folder's contents are judged, and the limits that go with it.
    private struct WalkRules {
        /// Exact user-store names instead of the name markers.
        let matchesExactStoreNames: Bool
        let entryBudget: Int
        let timeBudget: TimeInterval
        /// The relaxed name check must see everything, app and other packages included; so must a raised limit.
        var skipsPackages = false

        static let standard = WalkRules(matchesExactStoreNames: false, entryBudget: directorySensitiveWalkEntryBudget,
                                        timeBudget: directorySensitiveWalkTimeBudget, skipsPackages: true)
        /// Cache entries have hashed names, so the full name markers stay on.
        static let browserCache = WalkRules(matchesExactStoreNames: false, entryBudget: browserCacheWalkEntryBudget,
                                            timeBudget: browserCacheWalkTimeBudget)
        static let sourceNamedCache = WalkRules(matchesExactStoreNames: true, entryBudget: sourceNamedCacheWalkEntryBudget,
                                                timeBudget: sourceNamedCacheWalkTimeBudget)
        static let oldAppCopy = WalkRules(matchesExactStoreNames: true, entryBudget: oldAppCopyWalkEntryBudget,
                                          timeBudget: oldAppCopyWalkTimeBudget)
        static let provenFolder = WalkRules(matchesExactStoreNames: true, entryBudget: provenFolderWalkEntryBudget,
                                            timeBudget: provenFolderWalkTimeBudget)
        static let xcodeArchive = provenFolder
        static let deviceBackup = WalkRules(matchesExactStoreNames: true, entryBudget: deviceBackupWalkEntryBudget,
                                            timeBudget: deviceBackupWalkTimeBudget)

        /// A gate's proof first, then the exact location; anything else gets the standard rules.
        static func rules(for root: URL, home: URL, proof: FolderProof?) -> WalkRules {
            switch proof {
            case .oldAppCopy: return .oldAppCopy
            case .projectDependency, .projectArtifact, .oldPnpmStore: return .provenFolder
            case nil: break
            }
            if isSourceNamedCache(root, home: home) { return .sourceNamedCache }
            if isRebuildableBrowserCache(root, home: home) { return .browserCache }
            // Shipped apps and dSYMs are named after source, e.g. `LoginKit.framework.dSYM`.
            if isXcodeArchive(root, home: home) { return .xcodeArchive }
            return isDeviceBackupFolder(root, home: home) ? .deviceBackup : .standard
        }
    }

    /// Walks `root` (no symlink following) looking for sensitive/app-state markers, a Go cache or a VM bundle.
    /// In a source-named cache, an Xcode archive or a device backup under `home`, or with a `proof`, only exact user-store names count and
    /// the budgets are larger; a browser cache gets larger budgets only. Pass a `proof` only right after its gate passed.
    /// `refusesReadErrors` is for permanent deletes, which would stop half-way at a subfolder they cannot read.
    public static func directorySensitiveContent(
        under root: URL,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        entryBudget: Int? = nil,
        timeBudget: TimeInterval? = nil,
        refusesReadErrors: Bool = false,
        proof: FolderProof? = nil,
        now: () -> Date = Date.init
    ) -> DirectorySensitiveContent {
        let rules = WalkRules.rules(for: root, home: home, proof: proof)
        let keys: [URLResourceKey] = [.isSymbolicLinkKey, .isDirectoryKey]
        var hasReadError = false
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: keys,
            options: rules.skipsPackages && !refusesReadErrors ? [.skipsPackageDescendants] : [],
            errorHandler: { _, _ in
                hasReadError = true
                return !refusesReadErrors
            }
        ) else {
            return .unreadable
        }

        let maxEntries = entryBudget ?? rules.entryBudget
        var visited = 0
        let deadline = now().addingTimeInterval(timeBudget ?? rules.timeBudget)
        while let entry = enumerator.nextObject() as? URL {
            visited += 1
            if visited > maxEntries || now() >= deadline {
                return .budgetExhausted
            }
            let values = try? entry.resourceValues(forKeys: Set(keys))
            let isLink = values?.isSymbolicLink == true
            if let work = userWork(at: entry, proof: proof) {
                return .userWork(work)
            }
            if holdsProtectedName(entry, isFile: values?.isDirectory != true && !isLink, rules: rules) {
                return .found
            }
            if isLink {
                enumerator.skipDescendants()
            }
        }
        return refusesReadErrors && hasReadError ? .unreadable : .clear
    }

    private static func holdsProtectedName(_ entry: URL, isFile: Bool, rules: WalkRules) -> Bool {
        let hasSensitiveName = rules.matchesExactStoreNames
            ? isFile && isUserStoreFile(entry) : containsSensitiveDataMarker(entry)
        return hasSensitiveName || containsAppStateSensitiveMarker(entry)
            || isGoBuildCacheRoot(entry) || marksGoCacheLayout(entry)
            || isVMBundleComponent(entry.lastPathComponent.lowercased())
    }

    /// For real files only: `history` and `cookies` are also package folders, and links to them in pnpm's layout.
    private static func isUserStoreFile(_ entry: URL) -> Bool {
        userStoreFileNames.contains(entry.lastPathComponent.lowercased())
            || userStoreFileExtensions.contains(entry.pathExtension.lowercased())
    }
}
