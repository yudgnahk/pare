import XCTest
@testable import PareCore

/// Phase R0 regression tests — the cleanup re-verification gate must be fail-closed.
final class CleanupSafetyRegressionTests: XCTestCase {

    private var root: URL!
    private var storeDir: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: "/private/tmp/CleanupSafetyRegression-\(UUID().uuidString)")
        storeDir = root.appending(path: "store")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func makeEngine(
        projectRoots: [String] = [],
        gitStatus: GitArtifactStatus? = nil
    ) -> CleanupEngine {
        CleanupEngineFixture.make(
            store: CleanupTransactionStore(directory: storeDir),
            projectRootsProvider: { projectRoots },
            gitInspector: StubGitInspector(status: gitStatus)
        )
    }

    /// Creates a directory (with one file inside) whose mtime is back-dated.
    @discardableResult
    private func makeDirectory(at url: URL, ageSeconds: TimeInterval = 10 * 24 * 60 * 60) throws -> URL {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let file = url.appending(path: "payload.bin")
        try Data(repeating: 0x42, count: 2048).write(to: file)
        let old = Date().addingTimeInterval(-ageSeconds)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: file.path)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: url.path)
        return url
    }

    private func finding(
        for url: URL,
        category: ScanCategory = .projectArtifacts,
        riskLevel: RiskLevel = .safe
    ) -> ScanFinding {
        ScanFinding(
            category: category,
            riskLevel: riskLevel,
            reason: "regression test",
            path: url.path,
            sizeBytes: 2048,
            lastUsed: Date().addingTimeInterval(-10 * 24 * 60 * 60),
            confidence: 1.0
        )
    }

    // MARK: - R0.1a: project artifacts need project-root evidence

    /// A bare `build` directory under ~/Documents-like trees (no `.git`, no registered
    /// root) must FAIL the cleanup re-verify — the old name-only match trashed it.
    func testBareBuildDirectoryWithoutProjectEvidenceIsBlocked() async throws {
        // "/Documents/" makes the path protected, so only the project-artifact gate could pass it.
        let build = try makeDirectory(at: root.appending(path: "Documents/foo/build"))
        let engine = makeEngine(projectRoots: [])

        let result = try await engine.clean(findings: [finding(for: build)], profileName: "test")

        XCTAssertEqual(result.succeeded.count, 0)
        XCTAssertEqual(result.skipped.count, 1)
        XCTAssertTrue(result.skipped[0].reason.contains("safety policy"), result.skipped[0].reason)
        XCTAssertTrue(FileManager.default.fileExists(atPath: build.path),
                      "bare build dir must remain on disk")
    }

    /// A `build` directory whose parent contains a project marker (`.git`) passes re-verify.
    func testBuildDirectoryWithProjectMarkerSiblingIsCleanable() async throws {
        let project = root.appending(path: "Documents/proj")
        try FileManager.default.createDirectory(
            at: project.appending(path: ".git"), withIntermediateDirectories: true
        )
        let build = try makeDirectory(at: project.appending(path: "build"))
        let engine = makeEngine(projectRoots: [], gitStatus: .ignoredUntracked)

        let result = try await engine.clean(findings: [finding(for: build)], profileName: "test")

        XCTAssertEqual(result.succeeded.count, 1, "skipped: \(result.skipped)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: build.path))
    }

    /// A `build` directory under a registered project scan root passes re-verify
    /// even without a marker file.
    func testBuildDirectoryUnderRegisteredRootIsCleanable() async throws {
        let projectRoot = root.appending(path: "Documents/registered")
        let build = try makeDirectory(at: projectRoot.appending(path: "build"))
        let engine = makeEngine(projectRoots: [projectRoot.path], gitStatus: .ignoredUntracked)

        let result = try await engine.clean(findings: [finding(for: build)], profileName: "test")

        XCTAssertEqual(result.succeeded.count, 1, "skipped: \(result.skipped)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: build.path))
    }

    /// A Go module persisted as a discovered root before it was excluded must not unlock
    /// its `build` dir through the registered-root shortcut.
    func testBuildDirectoryUnderPrunedGoModuleRootIsBlocked() async throws {
        let moduleRoot = root.appending(path: "Documents/go/pkg/mod/github.com/acme/lib@v1.2.3")
        let build = try makeDirectory(at: moduleRoot.appending(path: "build"))
        let storeURL = root.appending(path: "roots/project-roots.json")
        try FileManager.default.createDirectory(
            at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let seeded = ProjectRootsStore(confirmed: [moduleRoot.path], excluded: [], manual: [], lastDiscoveredAt: Date())
        try JSONEncoder().encode(seeded).write(to: storeURL)
        let discovery = ProjectRootDiscovery(storeURL: storeURL)
        let engine = CleanupEngineFixture.make(
            store: CleanupTransactionStore(directory: storeDir),
            projectRootsProvider: { await discovery.confirmedRoots().map(\.path) }
        )

        let result = try await engine.clean(findings: [finding(for: build)], profileName: "test")

        XCTAssertEqual(result.succeeded.count, 0)
        XCTAssertEqual(result.skipped.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: build.path),
                      "build dir inside a Go module must remain on disk")
    }

    // MARK: - Hidden build caches need their sibling manifest

    /// A registered root is not enough: `.build` must sit next to `Package.swift`.
    func testSwiftBuildWithoutPackageManifestIsBlockedUnderRegisteredRoot() async throws {
        let package = root.appending(path: "Documents/pkg")
        let build = try makeDirectory(at: package.appending(path: ".build"))
        let engine = makeEngine(projectRoots: [package.path])

        let result = try await engine.clean(findings: [finding(for: build)], profileName: "test", dryRun: true)

        XCTAssertEqual(result.succeeded.count, 0)
        guard case .some(.unsafePath(_)) = result.skipped.first?.error else {
            return XCTFail("expected .unsafePath, got \(result.skipped)")
        }
    }

    func testSwiftBuildNextToPackageManifestIsCleanableWithoutGit() async throws {
        let package = root.appending(path: "Documents/pkg")
        let build = try makeDirectory(at: package.appending(path: ".build"))
        try Data().write(to: package.appending(path: "Package.swift"))
        let engine = makeEngine(projectRoots: [], gitStatus: .notInRepository)

        let result = try await engine.clean(findings: [finding(for: build)], profileName: "test", dryRun: true)

        XCTAssertEqual(result.succeeded.count, 1, "skipped: \(result.skipped)")
    }

    /// An old `.build` that was rebuilt today is young: its age is its newest direct child.
    func testRebuiltSwiftBuildIsTooNewAtCleanup() async throws {
        let package = root.appending(path: "Documents/pkg")
        let build = try makeDirectory(at: package.appending(path: ".build"))
        try Data().write(to: package.appending(path: "Package.swift"))
        try Data().write(to: build.appending(path: "build.db"))
        let old = Date().addingTimeInterval(-10 * 24 * 60 * 60)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: build.path)
        let engine = makeEngine(projectRoots: [package.path])

        let result = try await engine.clean(findings: [finding(for: build)], profileName: "test", dryRun: true)

        XCTAssertEqual(result.succeeded.count, 0)
        guard case .some(.tooNew(_)) = result.skipped.first?.error else {
            return XCTFail("expected .tooNew, got \(result.skipped)")
        }
    }

    // MARK: - Git-ignore evidence for build/dist/target

    /// "Not ignored" is said only when git answered.
    private static func skipReason(for status: GitArtifactStatus?) -> CleanupSkipReason {
        let answers: [GitArtifactStatus?] = [.notIgnored, .containsTrackedFiles, .notInRepository]
        return answers.contains(status) ? .notIgnoredByGit : .gitCheckFailed
    }

    /// Root evidence alone is not enough: the output must be ignored and untracked at cleanup time.
    func testGatedArtifactWithoutGitIgnoreEvidenceIsSkipped() async throws {
        for status: GitArtifactStatus? in [.notIgnored, .containsTrackedFiles, .gitUnavailable, nil] {
            let project = root.appending(path: "Documents/proj-\(UUID().uuidString)")
            try FileManager.default.createDirectory(
                at: project.appending(path: ".git"), withIntermediateDirectories: true
            )
            let build = try makeDirectory(at: project.appending(path: "build"))
            let engine = makeEngine(projectRoots: [project.path], gitStatus: status)

            let result = try await engine.clean(findings: [finding(for: build)], profileName: "test")

            XCTAssertEqual(result.succeeded.count, 0, String(describing: status))
            let error = try XCTUnwrap(result.skipped.first?.error)
            XCTAssertEqual(CleanupSkipReason(error), Self.skipReason(for: status), String(describing: status))
            XCTAssertTrue(FileManager.default.fileExists(atPath: build.path))
        }
    }

    /// `coverage` is gated like `build`: only an ignored, untracked folder may be trashed.
    func testCoverageWithoutGitIgnoreEvidenceIsSkipped() async throws {
        let statuses: [GitArtifactStatus?] = [.notIgnored, .containsTrackedFiles, .notInRepository, .gitUnavailable, .refused, .failed, nil]
        for status in statuses {
            let project = root.appending(path: "Documents/proj-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: project.appending(path: ".git"), withIntermediateDirectories: true)
            let coverage = try makeDirectory(at: project.appending(path: "coverage"))
            let engine = makeEngine(projectRoots: [project.path], gitStatus: status)

            let result = try await engine.clean(findings: [finding(for: coverage)], profileName: "test", dryRun: true)

            XCTAssertEqual(result.succeeded.count, 0, String(describing: status))
            let error = try XCTUnwrap(result.skipped.first?.error)
            XCTAssertEqual(CleanupSkipReason(error), Self.skipReason(for: status), String(describing: status))
        }
    }

    func testIgnoredUntrackedCoverageIsCleanable() async throws {
        let project = root.appending(path: "Documents/proj")
        try FileManager.default.createDirectory(at: project.appending(path: ".git"), withIntermediateDirectories: true)
        let coverage = try makeDirectory(at: project.appending(path: "coverage"))
        let engine = makeEngine(projectRoots: [project.path], gitStatus: .ignoredUntracked)

        let result = try await engine.clean(findings: [finding(for: coverage)], profileName: "test", dryRun: true)

        XCTAssertEqual(result.succeeded.count, 1, "skipped: \(result.skipped)")
    }

    /// A `build` dir mis-tagged as a cache under a protected tree cannot slip past the gate.
    func testMisTaggedBuildUnderDocumentsIsBlocked() async throws {
        let project = root.appending(path: "Documents/proj")
        try FileManager.default.createDirectory(
            at: project.appending(path: ".git"), withIntermediateDirectories: true
        )
        let build = try makeDirectory(at: project.appending(path: "build"))
        let engine = makeEngine(projectRoots: [project.path], gitStatus: .notIgnored)

        let result = try await engine.clean(
            findings: [finding(for: build, category: .userCaches)],
            profileName: "test"
        )

        XCTAssertEqual(result.succeeded.count, 0)
        XCTAssertEqual(result.skipped.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: build.path))
    }

    /// `/tmp/` is a low-impact marker, so project artifacts must not fall back to that allow-list.
    func testProjectArtifactUnderPrivateTmpStillNeedsGitEvidence() async throws {
        let project = root.appending(path: "scratch/proj")
        try FileManager.default.createDirectory(
            at: project.appending(path: ".git"), withIntermediateDirectories: true
        )
        let build = try makeDirectory(at: project.appending(path: "build"))
        XCTAssertTrue(ScanPolicy.isLowImpactPath(build), "precondition: /private/tmp is low-impact")
        let engine = makeEngine(projectRoots: [], gitStatus: .notIgnored)

        let result = try await engine.clean(findings: [finding(for: build)], profileName: "test")

        XCTAssertEqual(result.succeeded.count, 0)
        guard case .some(.notGitIgnored(_)) = result.skipped.first?.error else {
            return XCTFail("expected .notGitIgnored, got \(result.skipped)")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: build.path))
    }

    /// Without project-root evidence a `.projectArtifacts` finding under `/tmp` is unsafe.
    func testProjectArtifactUnderPrivateTmpWithoutRootEvidenceIsUnsafe() async throws {
        let cache = try makeDirectory(at: root.appending(path: "scratch/loose/.cache"))
        let engine = makeEngine(projectRoots: [], gitStatus: .ignoredUntracked)

        let result = try await engine.clean(findings: [finding(for: cache)], profileName: "test")

        XCTAssertEqual(result.succeeded.count, 0)
        guard case .some(.unsafePath(_)) = result.skipped.first?.error else {
            return XCTFail("expected .unsafePath, got \(result.skipped)")
        }
    }

    /// The home directory itself is never accepted as project-root evidence.
    func testHomeDirectoryDotGitIsNotProjectEvidence() {
        let home = root.appending(path: "home")
        let url = home.appending(path: "somewhere/build")
        // fileExists claims a marker exists everywhere — including $HOME/.git.
        let result = ScanPolicy.isReclaimableProjectArtifact(
            url,
            registeredRootPaths: [],
            homeDirectory: home,
            fileExists: { $0.hasPrefix(home.path + "/.") || $0 == home.path + "/.git" }
        )
        XCTAssertFalse(result, "a dotfiles repo at ~ must not make ~/**/build cleanable")
    }

    // MARK: - R0.1b: wrong-platform bypass restricted to scanned trees

    /// A path with a `linux` component outside the wrong-platform scan roots must not
    /// unlock cleanup (old behavior: any `linux`/`win32` component anywhere passed).
    func testLinuxComponentOutsideScanRootsDoesNotUnlockCleanup() async throws {
        let dir = try makeDirectory(at: root.appending(path: "Documents/linux/data"))
        let engine = makeEngine()

        let result = try await engine.clean(
            findings: [finding(for: dir, category: .temporaryFiles)],
            profileName: "test"
        )

        XCTAssertEqual(result.succeeded.count, 0)
        XCTAssertEqual(result.skipped.count, 1)
        XCTAssertTrue(result.skipped[0].reason.contains("safety policy"), result.skipped[0].reason)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.path))
    }

    /// Wrong-platform native dirs under the editor-extension scan roots stay cleanable.
    func testWin32DirUnderEditorExtensionsIsCleanable() async throws {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: ".vscode/extensions/pare-test-\(UUID().uuidString)/win32-x64")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent()) }
        let engine = makeEngine()

        let result = try await engine.clean(
            findings: [finding(for: dir, category: .developerPackageCaches)],
            profileName: "test"
        )

        XCTAssertEqual(result.succeeded.count, 1, "skipped: \(result.skipped)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
    }

    func testIsCleanableWrongPlatformPathSemantics() {
        // Top-level Downloads binary — allowed.
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        XCTAssertTrue(ScanPolicy.isCleanableWrongPlatformPath(
            URL(fileURLWithPath: "\(home)/Downloads/Setup.exe")))
        // Native dir under a scanned root — allowed.
        XCTAssertTrue(ScanPolicy.isCleanableWrongPlatformPath(
            FileManager.default.homeDirectoryForCurrentUser.appending(path: ".vscode/extensions/pkg/win32/lib.dll")))
        XCTAssertTrue(ScanPolicy.isCleanableWrongPlatformPath(
            FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/JetBrains/GoLand/plugins/p/lib/linux")))
        // Bare platform component elsewhere — blocked.
        XCTAssertFalse(ScanPolicy.isCleanableWrongPlatformPath(
            URL(fileURLWithPath: "/Users/t/Documents/linux/notes.txt")))
        XCTAssertFalse(ScanPolicy.isCleanableWrongPlatformPath(
            URL(fileURLWithPath: "/Users/t/Projects/win32/main.c")))
    }

    // MARK: - R0.2: exclusions honored at cleanup time

    /// A path excluded AFTER the scan must still be skipped by the engine.
    func testExcludedPathIsSkippedAtCleanupTime() async throws {
        let cacheDir = root.appending(path: "Library/Caches/com.pare.test")
        let dir = try makeDirectory(at: cacheDir.appending(path: "excluded-cache"))
        let engine = CleanupEngineFixture.make(
            store: CleanupTransactionStore(directory: storeDir),
            projectRootsProvider: { [] },
            exclusionsProvider: { ExclusionList(entries: [ExclusionEntry(path: dir.path)]) }
        )

        let result = try await engine.clean(
            findings: [finding(for: dir, category: .userCaches)],
            profileName: "test"
        )

        XCTAssertEqual(result.succeeded.count, 0)
        XCTAssertEqual(result.skipped.count, 1)
        XCTAssertTrue(result.skipped[0].reason.contains("Excluded"), result.skipped[0].reason)
        // R1.1: skip reasons are typed, not stringly.
        if case .excludedByUser = result.skipped[0].error {} else {
            XCTFail("expected .excludedByUser, got \(result.skipped[0].error)")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.path))
    }

    func testExcludedDescendantBlocksTrashOfItsParentFinding() async throws {
        let parent = try makeDirectory(at: root.appending(path: "Library/Caches/parent-cache"))
        let protected = parent.appending(path: "payload.bin")
        let engine = CleanupEngineFixture.make(
            store: CleanupTransactionStore(directory: storeDir),
            exclusionsProvider: { ExclusionList(entries: [ExclusionEntry(path: protected.path, matchType: .exact)]) }
        )

        let result = try await engine.clean(
            findings: [finding(for: parent, category: .userCaches)],
            profileName: "test"
        )

        XCTAssertTrue(result.succeeded.isEmpty)
        XCTAssertEqual(result.skipped.first?.error.localizedDescription.contains("Excluded"), true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: protected.path))
    }

    func testSymlinkInFindingPathBlocksTrash() async throws {
        let target = try makeDirectory(at: root.appending(path: "Library/Caches/real-cache"))
        let alias = root.appending(path: "Library/Caches/alias-cache")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: target)
        let engine = CleanupEngineFixture.make(
            store: CleanupTransactionStore(directory: storeDir),
            exclusionsProvider: { .empty }
        )

        let result = try await engine.clean(
            findings: [finding(for: alias.appending(path: "payload.bin"), category: .userCaches)],
            profileName: "test"
        )

        XCTAssertTrue(result.succeeded.isEmpty)
        guard case .some(.symbolicLinkBlocked(_)) = result.skipped.first?.error else {
            return XCTFail("expected symlink path to be blocked")
        }
        XCTAssertEqual(
            result.skipped.first?.reason,
            "Skipped: path goes through a symbolic link: \(alias.appending(path: "payload.bin").path)"
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: alias.path))
    }

    /// `/var` is a system alias for `/private/var`; a finding spelled through it must still be trashed.
    func testVarFoldersAliasSpellingIsNotTreatedAsUserSymlink() async throws {
        let canonicalTemp = ScanPolicy.canonicalPathURL(
            URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
        ).path
        guard canonicalTemp.hasPrefix("/private/var/folders/") else {
            throw XCTSkip("temporary directory is not under /var/folders")
        }
        let base = URL(fileURLWithPath: String(canonicalTemp.dropFirst("/private".count)))
            .appending(path: "CleanupVarAlias-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let cache = try makeDirectory(at: base.appending(path: "Library/Caches/alias-cache"))
        let trash = root.appending(path: "FakeTrash")
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        let engine = CleanupEngineFixture.make(
            store: CleanupTransactionStore(directory: storeDir),
            projectRootsProvider: { [] },
            exclusionsProvider: { .empty },
            now: { .distantFuture },
            trashItem: { url in
                let destination = trash.appending(path: url.lastPathComponent)
                try FileManager.default.moveItem(at: url, to: destination)
                return destination
            }
        )

        XCTAssertTrue(cache.path.hasPrefix("/var/folders/"))
        let result = try await engine.clean(findings: [finding(for: cache, category: .userCaches)], profileName: "test")

        XCTAssertEqual(result.succeeded.map(\.originalPath), [cache.path], "\(result.skipped.map(\.reason))")
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: trash.appending(path: "alias-cache").path))
    }

    // MARK: - R0.4: durable undo record

    /// If the undo record cannot be persisted, the engine must abort BEFORE
    /// trashing anything — never delete without a durable undo record.
    func testCleanupAbortsWhenUndoRecordCannotBePersisted() async throws {
        // Occupy the store directory path with a FILE so createDirectory fails.
        let blockedStorePath = root.appending(path: "blocked-store")
        try Data("not a directory".utf8).write(to: blockedStorePath)

        let cacheDir = root.appending(path: "Library/Caches/com.pare.test")
        let dir = try makeDirectory(at: cacheDir.appending(path: "victim-cache"))
        let engine = CleanupEngineFixture.make(
            store: CleanupTransactionStore(directory: blockedStorePath),
            projectRootsProvider: { [] },
            exclusionsProvider: { .empty }
        )

        let result = try await engine.clean(
            findings: [finding(for: dir, category: .userCaches)],
            profileName: "test"
        )

        XCTAssertEqual(result.succeeded.count, 0)
        XCTAssertNotNil(result.transactionSaveError)
        XCTAssertEqual(result.skipped.count, 1)
        XCTAssertTrue(result.skipped[0].reason.contains("undo record"), result.skipped[0].reason)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.path),
                      "file must NOT be trashed when the undo record cannot be written")
    }

    /// Normal path: the transaction is persisted with all items and no save error.
    func testUndoRecordPersistedWithAllItemsAfterClean() async throws {
        let cacheDir = root.appending(path: "Library/Caches/com.pare.test")
        let a = try makeDirectory(at: cacheDir.appending(path: "cache-a"))
        let b = try makeDirectory(at: cacheDir.appending(path: "cache-b"))
        let store = CleanupTransactionStore(directory: storeDir)
        let engine = CleanupEngineFixture.make(
            store: store,
            projectRootsProvider: { [] },
            exclusionsProvider: { .empty }
        )

        let result = try await engine.clean(
            findings: [finding(for: a, category: .userCaches), finding(for: b, category: .userCaches)],
            profileName: "test"
        )

        XCTAssertEqual(result.succeeded.count, 2, "skipped: \(result.skipped)")
        XCTAssertNil(result.transactionSaveError)
        let persisted = try store.loadAll()
        XCTAssertEqual(persisted.count, 1)
        XCTAssertEqual(persisted.first?.items.count, 2)
        XCTAssertEqual(persisted.first?.id, result.transaction?.id)
    }

    /// A run where everything is skipped must not leave an empty transaction record.
    func testSkipOnlyRunLeavesNoEmptyTransactionRecord() async throws {
        let dir = try makeDirectory(at: root.appending(path: "Documents/foo/build"))
        let store = CleanupTransactionStore(directory: storeDir)
        let engine = CleanupEngineFixture.make(
            store: store,
            projectRootsProvider: { [] },
            exclusionsProvider: { .empty }
        )

        let result = try await engine.clean(findings: [finding(for: dir)], profileName: "test")

        XCTAssertEqual(result.succeeded.count, 0)
        XCTAssertTrue(try store.loadAll().isEmpty,
                      "skip-only run must not persist an empty undo record")
    }

    // MARK: - R0.7: undo honesty

    /// Restore failures must be reported with reasons — never silently dropped.
    func testRestoreReportsFailureWhenTrashItemMissing() async {
        let engine = makeEngine()
        let item = CleanupItem(
            originalPath: root.appending(path: "gone.bin").path,
            trashedPath: root.appending(path: "not-in-trash.bin").path,
            sizeBytes: 10,
            reason: "test",
            riskLevel: .safe
        )
        let tx = CleanupTransaction(profileName: "test", isDryRun: false, items: [item])

        let outcome = await engine.restore(transaction: tx)

        XCTAssertTrue(outcome.restored.isEmpty)
        XCTAssertEqual(outcome.failed, [RestoreFailure(path: item.originalPath, reason: .notInTrash)])
        XCTAssertEqual(outcome.failed.first?.message, "No longer in the Trash.")
    }

    func testRestoreFailsWithoutRecordedTrashPath() async {
        let item = CleanupItem(
            originalPath: root.appending(path: "orphan.bin").path, trashedPath: nil,
            sizeBytes: 10, reason: "test", riskLevel: .safe
        )

        let outcome = await makeEngine().restore(
            transaction: CleanupTransaction(profileName: "test", isDryRun: false, items: [item])
        )

        XCTAssertEqual(outcome.failed, [RestoreFailure(path: item.originalPath, reason: .noTrashLocation)])
    }

    // MARK: - R0.3: fail-closed age gates

    /// Unreadable attributes must block the unused-age check (previously passed open).
    func testPassesUnusedAgeFailsClosedForUnreadableAttributes() {
        let missing = URL(fileURLWithPath: "/private/tmp/does-not-exist-\(UUID().uuidString)")
        XCTAssertFalse(ScanPolicy.passesUnusedAge(for: missing, minimumAgeSeconds: 60))
    }

    /// A missing date must fail an active age gate (previously passed open),
    /// while a nil gate still passes.
    func testPassesMinimumAgeFailsClosedWhenDateMissing() {
        let noDates = URLResourceValues()
        XCTAssertFalse(ScanPolicy.passesMinimumAge(for: noDates, minimumAgeSeconds: 60))
        XCTAssertTrue(ScanPolicy.passesMinimumAge(for: noDates, minimumAgeSeconds: nil))
    }
}
