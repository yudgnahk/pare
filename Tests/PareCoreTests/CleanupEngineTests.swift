import XCTest
@testable import PareCore

final class CleanupEngineTests: XCTestCase {

    // MARK: - Helpers

    private var tempDir: URL!
    private var storeDir: URL!

    override func setUpWithError() throws {
        // Place test files under a path that contains "/Library/Caches/" so
        // ScanPolicy.isLowImpactPath returns true and the CleanupEngine policy
        // guard doesn't skip them during tests.
        let base = URL(fileURLWithPath: "/private/tmp/CleanupEngineTests-\(UUID().uuidString)")
        tempDir = base.appending(path: "Library/Caches/com.pare.test")
        storeDir = URL(fileURLWithPath: "/private/tmp/CleanupEngineStore-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        // Remove the top-level test root (two levels above tempDir).
        let testRoot = tempDir.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        try? FileManager.default.removeItem(at: testRoot)
        try? FileManager.default.removeItem(at: storeDir)
    }

    /// Creates a real file under a `/Library/Caches/` path so `ScanPolicy.isLowImpactPath`
    /// accepts it, and returns the matching `ScanFinding`.
    private func makeTempFile(
        name: String,
        sizeBytes: Int64 = 1024,
        ageSeconds: TimeInterval = 5 * 24 * 60 * 60,
        riskLevel: RiskLevel = .safe,
        category: ScanCategory = .userCaches,
        reason: String = "Test cache file"
    ) throws -> (url: URL, finding: ScanFinding) {
        let url = tempDir.appendingPathComponent(name)
        let data = Data(repeating: 0x41, count: Int(sizeBytes))
        try data.write(to: url)

        // Back-date the file modification time.
        let oldDate = Date().addingTimeInterval(-ageSeconds)
        try FileManager.default.setAttributes(
            [.modificationDate: oldDate],
            ofItemAtPath: url.path
        )

        let finding = ScanFinding(
            category: category,
            riskLevel: riskLevel,
            reason: reason,
            path: url.path,
            sizeBytes: sizeBytes,
            lastUsed: oldDate,
            confidence: 0.95
        )
        return (url, finding)
    }

    private func makeStore() -> CleanupTransactionStore {
        CleanupTransactionStore(directory: storeDir)
    }

    // MARK: - CleanupEngine: safe path moves to Trash

    func testCleanMovesSafeFileToTrash() async throws {
        let (_, finding) = try makeTempFile(name: "safe-cache.bin")
        let engine = CleanupEngineFixture.make(store: makeStore())

        let result = try await engine.clean(findings: [finding], profileName: "test")

        XCTAssertEqual(result.succeeded.count, 1)
        XCTAssertEqual(result.skipped.count, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: finding.path),
                       "File should have been moved to Trash")
    }

    // MARK: - CleanupEngine: ADVANCED risk is always blocked

    func testCleanBlocksAdvancedRiskFindings() async throws {
        let (_, finding) = try makeTempFile(name: "docker.raw", riskLevel: .advanced, reason: "Docker VM disk image")
        let engine = CleanupEngineFixture.make(store: makeStore())

        let result = try await engine.clean(findings: [finding], profileName: "test")

        XCTAssertEqual(result.succeeded.count, 0)
        XCTAssertEqual(result.skipped.count, 1)
        // Temp path is not under Docker VM tree; advanced risk still blocks.
        XCTAssertTrue(
            result.skipped[0].reason.contains("ADVANCED")
                || result.skipped[0].reason.contains("Docker VM"),
            result.skipped[0].reason
        )
        // File must still exist on disk.
        XCTAssertTrue(FileManager.default.fileExists(atPath: finding.path))
    }

    /// Even if a finding is mis-tagged `.safe`, Docker VM disk paths must never be trashed.
    func testCleanBlocksDockerRawPathRegardlessOfRiskLevel() async throws {
        let tmp = FileManager.default.temporaryDirectory
            .appending(path: "pare_docker_never_delete_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let dockerRawDir = tmp.appending(
            path: "Library/Containers/com.docker.docker/Data/vms/0/data"
        )
        try FileManager.default.createDirectory(at: dockerRawDir, withIntermediateDirectories: true)
        let dockerRaw = dockerRawDir.appending(path: "Docker.raw")
        try Data(repeating: 0xCD, count: 4096).write(to: dockerRaw)

        // Deliberately wrong risk — path ban must still win.
        let finding = ScanFinding(
            category: .developerPackageCaches,
            riskLevel: .safe,
            reason: "mis-tagged as safe",
            path: dockerRaw.path,
            sizeBytes: 4096,
            lastUsed: nil,
            confidence: 1.0
        )
        let engine = CleanupEngineFixture.make(store: makeStore())
        let result = try await engine.clean(findings: [finding], profileName: "test")

        XCTAssertEqual(result.succeeded.count, 0)
        XCTAssertEqual(result.skipped.count, 1)
        XCTAssertTrue(result.skipped[0].reason.contains("Docker VM")
                      || result.skipped[0].reason.contains("volume"),
                      result.skipped[0].reason)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dockerRaw.path),
                      "Docker.raw must remain on disk")
    }

    /// Mis-tagged Spotlight cache must never be trashed (forces reindex).
    func testCleanBlocksSearchIndexSensitivePathRegardlessOfRiskLevel() async throws {
        let base = URL(fileURLWithPath: "/private/tmp/CleanupEngineSpotlight-\(UUID().uuidString)")
        let spotlightDir = base.appending(path: "Library/Caches/com.apple.Spotlight")
        defer { try? FileManager.default.removeItem(at: base) }

        try FileManager.default.createDirectory(at: spotlightDir, withIntermediateDirectories: true)
        let cacheFile = spotlightDir.appending(path: "Cache.db")
        try Data(repeating: 0xAB, count: 2048).write(to: cacheFile)
        let oldDate = Date().addingTimeInterval(-10 * 24 * 60 * 60)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: cacheFile.path)

        let finding = ScanFinding(
            category: .userCaches,
            riskLevel: .safe,
            reason: "mis-tagged as safe user cache",
            path: cacheFile.path,
            sizeBytes: 2048,
            lastUsed: oldDate,
            confidence: 1.0
        )
        let engine = CleanupEngineFixture.make(store: makeStore())
        let result = try await engine.clean(findings: [finding], profileName: "test")

        XCTAssertEqual(result.succeeded.count, 0)
        XCTAssertEqual(result.skipped.count, 1)
        XCTAssertTrue(
            result.skipped[0].reason.contains("Search-index")
                || result.skipped[0].reason.contains("Spotlight"),
            result.skipped[0].reason
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: cacheFile.path),
                      "Spotlight cache must remain on disk")
    }

    // MARK: - CleanupEngine: missing file is skipped gracefully

    func testCleanSkipsMissingFile() async throws {
        let finding = ScanFinding(
            category: .userCaches,
            riskLevel: .safe,
            reason: "Ghost file",
            path: "/tmp/does-not-exist-\(UUID().uuidString).bin",
            sizeBytes: 1024,
            lastUsed: nil,
            confidence: 0.9
        )
        let engine = CleanupEngineFixture.make(store: makeStore())

        let result = try await engine.clean(findings: [finding], profileName: "test")

        XCTAssertEqual(result.succeeded.count, 0)
        XCTAssertEqual(result.skipped.count, 1)
    }

    // MARK: - Dry-run: no files are moved and nothing is persisted

    func testDryRunDoesNotDeleteFiles() async throws {
        let (_, finding) = try makeTempFile(name: "dryrun-cache.bin")
        let engine = CleanupEngineFixture.make(store: makeStore())

        let result = try await engine.clean(findings: [finding], profileName: "test", dryRun: true)

        XCTAssertEqual(result.succeeded.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: finding.path),
                      "Dry-run must not delete files")
        XCTAssertTrue(result.transaction?.isDryRun == true)
        // Dry-run items have no trashedPath.
        XCTAssertNil(result.succeeded.first?.trashedPath)
    }

    func testDryRunIsNotPersisted() async throws {
        let (_, finding) = try makeTempFile(name: "dryrun-store.bin")
        let store = makeStore()
        let engine = CleanupEngineFixture.make(store: store)

        let result = try await engine.clean(findings: [finding], profileName: "test", dryRun: true)

        XCTAssertNotNil(result.transaction)
        XCTAssertNil(result.transactionSaveError)
        XCTAssertTrue(try store.loadAll().isEmpty, "Dry runs must not appear in History")
    }

    func testDryRunTotalBytesFreedIsZero() async throws {
        let (_, finding) = try makeTempFile(name: "dryrun2.bin", sizeBytes: 2048)
        let engine = CleanupEngineFixture.make(store: makeStore())

        let result = try await engine.clean(findings: [finding], profileName: "test", dryRun: true)

        XCTAssertEqual(result.transaction?.totalBytesFreed, 0)
        XCTAssertEqual(result.transaction?.totalBytesCandidates, 2048)
    }

    // MARK: - Quick Clean: only safe-risk findings are processed

    func testQuickCleanFiltersToSafeOnly() async throws {
        let (_, safeFile) = try makeTempFile(name: "qc-safe.bin", riskLevel: .safe)
        let (_, reviewFile) = try makeTempFile(name: "qc-review.bin", riskLevel: .review)
        let (_, advancedFile) = try makeTempFile(name: "qc-advanced.bin", riskLevel: .advanced)
        let engine = CleanupEngineFixture.make(store: makeStore())

        let result = try await engine.quickClean(
            findings: [safeFile, reviewFile, advancedFile],
            profileName: "test",
            dryRun: true
        )

        // Only the safe finding is in the dry-run candidates.
        XCTAssertEqual(result.succeeded.count, 1)
        XCTAssertEqual(result.succeeded.first?.originalPath, safeFile.path)
    }

    // MARK: - Transaction store: persist and reload

    func testTransactionStoreRoundtrip() throws {
        let store = makeStore()
        let item = CleanupItem(
            originalPath: "/Users/test/Library/Caches/foo.bin",
            trashedPath: "~/.Trash/foo.bin",
            sizeBytes: 512,
            reason: "Test cache",
            riskLevel: .safe
        )
        let transaction = CleanupTransaction(profileName: "baseline", isDryRun: false, items: [item])

        try store.save(transaction)

        let loaded = try store.loadAll()
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded.first?.id, transaction.id)
        XCTAssertEqual(loaded.first?.items.first?.originalPath, item.originalPath)
        XCTAssertEqual(loaded.first?.items.first?.riskLevel, .safe)
    }

    func testTransactionStoreLoadById() throws {
        let store = makeStore()
        let transaction = CleanupTransaction(profileName: "developer", isDryRun: true, items: [])
        try store.save(transaction)

        let loaded = try store.load(id: transaction.id)
        XCTAssertEqual(loaded?.id, transaction.id)
        XCTAssertTrue(loaded?.isDryRun == true)
    }

    func testTransactionStoreReturnsEmptyWhenNoDirectory() throws {
        let store = makeStore()
        let transactions = try store.loadAll()
        XCTAssertTrue(transactions.isEmpty)
    }

    // MARK: - ScanPolicy: app-state sensitive markers are blocked

    func testAppStateSensitiveMarkersAreBlocked() {
        let settingsURL = URL(fileURLWithPath: "/Users/test/Library/Application Support/Code/User/settings.json")
        let gitCredURL = URL(fileURLWithPath: "/Users/test/.git-credentials")
        let sshURL = URL(fileURLWithPath: "/Users/test/.ssh/id_rsa")

        XCTAssertFalse(ScanPolicy.isLowImpactPath(settingsURL),
                       "VS Code settings.json must be blocked")
        XCTAssertFalse(ScanPolicy.isLowImpactPath(gitCredURL),
                       ".git-credentials must be blocked")
        XCTAssertFalse(ScanPolicy.isLowImpactPath(sshURL),
                       "SSH keys must be blocked")
        XCTAssertTrue(ScanPolicy.containsAppStateSensitiveMarker(settingsURL))
        XCTAssertTrue(ScanPolicy.containsAppStateSensitiveMarker(sshURL))
    }

    // MARK: - Directory finding: nested sensitive / app-state markers

    /// Builds an aged directory finding under the low-impact cache root.
    private func makeTempDirectoryFinding(
        name: String,
        ageSeconds: TimeInterval = 5 * 24 * 60 * 60
    ) throws -> (url: URL, finding: ScanFinding) {
        let url = tempDir.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let oldDate = Date().addingTimeInterval(-ageSeconds)
        try FileManager.default.setAttributes(
            [.modificationDate: oldDate, .creationDate: oldDate],
            ofItemAtPath: url.path
        )
        let finding = ScanFinding(
            category: .userCaches,
            riskLevel: .safe,
            reason: "Test cache folder",
            path: url.path,
            sizeBytes: 4096,
            lastUsed: oldDate,
            confidence: 0.95
        )
        return (url, finding)
    }

    func testDirectorySensitiveContentFindsNestedCookies() throws {
        let folder = tempDir.appendingPathComponent("app-cache-sensitive")
        let nested = folder.appendingPathComponent("sub/Cookies")
        try FileManager.default.createDirectory(at: nested.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: nested)

        XCTAssertEqual(ScanPolicy.directorySensitiveContent(under: folder), .found)
    }

    func testDirectorySensitiveContentFindsNestedAppState() throws {
        // Full path must contain the app-state marker substring.
        let folder = tempDir.appendingPathComponent("Library/Application Support/Code/User")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: folder.appendingPathComponent("settings.json"))

        let root = tempDir.appendingPathComponent("Library")
        XCTAssertEqual(ScanPolicy.directorySensitiveContent(under: root), .found)
    }

    func testDirectorySensitiveContentFindsNestedVMBundle() throws {
        let folder = tempDir.appendingPathComponent("build")
        let bundle = folder.appendingPathComponent("x.utm")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: bundle.appendingPathComponent("config.plist"))

        XCTAssertEqual(ScanPolicy.directorySensitiveContent(under: folder), .found)
    }

    func testDirectorySensitiveContentClearWhenNoMarkers() throws {
        let folder = tempDir.appendingPathComponent("app-cache-clean")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: folder.appendingPathComponent("blob.bin"))

        XCTAssertEqual(ScanPolicy.directorySensitiveContent(under: folder), .clear)
    }

    func testDirectorySensitiveContentBudgetExhaustedFailsClosed() throws {
        let folder = tempDir.appendingPathComponent("app-cache-huge")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for i in 0..<5 {
            try Data("x".utf8).write(to: folder.appendingPathComponent("f\(i).bin"))
        }

        XCTAssertEqual(
            ScanPolicy.directorySensitiveContent(under: folder, entryBudget: 2, timeBudget: 60),
            .budgetExhausted
        )
    }

    func testDirectorySensitiveContentDoesNotFollowSymlinks() throws {
        let folder = tempDir.appendingPathComponent("app-cache-link")
        let outside = tempDir.appendingPathComponent("outside-Cookies")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("secret".utf8).write(to: outside)
        try FileManager.default.createSymbolicLink(
            at: folder.appendingPathComponent("link"),
            withDestinationURL: outside
        )

        // Symlink leaf named "link" is not a marker; destination is not walked.
        XCTAssertEqual(ScanPolicy.directorySensitiveContent(under: folder), .clear)
    }

    func testCleanSkipsDirectoryWithNestedSensitiveMarker() async throws {
        let (folder, finding) = try makeTempDirectoryFinding(name: "vendor-cache")
        let nested = folder.appendingPathComponent("db/login-state.sqlite")
        try FileManager.default.createDirectory(at: nested.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: nested)
        // Nested writes bump the folder mtime; re-age so the age gate does not fire first.
        let oldDate = finding.lastUsed ?? Date().addingTimeInterval(-5 * 24 * 60 * 60)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: nested.path)
        try FileManager.default.setAttributes(
            [.modificationDate: oldDate, .creationDate: oldDate],
            ofItemAtPath: nested.deletingLastPathComponent().path
        )
        try FileManager.default.setAttributes(
            [.modificationDate: oldDate, .creationDate: oldDate],
            ofItemAtPath: folder.path
        )

        let result = try await CleanupEngineFixture.make(store: makeStore())
            .clean(findings: [finding], profileName: "test")

        XCTAssertEqual(result.succeeded.count, 0)
        XCTAssertEqual(result.skipped.count, 1)
        guard case .holdsProtectedContent = result.skipped.first?.error else {
            return XCTFail("expected holdsProtectedContent, got \(String(describing: result.skipped.first?.error))")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
    }

    func testCleanTrashesDirectoryWithoutSensitiveDescendants() async throws {
        let (folder, finding) = try makeTempDirectoryFinding(name: "safe-vendor-cache")
        let blob = folder.appendingPathComponent("blob.bin")
        try Data(repeating: 0x41, count: 512).write(to: blob)
        // Nested writes bump the folder mtime; re-age so the age gate does not fire first.
        let oldDate = finding.lastUsed ?? Date().addingTimeInterval(-5 * 24 * 60 * 60)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: blob.path)
        try FileManager.default.setAttributes(
            [.modificationDate: oldDate, .creationDate: oldDate],
            ofItemAtPath: folder.path
        )

        let result = try await CleanupEngineFixture.make(store: makeStore())
            .clean(findings: [finding], profileName: "test")

        XCTAssertEqual(result.succeeded.count, 1, "\(result.skipped.map(\.reason))")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    // MARK: - ScanFinding: reason is propagated from rule

    func testScanFindingCarriesReason() async {
        let dir = URL(fileURLWithPath: "/tmp/reason-test")
        let file = dir.appendingPathComponent("file.cache")
        let files = [ScannedFile(url: file, sizeBytes: 100, lastModified: nil)]

        struct FixedRule: ScanRule {
            let id = "reason-rule"
            let title = "Reason Rule"
            let reason = "Test rule reason"
            let category: ScanCategory = .userCaches
            let riskLevel: RiskLevel = .safe
            let confidence: Double = 1.0
            func targetDirectories(environment: ScanEnvironment) -> [URL] { [URL(fileURLWithPath: "/tmp/reason-test")] }
            func include(fileURL: URL, resourceValues: URLResourceValues) -> Bool { true }
        }

        struct FixedTraversal: FileTraversing {
            let files: [ScannedFile]
            func collectFiles(in directories: [URL]) async -> [ScannedFile] { files }
        }

        let runner = ScanRunner(
            environment: ScanEnvironment(homeDirectory: URL(fileURLWithPath: "/Users/test")),
            traversal: FixedTraversal(files: files)
        )
        let report = await runner.run(rules: [FixedRule()])
        XCTAssertEqual(report.findings.first?.reason, "Test rule reason")
    }
}
