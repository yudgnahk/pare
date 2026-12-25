import XCTest
@testable import PareCore

/// A folder that just passed its own cleanup gate is judged by exact store names; the same folder without that proof is not.
final class ProvenFolderWalkTests: XCTestCase {

    private static let ordinaryPackageFiles = [
        "express-session/session.js", "auth/login.html", "history/index.js", "keychain.rs", "bookmarks/list.js",
    ]

    private var root: URL!
    private var home: URL!
    private var project: URL { home.appending(path: "Projects/app") }

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: "/private/tmp/ProvenFolder-\(UUID().uuidString)")
        home = root.appending(path: "home")
        try FileManager.default.createDirectory(at: root.appending(path: "Trash"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - The walk

    func testOrdinaryPackageNamesPassOnlyWithAProof() throws {
        for file in Self.ordinaryPackageFiles {
            let folder = try makeFolder("walk-\(UUID().uuidString)/node_modules", files: [file])
            XCTAssertEqual(walk(folder, proof: nil), .found, file)
            for proof in ScanPolicy.FolderProof.allCases {
                XCTAssertEqual(walk(folder, proof: proof), .clear, "\(proof): \(file)")
            }
        }
    }

    /// pnpm links every package by name, so `history` and `cookies` are links there, not files.
    func testALinkNamedLikeAStoreIsNotAStore() throws {
        let folder = try makeFolder("app/node_modules", files: [".pnpm/cookies@1/node_modules/cookies/index.js"])
        try FileManager.default.createSymbolicLink(
            atPath: folder.appending(path: ".pnpm/cookies").path, withDestinationPath: "cookies@1/node_modules/cookies")

        XCTAssertEqual(walk(folder, proof: .projectDependency), .clear)
    }

    func testProtectedContentIsStillFoundWithEveryProof() throws {
        let files: [(name: String, text: String)] = [
            ("a/Cookies", "x"), ("a/Login Data", "x"), ("a/login.keychain-db", "x"), ("a/History", "x"),
            ("a/logins.json", "x"), ("a/.ssh/id_ed25519", "x"), ("a/dev.utm/config.plist", "x"),
            ("a/Tool.app/Contents/Cookies", "x"), ("a/mod/cache/download/x", "x"),
            ("a/gocache/README", ScanPolicy.goBuildCacheReadmeFirstLine + "\n"),
        ]
        for file in files {
            let folder = try makeFolder("walk-\(UUID().uuidString)/build", files: [file.name], text: file.text)
            for proof in ScanPolicy.FolderProof.allCases {
                XCTAssertEqual(walk(folder, proof: proof), .found, "\(proof): \(file.name)")
            }
        }
    }

    func testOverTheLargerLimitIsStillRefused() throws {
        let folder = try makeFolder("app/node_modules", files: ["a", "b", "c"])
        for proof in ScanPolicy.FolderProof.allCases {
            XCTAssertEqual(
                ScanPolicy.directorySensitiveContent(under: folder, home: home, entryBudget: 2, proof: proof),
                .budgetExhausted, "\(proof)")
            XCTAssertEqual(
                ScanPolicy.directorySensitiveContent(under: folder, home: home, timeBudget: 0, proof: proof),
                .budgetExhausted, "\(proof)")
        }
    }

    // MARK: - Dependency folders

    func testLargeIdleDependencyFolderIsCleaned() async throws {
        let dependencies = try makeDependencies(files: Self.ordinaryPackageFiles)
        try addFiles(ScanPolicy.directorySensitiveWalkEntryBudget + 1, to: dependencies)

        for status in [GitArtifactStatus.ignoredUntracked, .notInRepository] {
            let result = try await clean([dependencies], status: status, dryRun: true)
            XCTAssertEqual(result.succeeded.map(\.originalPath), [dependencies.path], "\(result.skipped.map(\.reason))")
        }
    }

    func testStoreInsideADependencyFolderKeepsIt() async throws {
        for store in ["pkg/Cookies", "pkg/Login Data", "pkg/login.keychain-db"] {
            let dependencies = try makeDependencies(files: [store])
            let result = try await clean([dependencies], status: .ignoredUntracked)
            assertHoldsProtectedContent(result, store)
            try FileManager.default.removeItem(at: dependencies)
        }
    }

    func testUnreadableFolderInsideADependencyFolderKeepsIt() async throws {
        let dependencies = try makeDependencies(files: ["pkg/closed/x"])
        let closed = dependencies.appending(path: "pkg/closed").path
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: closed)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: closed) }

        let result = try await clean([dependencies], status: .ignoredUntracked)

        guard case .some(.contentsUnreadable) = result.skipped.first?.error else {
            return XCTFail("expected .contentsUnreadable, got \(result.skipped)")
        }
    }

    /// Git answers for the project, and says nothing about edits inside a clone its tools made in there.
    func testASourceCheckoutInsideADependencyFolderKeepsIt() async throws {
        let cases: [(folder: String, lockfile: String, entry: String, text: String)] = [
            (".venv", "poetry.lock", "src/mylib/.git/HEAD", "ref: refs/heads/main\n"),
            ("venv", "Pipfile.lock", "src/mylib/.git", "gitdir: /elsewhere/.git/modules/mylib\n"),
            ("node_modules", "package-lock.json", "@scope/mylib/.git/HEAD", "ref: refs/heads/main\n"),
            (".bundle", "Gemfile.lock", "ruby/3.4.0/bundler/gems/mylib-0a1b2c3d4e5f/.git/HEAD", "ref: refs/heads/main\n"),
            ("venv", "Pipfile.lock", "src/mylib/.hg/hgrc", "x"),
            ("venv", "Pipfile.lock", "src/mylib/.svn/entries", "12\n"),
            (".venv", "poetry.lock", "src/mylib/.bzr/README", "x"),
        ]
        for testCase in cases {
            for status in [GitArtifactStatus.ignoredUntracked, .notInRepository] {
                try? FileManager.default.removeItem(at: project)
                let folder = try makeFolder("Projects/app/\(testCase.folder)", files: [testCase.entry], text: testCase.text)
                try Data("{}".utf8).write(to: project.appending(path: testCase.lockfile))

                let result = try await clean([folder], status: status)

                assertHoldsUserWork(result, .sourceCheckout, "\(testCase.folder), \(testCase.entry), \(status)")
            }
        }
    }

    func testEachFolderIsJudgedByItsOwnGitAnswer() async throws {
        let folders = try ["one", "two"].map { name in
            let folder = try makeFolder("Projects/\(name)/node_modules", files: ["pkg/index.js", "pkg/.gitignore"])
            try Data("{}".utf8).write(to: folder.deletingLastPathComponent().appending(path: "package-lock.json"))
            return folder
        }

        let result = try await clean(folders, status: .ignoredUntracked, statusesByPath: [folders[1].path: .notIgnored])

        XCTAssertEqual(result.succeeded.map(\.originalPath), [folders[0].path], "\(result.skipped.map(\.reason))")
        guard case .some(.notGitIgnored(folders[1].path)) = result.skipped.first?.error else {
            return XCTFail("expected .notGitIgnored, got \(result.skipped)")
        }
    }

    /// Trap: walking and moving the first folder must not use up the time the later ones need for their activity check.
    func testSlowMovesDoNotSpendTheActivityBudget() async throws {
        let folders = try ["one", "two", "three"].map { name in
            let folder = try makeFolder("Projects/\(name)/node_modules", files: ["pkg/index.js"])
            try Data("{}".utf8).write(to: folder.deletingLastPathComponent().appending(path: "package-lock.json"))
            return folder
        }
        let clock = AdvancingClock(start: Date().addingTimeInterval(400 * 24 * 60 * 60))

        let result = try await clean(folders, status: .ignoredUntracked, now: { clock.now }, onTrash: {
            clock.advance(by: ScanPolicy.projectActivityBatchTimeBudget + 1)
        })

        XCTAssertEqual(result.succeeded.count, folders.count, "\(result.skipped.map(\.reason))")
    }

    // MARK: - Build artifacts

    func testArtifactNeedsProofBeyondItsName() async throws {
        let cases: [(name: String, repository: Bool, manifest: String?, status: GitArtifactStatus, cleaned: Bool)] = [
            ("build", true, nil, .ignoredUntracked, true),
            (".next", true, nil, .ignoredUntracked, true),
            (".build", false, "Package.swift", .notInRepository, true),
            // Ignored, but by no repository of the project's own: a dotfiles repo at home.
            (".next", false, nil, .ignoredUntracked, false),
            (".cache", false, nil, .notInRepository, false),
            (".cache", true, nil, .notIgnored, false),
            (".cache", true, nil, .containsTrackedFiles, false),
            (".cache", true, nil, .failed, false),
            (".cache", true, nil, .refused, false),
            // No single tool owns it, so scripts may keep sign-ins there.
            (".cache", true, nil, .ignoredUntracked, false),
        ]
        for testCase in cases {
            try? FileManager.default.removeItem(at: project)
            let artifact = try makeFolder("Projects/app/\(testCase.name)", files: ["server/login.html"])
            if testCase.repository { try makeRepository("Projects/app") }
            if let manifest = testCase.manifest { try Data().write(to: project.appending(path: manifest)) }

            let result = try await clean([artifact], status: testCase.status, dryRun: true)

            let label = "\(testCase.name), \(testCase.status), repository \(testCase.repository)"
            if testCase.cleaned {
                XCTAssertEqual(result.succeeded.map(\.originalPath), [artifact.path], "\(label): \(result.skipped)")
            } else {
                assertHoldsProtectedContent(result, label)
            }
        }
    }

    func testSignInFilesInAProjectCacheKeepIt() async throws {
        try makeRepository("Projects/app")
        for file in ["cookies.txt", "cookies.json", "session.json", "login.json", "bot.session", "sessions/1"] {
            let cache = try makeFolder("Projects/app/.cache", files: [file])
            assertHoldsProtectedContent(try await clean([cache], status: .ignoredUntracked), file)
            try FileManager.default.removeItem(at: cache)
        }
    }

    func testExportedCookiesAndClientSessionsAreStoresWithEveryProof() throws {
        for file in ["cookies.txt", "Cookies.json", "bot.session"] {
            let folder = try makeFolder("walk-\(UUID().uuidString)/build", files: [file])
            for proof in ScanPolicy.FolderProof.allCases {
                XCTAssertEqual(walk(folder, proof: proof), .found, "\(proof): \(file)")
            }
        }
    }

    /// Git calls the worktree part of an ignored folder, so only its `.git` file shows it is there.
    func testALinkedWorktreeInsideABuildFolderKeepsIt() async throws {
        try makeRepository("Projects/app")
        for name in ["build", ".next", ".cache"] {
            for target in ["/repo/.git/worktrees/wt", "../../.git/worktrees/wt"] {
                let artifact = try makeFolder(
                    "Projects/app/\(name)", files: ["wt/.git"], text: "gitdir: \(target)\n")

                assertHoldsUserWork(
                    try await clean([artifact], status: .ignoredUntracked), .linkedWorktree, "\(name): \(target)")
                try FileManager.default.removeItem(at: artifact)
            }
        }
    }

    /// SwiftPM and CMake clone dependencies into the build folder, submodules included.
    func testClonesMadeByABuildToolDoNotKeepIt() async throws {
        try makeRepository("Projects/app")
        try makeRepository("Projects/app/build/_deps/lib-src")
        let build = try makeFolder(
            "Projects/app/build", files: ["_deps/lib-src/vendor/sub/.git"], text: "gitdir: ../../.git/modules/sub\n")

        let result = try await clean([build], status: .ignoredUntracked)

        XCTAssertEqual(result.succeeded.map(\.originalPath), [build.path], "\(result.skipped.map(\.reason))")
    }

    /// Git skips an empty or damaged `.git` and answers from the next one up, which can be a dotfiles repo at home.
    func testADamagedGitFolderGivesNoProof() async throws {
        let complete = ["HEAD", "objects", "refs"]
        for missing in [complete, ["HEAD"], ["objects"], ["refs"]] {
            try? FileManager.default.removeItem(at: project)
            let artifact = try makeFolder("Projects/app/.next", files: ["server/login.html"])
            try makeRepository("Projects/app")
            for name in missing { try FileManager.default.removeItem(at: project.appending(path: ".git/\(name)")) }

            assertHoldsProtectedContent(try await clean([artifact], status: .ignoredUntracked), "without \(missing)")
        }
        for (head, usable) in [("", false), ("garbage", false), ("ref: refs/heads/main\n", true),
                               (String(repeating: "0a", count: 20) + "\n", true)] {
            try makeFolder("Projects/app/.git", files: ["HEAD", "objects/x", "refs/x"], text: head)
            XCTAssertEqual(GitCandidateChecks.isUsableGitDirectory(project.appending(path: ".git")), usable, head)
        }
    }

    /// The same folder, admitted because it sits in a temp folder and not because it is an artifact, gets the full check.
    func testAnotherGateGivesNoProof() async throws {
        let artifact = try makeFolder("Projects/app/.next", files: ["server/login.html"])
        try makeRepository("Projects/app")

        let result = try await clean([artifact], category: .temporaryFiles, status: .ignoredUntracked)

        assertHoldsProtectedContent(result, "temporary files")
    }

    func testHomeAndLibraryFoldersAreNeverProvenArtifacts() throws {
        try makeRepository("")
        try makeRepository("Library/Tool")
        try makeRepository("Projects/app")
        let cases: [(path: String, proven: Bool)] = [
            (".cache", false), ("build", false), ("Library/Tool/.cache", false), ("Notes/build", false),
            ("Projects/app/node_modules", false), ("Projects/app/build", true), ("Projects/app/sub/build", true),
        ]
        for testCase in cases {
            XCTAssertEqual(
                ScanPolicy.provesProjectArtifact(
                    home.appending(path: testCase.path), status: .ignoredUntracked, home: home),
                testCase.proven, testCase.path)
        }
    }

    /// Nothing here recognises files the user put in by hand, so the folder must stay recoverable.
    func testFolderWithHandMadeFilesOnlyEverGoesToTheTrash() async throws {
        let build = try makeFolder("Projects/app/build", files: [".env", "notes.md", "data.sqlite", "login.html"])
        try makeRepository("Projects/app")

        let result = try await clean([build], status: .ignoredUntracked, permanently: true)

        XCTAssertEqual(result.succeeded.map(\.route), [.trash], "\(result.skipped.map(\.reason))")
        let trashed = try XCTUnwrap(result.succeeded.first?.trashedPath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: trashed + "/.env"))
    }

    func testCleanupAsksGitForUngatedArtifactsSeparately() async {
        let inspector = StubGitInspector(status: .ignoredUntracked)
        let paths = ["/p/build", "/p/node_modules", "/p/.next"]

        let evidence = await inspector.cleanupEvidence(for: paths.map { finding(URL(fileURLWithPath: $0), .projectArtifacts) })

        XCTAssertEqual(inspector.calls, [["/p/build", "/p/node_modules"], ["/p/.next"]])
        XCTAssertEqual(Set(evidence.keys), Set(paths))
    }

    // MARK: - Old pnpm stores

    func testOldPnpmStoreWithPackageNamesIsCleanedAndTheActiveOneKept() async throws {
        let old = try makeFolder("Library/pnpm/store/v10", files: ["index/ab/1-express-session@1.0.0.json"])
        let active = try makeFolder("Library/pnpm/store/v11", files: ["index/ab/1-express-session@1.0.0.json"])

        let result = try await clean([old, active], category: .developerPackageCaches, pnpmActiveStore: active, dryRun: true)

        XCTAssertEqual(result.succeeded.map(\.originalPath), [old.path], "\(result.skipped.map(\.reason))")
    }

    func testOldPnpmStoreWithInstalledToolsIsKept() async throws {
        let old = try makeFolder("Library/pnpm/store/v11", files: ["index/ab/1.json", "links/@/tool/1.0.0/bin.js"])
        let active = try makeFolder("Library/pnpm/store/v12", files: ["index/ab/1.json"])

        let result = try await clean([old], category: .developerPackageCaches, pnpmActiveStore: active)

        guard result.succeeded.isEmpty, case .some(.versionKept) = result.skipped.first?.error else {
            return XCTFail("expected .versionKept, got \(result.skipped)")
        }
    }

    // MARK: - Exact locations

    func testMavenRepositoryWithLocallyInstalledArtifactsIsKept() async throws {
        let repository = try makeFolder(
            ".m2/repository", files: ["com/acme/app/maven-metadata-local.xml", "com/acme/app/1.0/app-1.0.jar"])

        let result = try await clean([repository], category: .developerBuildArtifacts)

        assertHoldsUserWork(result, .localMavenArtifacts, "installed with mvn install")
    }

    /// `sbt publishM2` before 2.1 writes no `maven-metadata-local.xml`; only the missing download record gives it away.
    func testMavenArtifactsWithoutADownloadRecordKeepTheRepository() async throws {
        let downloaded = ["org/x/lib/1/lib-1.pom", "org/x/lib/1/lib-1.jar"]
        for record in ["_remote.repositories", "_maven.repositories"] {
            let repository = try makeFolder(".m2/repository", files: downloaded + ["org/x/lib/1/\(record)"])
            let result = try await clean([repository], category: .developerBuildArtifacts, dryRun: true)
            XCTAssertEqual(result.succeeded.map(\.originalPath), [repository.path], "\(record): \(result.skipped.map(\.reason))")
            try FileManager.default.removeItem(at: repository)
        }

        let published = try makeFolder(
            ".m2/repository",
            files: downloaded + ["org/x/lib/1/_remote.repositories", "com/acme/app_3/1.0/app_3-1.0.pom", "com/acme/app_3/1.0/app_3-1.0.jar"])
        let result = try await clean([published], category: .developerBuildArtifacts)

        assertHoldsUserWork(result, .localMavenArtifacts, "published with sbt publishM2")
    }

    func testPoetryDownloadsWithPackageNamesAreCleanedToTheTrash() async throws {
        for name in ScanPolicy.poetryDownloadFolderNames {
            let folder = try makeFolder("Library/Caches/pypoetry/\(name)", files: ["ab/aiohttp_session-2.12-py3.whl"])
            try addFiles(ScanPolicy.directorySensitiveWalkEntryBudget + 1, to: folder)

            let result = try await clean([folder], category: .developerPackageCaches, risk: .safe, permanently: true)

            XCTAssertEqual(result.succeeded.map(\.route), [.trash], "\(name): \(result.skipped.map(\.reason))")
        }
    }

    func testMavenRepositoryWithPackageNamesIsCleanedToTheTrash() async throws {
        let repository = try makeFolder(".m2/repository", files: ["org/x/spring-session/1/session.jar"])

        let result = try await clean([repository], category: .developerBuildArtifacts, permanently: true)

        XCTAssertEqual(result.succeeded.map(\.route), [.trash], "\(result.skipped.map(\.reason))")
    }

    func testOnlyOneDevicesBackupGetsTheLargeLimits() throws {
        let backups = "Library/Application Support/MobileSync/Backup"
        let cases: [(path: String, expected: Bool)] = [
            (backups + "/00008110-000A", true), ("library/application support/mobilesync/backup/x", true),
            (backups, false), (backups + "/x/ab", false), ("Library/Application Support/MobileSync/Backup-old/x", false),
            ("Documents/" + backups + "/x", false),
        ]
        for testCase in cases {
            XCTAssertEqual(
                ScanPolicy.isDeviceBackupFolder(home.appending(path: testCase.path), home: home), testCase.expected,
                testCase.path)
        }

        let backup = try makeFolder(backups + "/00008110-000A", files: ["Manifest.db"])
        try addFiles(ScanPolicy.directorySensitiveWalkEntryBudget + 1, to: backup)
        XCTAssertEqual(walk(backup, proof: nil), .clear)
        XCTAssertEqual(
            ScanPolicy.directorySensitiveContent(under: backup.deletingLastPathComponent(), home: home, timeBudget: 60),
            .budgetExhausted, "all backups at once get the standard limits")
    }

    // MARK: - Helpers

    private func walk(_ folder: URL, proof: ScanPolicy.FolderProof?) -> ScanPolicy.DirectorySensitiveContent {
        ScanPolicy.directorySensitiveContent(under: folder, home: home, proof: proof)
    }

    @discardableResult
    private func makeFolder(_ path: String, files: [String], text: String = "x") throws -> URL {
        let folder = URL(fileURLWithPath: home.appending(path: path).path)
        for file in files {
            let url = folder.appending(path: file)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        return folder
    }

    /// The least git accepts as a repository.
    private func makeRepository(_ path: String) throws {
        let git = path.isEmpty ? ".git" : path + "/.git"
        try makeFolder(git, files: ["HEAD"], text: "ref: refs/heads/main\n")
        try makeFolder(git, files: ["objects/info/x", "refs/heads/x"])
    }

    private func makeDependencies(files: [String]) throws -> URL {
        let folder = try makeFolder("Projects/app/node_modules", files: files)
        try Data("{}".utf8).write(to: project.appending(path: "package-lock.json"))
        return folder
    }

    private func addFiles(_ count: Int, to folder: URL) throws {
        for index in 0..<count where !FileManager.default.createFile(atPath: folder.path + "/f\(index)", contents: nil) {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    private func finding(_ url: URL, _ category: ScanCategory, _ risk: RiskLevel = .review) -> ScanFinding {
        ScanFinding(category: category, riskLevel: risk, reason: "Test", path: url.path, sizeBytes: 4096,
                    lastUsed: nil, confidence: 1)
    }

    /// Runs a year from now, so every fixture is past the age and idle gates.
    private func clean(
        _ urls: [URL],
        category: ScanCategory = .projectArtifacts,
        risk: RiskLevel = .review,
        status: GitArtifactStatus = .notInRepository,
        statusesByPath: [String: GitArtifactStatus] = [:],
        permanently: Bool = false,
        pnpmActiveStore: URL? = nil,
        dryRun: Bool = false,
        now: @escaping @Sendable () -> Date = { Date().addingTimeInterval(400 * 24 * 60 * 60) },
        onTrash: @escaping @Sendable () -> Void = {}
    ) async throws -> CleanupResult {
        let trash = root.appending(path: "Trash")
        let projects = home.appending(path: "Projects").path
        let engine = CleanupEngineFixture.make(
            store: CleanupTransactionStore(directory: root.appending(path: "transactions")),
            projectRootsProvider: { [projects] },
            exclusionsProvider: { .empty },
            now: now,
            trashItem: { item in
                onTrash()
                let destination = trash.appending(path: UUID().uuidString)
                try FileManager.default.moveItem(at: item, to: destination)
                return destination
            },
            gitInspector: StubGitInspector(status: status, statusesByPath: statusesByPath),
            pnpmActiveStore: { pnpmActiveStore },
            homeDirectory: home
        )
        return try await engine.clean(
            findings: urls.map { finding($0, category, risk) }, profileName: "test", dryRun: dryRun,
            deletesCachesPermanently: permanently
        )
    }

    private func assertHoldsUserWork(
        _ result: CleanupResult, _ expected: UserWorkInFolder, _ label: String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        guard result.succeeded.isEmpty, case .some(.holdsUserWork(_, expected)) = result.skipped.first?.error else {
            return XCTFail("\(label): expected \(expected), got \(result.skipped)", file: file, line: line)
        }
    }

    private func assertHoldsProtectedContent(
        _ result: CleanupResult, _ label: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        guard result.succeeded.isEmpty, case .some(.holdsProtectedContent) = result.skipped.first?.error else {
            return XCTFail("\(label): expected .holdsProtectedContent, got \(result.skipped)", file: file, line: line)
        }
    }
}

/// A clock that only moves when told to.
private final class AdvancingClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(start: Date) { current = start }

    var now: Date { lock.withLock { current } }

    func advance(by seconds: TimeInterval) { lock.withLock { current += seconds } }
}
