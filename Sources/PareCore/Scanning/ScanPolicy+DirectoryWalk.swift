import Foundation

// MARK: - Walk of a folder before it is removed

extension ScanPolicy {

    /// Entry/time budgets for the walk under a directory finding.
    public static let directorySensitiveWalkEntryBudget = 10_000
    public static let directorySensitiveWalkTimeBudget: TimeInterval = 2.0

    /// Budgets for `sourceNamedCachePaths`: about five times a real 45,000-entry Cargo source cache, walked in under 5 s.
    public static let sourceNamedCacheWalkEntryBudget = 250_000
    public static let sourceNamedCacheWalkTimeBudget: TimeInterval = 30.0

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
    public static let sourceNamedCachePaths: [String] = packageDownloadCachePaths + ["Library/Developer/Xcode/DerivedData"]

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
    ]

    static let keychainFileExtensions: Set<String> = ["keychain", "keychain-db"]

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

        static let standard = WalkRules(matchesExactStoreNames: false, entryBudget: directorySensitiveWalkEntryBudget,
                                        timeBudget: directorySensitiveWalkTimeBudget)
        static let sourceNamedCache = WalkRules(matchesExactStoreNames: true, entryBudget: sourceNamedCacheWalkEntryBudget,
                                                timeBudget: sourceNamedCacheWalkTimeBudget)
        static let oldAppCopy = WalkRules(matchesExactStoreNames: true, entryBudget: oldAppCopyWalkEntryBudget,
                                          timeBudget: oldAppCopyWalkTimeBudget)
    }

    /// Walks `root` (no symlink following) looking for sensitive/app-state markers, a Go cache or a VM bundle.
    /// In a source-named cache under `home`, only exact user-store names count and the budgets are larger.
    /// `isProvenOldAppCopy` does the same for an app bundle; pass true only after `oldAppCopyRefusal` returned nil.
    /// `refusesReadErrors` is for permanent deletes, which would stop half-way at a subfolder they cannot read.
    public static func directorySensitiveContent(
        under root: URL,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        entryBudget: Int? = nil,
        timeBudget: TimeInterval? = nil,
        refusesReadErrors: Bool = false,
        isProvenOldAppCopy: Bool = false,
        now: () -> Date = Date.init
    ) -> DirectorySensitiveContent {
        let rules: WalkRules = isProvenOldAppCopy ? .oldAppCopy
            : isSourceNamedCache(root, home: home) ? .sourceNamedCache : .standard
        let keys: [URLResourceKey] = [.isSymbolicLinkKey, .isDirectoryKey]
        var hasReadError = false
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: keys,
            // The relaxed name check and a permanent delete must see everything, app and other packages included.
            options: rules.matchesExactStoreNames || refusesReadErrors ? [] : [.skipsPackageDescendants],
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
            if holdsProtectedName(entry, isDirectory: values?.isDirectory == true, rules: rules) {
                return .found
            }
            if values?.isSymbolicLink == true {
                enumerator.skipDescendants()
            }
        }
        return refusesReadErrors && hasReadError ? .unreadable : .clear
    }

    private static func holdsProtectedName(_ entry: URL, isDirectory: Bool, rules: WalkRules) -> Bool {
        let hasSensitiveName = rules.matchesExactStoreNames
            ? isUserStoreFile(entry, isDirectory: isDirectory) : containsSensitiveDataMarker(entry)
        return hasSensitiveName || containsAppStateSensitiveMarker(entry)
            || isGoBuildCacheRoot(entry) || marksGoCacheLayout(entry)
            || isVMBundleComponent(entry.lastPathComponent.lowercased())
    }

    /// Files only: `history` and `cookies` are also ordinary package folder names.
    private static func isUserStoreFile(_ entry: URL, isDirectory: Bool) -> Bool {
        guard !isDirectory else { return false }
        return userStoreFileNames.contains(entry.lastPathComponent.lowercased())
            || keychainFileExtensions.contains(entry.pathExtension.lowercased())
    }
}
