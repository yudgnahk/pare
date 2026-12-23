import XCTest
@testable import PareCore

/// `deletesCachesPermanently` removes rebuildable caches for good, and only after every cleanup gate has passed.
final class PermanentCacheDeleteTests: XCTestCase {

    private var root: URL!
    private var home: URL!
    private var store: CleanupTransactionStore!
    private var removed: PathLog!
    private var trashed: PathLog!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: "/private/tmp/PermanentCacheDelete-\(UUID().uuidString)")
        home = root.appending(path: "home")
        store = CleanupTransactionStore(directory: storeDirectory)
        removed = PathLog()
        trashed = PathLog()
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appending(path: "Trash"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Routes

    func testDefaultStillTrashesEverything() async throws {
        let cache = try makeFolder(".npm/_cacache")

        let result = try await makeEngine().clean(findings: [finding(cache)], profileName: "test")

        let item = try XCTUnwrap(result.succeeded.first)
        XCTAssertEqual(item.route, .trash)
        XCTAssertNotNil(item.trashedPath)
        XCTAssertEqual(trashed.paths, [cache.path])
        XCTAssertEqual(removed.paths, [])
    }

    func testEveryListedCacheIsDeletedPermanently() async throws {
        let browser = ["Google/Chrome/GrShaderCache", "Google/Chrome/Default/GPUCache"]
            .map { "Library/Application Support/" + $0 }
        for path in ScanPolicy.permanentlyDeletableCachePaths + browser {
            let cache = try makeFolder(path)
            let category: ScanCategory = browser.contains(path) ? .browserCaches : .developerPackageCaches

            let result = try await makeEngine().quickClean(
                findings: [finding(cache, category)], profileName: "test", deletesCachesPermanently: true
            )

            XCTAssertEqual(result.succeeded.map(\.route), [.permanent], "\(path): \(result.skipped.map(\.reason))")
            XCTAssertNil(result.succeeded.first?.trashedPath, path)
            XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path), path)
        }
        XCTAssertEqual(trashed.paths, [])
    }

    func testMixedBatchSplitsByRouteAndPersistsIt() async throws {
        let cache = try makeFolder(".npm/_cacache")
        let unknown = try makeFolder("Library/Caches/com.example.unknown")
        let review = try makeFolder(".cargo/git/db")

        let result = try await makeEngine().deepClean(
            findings: [finding(cache), finding(unknown, .userCaches), finding(review, risk: .review)],
            profileName: "test", confirmed: true, deletesCachesPermanently: true
        )

        XCTAssertEqual(result.succeeded.map(\.route), [.permanent, .trash, .trash], "\(result.skipped.map(\.reason))")
        XCTAssertEqual(removed.paths, [cache.path])
        XCTAssertEqual(trashed.paths, [unknown.path, review.path])
        let saved = try XCTUnwrap(try store.loadAll().first)
        XCTAssertEqual(saved.items.map(\.route), [.permanent, .trash, .trash])
        XCTAssertEqual(saved.permanentlyDeletedBytes, 4096)
        XCTAssertEqual(saved.trashedBytes, 8192)
        XCTAssertTrue(saved.unfinishedDeletions.isEmpty)
    }

    func testDryRunReportsEachRouteAndTouchesNothing() async throws {
        let cache = try makeFolder(".npm/_cacache")
        let unknown = try makeFolder("Library/Caches/com.example.unknown")
        let findings = [finding(cache), finding(unknown, .userCaches)]

        let optedIn = try await makeEngine().clean(
            findings: findings, profileName: "test", dryRun: true, deletesCachesPermanently: true
        )
        let byDefault = try await makeEngine().clean(findings: findings, profileName: "test", dryRun: true)

        XCTAssertEqual(optedIn.succeeded.map(\.route), [.permanent, .trash])
        XCTAssertEqual(byDefault.succeeded.map(\.route), [.trash, .trash])
        XCTAssertEqual(removed.paths + trashed.paths, [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: cache.path))
        XCTAssertEqual(try store.loadAll().count, 0)
    }

    // MARK: - Gates

    func testExcludedCacheIsKept() async throws {
        let cache = try makeFolder(".npm/_cacache")
        let exclusions = ExclusionList(entries: [ExclusionEntry(path: cache.path)])

        let result = try await makeEngine(exclusions: exclusions).clean(
            findings: [finding(cache)], profileName: "test", deletesCachesPermanently: true
        )

        guard case .some(.excludedByUser(_)) = result.skipped.first?.error else {
            return XCTFail("expected .excludedByUser, got \(result.skipped)")
        }
        XCTAssertEqual(removed.paths, [])
    }

    func testCacheHoldingSensitiveContentIsKept() async throws {
        let cache = try makeFolder(".npm/_cacache")
        try Data("x".utf8).write(to: cache.appending(path: "Cookies"))

        let result = try await makeEngine().clean(
            findings: [finding(cache)], profileName: "test", deletesCachesPermanently: true
        )

        guard case .some(.holdsProtectedContent(_)) = result.skipped.first?.error else {
            return XCTFail("expected .holdsProtectedContent, got \(result.skipped)")
        }
        XCTAssertEqual(removed.paths, [])
    }

    func testSymlinkedParentIsRefused() async throws {
        let real = try makeFolder("elsewhere/_cacache")
        try FileManager.default.createSymbolicLink(
            at: home.appending(path: ".npm"), withDestinationURL: real.deletingLastPathComponent()
        )

        let result = try await makeEngine().clean(
            findings: [finding(home.appending(path: ".npm/_cacache"))], profileName: "test", deletesCachesPermanently: true
        )

        guard case .some(.symbolicLinkBlocked(_)) = result.skipped.first?.error else {
            return XCTFail("expected .symbolicLinkBlocked, got \(result.skipped)")
        }
        XCTAssertEqual(removed.paths, [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: real.path))
    }

    /// The link can appear after the gates ran, so the deletion step looks again.
    func testDeletionStepRechecksSymlinks() throws {
        let real = try makeFolder("elsewhere")
        let link = home.appending(path: "link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)

        let failure = makeDeletion().delete(link)

        guard case .some(.symbolicLinkBlocked(_)) = failure else {
            return XCTFail("expected .symbolicLinkBlocked, got \(String(describing: failure))")
        }
        XCTAssertEqual(removed.paths, [])
    }

    func testCacheInUseIsKept() async throws {
        let cache = try makeFolder(".npm/_cacache")
        let snapshot = OpenFileSnapshot(lsofFieldOutput: "p42\ncnode\nn\(cache.path)/payload.bin\n")

        let result = try await makeEngine(snapshot: snapshot).clean(
            findings: [finding(cache)], profileName: "test", deletesCachesPermanently: true
        )

        guard case .some(.inUse(_, holder: "node (pid 42)")) = result.skipped.first?.error else {
            return XCTFail("expected .inUse, got \(result.skipped)")
        }
        XCTAssertEqual(removed.paths, [])
    }

    /// A lone file passes the heuristics without a snapshot, which is enough for the Trash but not for a permanent delete.
    func testNoOpenFileSnapshotRefusesAPermanentDelete() async throws {
        let object = try makeFolder("Library/Caches/Yarn/v6").appending(path: "payload.bin")
        let engine = makeEngine(snapshot: nil)

        let permanent = try await engine.clean(
            findings: [finding(object)], profileName: "test", deletesCachesPermanently: true
        )

        XCTAssertEqual(permanent.succeeded.count, 0)
        XCTAssertTrue(permanent.inUseCheckUnavailable)
        XCTAssertEqual(removed.paths + trashed.paths, [], "refused, not sent to the Trash instead")

        let trash = try await engine.clean(findings: [finding(object)], profileName: "test")
        XCTAssertEqual(trash.succeeded.map(\.route), [.trash])
    }

    func testMountedVolumeOrUnknownMountListIsRefused() async throws {
        let cache = try makeFolder(".npm/_cacache")
        let mountLists: [[String]?] = [[cache.path], [cache.path + "/disk"], nil]
        for mounts in mountLists {
            let result = try await makeEngine(deletion: makeDeletion(mounts: mounts)).clean(
                findings: [finding(cache)], profileName: "test", deletesCachesPermanently: true
            )

            guard case .some(.mountPointBlocked(_)) = result.skipped.first?.error else {
                XCTFail("expected .mountPointBlocked for \(String(describing: mounts)), got \(result.skipped)")
                continue
            }
            XCTAssertNil(result.transaction, "nothing was removed")
        }
        XCTAssertEqual(removed.paths, [])
        XCTAssertEqual(try store.loadAll().count, 0)
    }

    // MARK: - Failure

    func testHalfFinishedFolderDeleteIsRecordedAndNeverRetried() async throws {
        let cache = try makeFolder(".npm/_cacache")
        try Data("x".utf8).write(to: cache.appending(path: "second.bin"))
        let log = try XCTUnwrap(removed)
        let deletion = PermanentCacheDeletion(removeItem: { url in
            log.append(url.path)
            try FileManager.default.removeItem(at: url.appending(path: "payload.bin"))
            throw CocoaError(.fileWriteNoPermission)
        }, mountPoints: { [] })

        let result = try await makeEngine(deletion: deletion).clean(
            findings: [finding(cache)], profileName: "test", deletesCachesPermanently: true
        )

        XCTAssertEqual(result.succeeded.count, 0)
        XCTAssertEqual(result.totalBytesFreed, 0)
        let skipped = try XCTUnwrap(result.skipped.first)
        guard case .permanentDeleteFailed(_, _, mayBePartial: true) = skipped.error else {
            return XCTFail("expected a partial failure, got \(skipped)")
        }
        XCTAssertTrue(skipped.reason.contains("part of this item may already be gone"), skipped.reason)
        XCTAssertEqual(removed.paths, [cache.path], "one attempt only")
        XCTAssertEqual(trashed.paths, [], "no fallback to the Trash")
        let saved = try XCTUnwrap(try store.loadAll().first)
        XCTAssertEqual(saved.items.count, 0)
        XCTAssertEqual(saved.unfinishedDeletions.map(\.originalPath), [cache.path])
    }

    func testFailedFileDeleteSaysNothingWasRemoved() async throws {
        let object = try makeFolder("Library/Caches/Yarn/v6").appending(path: "payload.bin")
        let deletion = PermanentCacheDeletion(
            removeItem: { _ in throw CocoaError(.fileWriteNoPermission) }, mountPoints: { [] }
        )

        let result = try await makeEngine(deletion: deletion).clean(
            findings: [finding(object)], profileName: "test", deletesCachesPermanently: true
        )

        let skipped = try XCTUnwrap(result.skipped.first)
        guard case .permanentDeleteFailed(_, _, mayBePartial: false) = skipped.error else {
            return XCTFail("expected an untouched failure, got \(skipped)")
        }
        XCTAssertTrue(skipped.reason.contains("nothing was removed"), skipped.reason)
        XCTAssertNil(result.transaction)
        XCTAssertEqual(try store.loadAll().count, 0)
    }

    /// Something else can remove an item between the gates and the delete; Pare must not claim a half-finished delete.
    func testItemThatIsAlreadyGoneIsNotFound() throws {
        let file = try makeFolder(".npm/_cacache").appending(path: "payload.bin")
        let vanishing = PermanentCacheDeletion(removeItem: { url in
            try FileManager.default.removeItem(at: url)
            throw CocoaError(.fileNoSuchFile)
        }, mountPoints: { [] })

        let results = [vanishing.delete(file), makeDeletion().delete(file)]

        for result in results {
            guard case .some(.fileNotFound(_)) = result else {
                XCTFail("expected .fileNotFound, got \(String(describing: result))")
                continue
            }
        }
        XCTAssertEqual(removed.paths, [])
    }

    /// `cache/link/../keep` is `cache/keep` on paper but a file beside the link's target on disk.
    func testPathWithRelativeComponentsIsRefused() async throws {
        let cache = try makeFolder(".npm/_cacache")
        let victim = try makeFolder("victim")
        let inner = try makeFolder("victim/sub")
        try FileManager.default.createSymbolicLink(at: cache.appending(path: "link"), withDestinationURL: inner)
        let path = cache.path + "/link/../payload.bin"
        let raw = ScanFinding(category: .developerPackageCaches, riskLevel: .safe, reason: "Test", path: path,
                              sizeBytes: 4096, lastUsed: nil, confidence: 1)

        for permanently in [true, false] {
            let result = try await makeEngine().clean(
                findings: [raw], profileName: "test", deletesCachesPermanently: permanently
            )
            guard case .some(.unsafePath(_)) = result.skipped.first?.error else {
                XCTFail("expected .unsafePath, got \(result.skipped)")
                continue
            }
        }
        XCTAssertEqual(removed.paths + trashed.paths, [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: victim.appending(path: "payload.bin").path))
        XCTAssertTrue(ScanPolicy.hasNoRelativeComponent("/Users/u/..cache/a.b/..."))
        XCTAssertFalse(ScanPolicy.hasNoRelativeComponent("/Users/u/./a"))
    }

    func testUnreadableFolderStopsAPermanentDeleteOnly() async throws {
        let cache = try makeFolder(".npm/_cacache")
        let locked = try makeFolder(".npm/_cacache/locked").path
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked) }

        let result = try await makeEngine().clean(
            findings: [finding(cache)], profileName: "test", deletesCachesPermanently: true
        )

        guard case .some(.contentsUnreadable(_)) = result.skipped.first?.error else {
            return XCTFail("expected .contentsUnreadable, got \(result.skipped)")
        }
        XCTAssertEqual(removed.paths, [])
        XCTAssertEqual(ScanPolicy.directorySensitiveContent(under: cache, home: home), .clear, "the Trash moves it whole")
    }

    func testEachPermanentFolderDeleteTakesAFreshOpenFileList() async throws {
        let folders = try [".npm/_cacache", ".cargo/git/db", ".cargo/registry/src"].map { try makeFolder($0) }
        let provider = CountingSnapshotProvider(snapshot: .nothingOpen)

        let result = try await makeEngine(openFiles: provider).clean(
            findings: folders.map { finding($0) }, profileName: "test", deletesCachesPermanently: true
        )

        XCTAssertEqual(result.succeeded.count, 3, "\(result.skipped.map(\.reason))")
        XCTAssertEqual(provider.calls, 3)
    }

    /// A file waiting for its group is checked again, on the same clock that ages the open-file list.
    func testFileOpenedWhileItsGroupWaitsIsKept() async throws {
        let file = try makeFolder("Library/Caches/Yarn/v6").appending(path: "payload.bin")
        let opened = OpenFileSnapshot(lsofFieldOutput: "p42\ncnode\nn\(file.path)\n")
        let check = InUseBatchCheck(openFiles: SequencedSnapshots([.nothingOpen, opened]),
                                    runningApps: FixedRunningAppsList(apps: []), refreshInterval: 0)

        let first = await check.holdersFailingClosed(for: [file.path])
        let second = await check.holdersFailingClosed(for: [file.path])

        XCTAssertEqual(first, [:])
        XCTAssertEqual(second, [file.path: "node (pid 42)"])
    }

    // MARK: - Record

    /// A crash at any point must find every deleted file on record, as finished or as started.
    func testEveryFileIsOnRecordBeforeItIsDeleted() async throws {
        let folder = try makeFolder("Library/Caches/Yarn/v6")
        let files = try (0..<45).map { index in
            let file = folder.appending(path: "file\(index).tgz")
            try Data("x".utf8).write(to: file)
            return file
        }
        let records = try XCTUnwrap(store)
        let log = try XCTUnwrap(removed)
        let deletion = PermanentCacheDeletion(removeItem: { url in
            let saved = try records.loadAll().first
            let known = (saved?.items ?? []) + (saved?.unfinishedDeletions ?? [])
            if known.contains(where: { $0.originalPath == url.path }) { log.append(url.path) }
            try FileManager.default.removeItem(at: url)
        }, mountPoints: { [] })

        let result = try await makeEngine(deletion: deletion).clean(
            findings: files.map { finding($0) }, profileName: "test", deletesCachesPermanently: true
        )

        XCTAssertEqual(removed.paths, files.map(\.path), "every file was on record first")
        XCTAssertEqual(result.succeeded.count, 45, "\(result.skipped.map(\.reason))")
        let saved = try XCTUnwrap(try store.loadAll().first)
        XCTAssertEqual(saved.items.count, 45)
        XCTAssertTrue(saved.unfinishedDeletions.isEmpty)
    }

    /// A crash inside the delete must find the item already on record.
    func testRecordNamesTheItemBeforeItIsDeleted() async throws {
        let first = try makeFolder(".npm/_cacache")
        let second = try makeFolder(".cargo/git/db")
        let records = try XCTUnwrap(store)
        let log = try XCTUnwrap(removed)
        let deletion = PermanentCacheDeletion(removeItem: { url in
            let saved = try records.loadAll().first
            log.append((saved?.unfinishedDeletions ?? []).map(\.originalPath).joined(separator: ","))
            try FileManager.default.removeItem(at: url)
        }, mountPoints: { [] })

        let result = try await makeEngine(deletion: deletion).clean(
            findings: [finding(first), finding(second)], profileName: "test", deletesCachesPermanently: true
        )

        XCTAssertEqual(removed.paths, [first.path, second.path])
        XCTAssertEqual(result.transaction?.unfinishedDeletions.count, 0)
    }

    /// The next folder's open-file check runs before its own save, so it sees what a crash there would leave.
    func testRecordIsSavedAgainAfterEachDelete() async throws {
        let first = try makeFolder(".npm/_cacache")
        let second = try makeFolder(".cargo/git/db")
        let provider = RecordReadingSnapshots(store: store)

        let result = try await makeEngine(openFiles: provider).clean(
            findings: [finding(first), finding(second)], profileName: "test", deletesCachesPermanently: true
        )

        XCTAssertEqual(result.succeeded.count, 2, "\(result.skipped.map(\.reason))")
        let last = try XCTUnwrap(provider.records.last)
        XCTAssertEqual(last.items.map(\.originalPath), [first.path])
        XCTAssertEqual(last.unfinishedDeletions.map(\.originalPath), [])
    }

    func testUnwritableRecordStopsPermanentDeletes() async throws {
        let first = try makeFolder(".npm/_cacache")
        let second = try makeFolder(".cargo/git/db")
        let directory = storeDirectory
        let deletion = PermanentCacheDeletion(removeItem: { url in
            try FileManager.default.removeItem(at: url)
            // A regular file where the store directory should be makes every later save fail.
            try FileManager.default.removeItem(at: directory)
            try Data().write(to: directory)
        }, mountPoints: { [] })

        let result = try await makeEngine(deletion: deletion).clean(
            findings: [finding(first), finding(second)], profileName: "test", deletesCachesPermanently: true
        )

        XCTAssertEqual(result.succeeded.map(\.originalPath), [first.path])
        guard case .some(.undoRecordUnavailable(_)) = result.skipped.first?.error else {
            return XCTFail("expected .undoRecordUnavailable, got \(result.skipped)")
        }
        XCTAssertNotNil(result.transactionSaveError)
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
    }

    func testRestoreRefusesPermanentItemsAndStillRestoresTrashedOnes() async throws {
        let cache = try makeFolder(".npm/_cacache")
        let unknown = try makeFolder("Library/Caches/com.example.unknown")
        let engine = makeEngine()
        let result = try await engine.clean(
            findings: [finding(cache), finding(unknown, .userCaches)], profileName: "test", deletesCachesPermanently: true
        )
        let transaction = try XCTUnwrap(result.transaction)

        let outcome = await engine.restore(transaction: transaction)

        XCTAssertEqual(outcome.restored, [unknown.path])
        XCTAssertEqual(outcome.failed.map(\.path), [cache.path])
        XCTAssertEqual(outcome.failed.first?.reason, "Cannot restore — Deleted permanently: \(cache.path)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: unknown.path))
    }

    func testRecordsWithoutARouteDecodeAsTrash() throws {
        let legacy = """
        { "id": "6F9619FF-8B86-D011-B42D-00C04FC964FF", "isDryRun": false, "profileName": "all",
          "timestamp": "2026-09-01T10:00:00Z",
          "items": [ { "originalPath": "/Users/u/.npm/_cacache", "reason": "cache", "riskLevelRaw": "safe",
                       "sizeBytes": 42, "trashedPath": "/Users/u/.Trash/_cacache" } ] }
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let record = try decoder.decode(CleanupTransaction.self, from: Data(legacy.utf8))

        XCTAssertEqual(record.items.map(\.route), [.trash])
        XCTAssertEqual(record.trashedBytes, 42)
        XCTAssertEqual(record.permanentlyDeletedBytes, 0)
        XCTAssertTrue(record.unfinishedDeletions.isEmpty)
    }

    func testPermanentItemNeverKeepsATrashPath() {
        let item = CleanupItem(originalPath: "/a", trashedPath: "/b", sizeBytes: 1, reason: "", riskLevel: .safe,
                               route: .permanent)

        XCTAssertNil(item.trashedPath)
    }

    func testRegrowthTreatsAPermanentDeleteLikeATrashMove() {
        let path = "/Users/u/.npm/_cacache"
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let item = CleanupItem(originalPath: path, trashedPath: nil, sizeBytes: 4096, reason: "", riskLevel: .safe,
                               route: .permanent)
        let record = CleanupTransaction(timestamp: now.addingTimeInterval(-86_400), profileName: "all", isDryRun: false,
                                        items: [item])

        let result = RegrowthDetector(history: { [record] }, now: { now })
            .apply(to: [finding(URL(fileURLWithPath: path))])

        XCTAssertEqual(result.map(\.riskLevel), [.review])
    }

    func testRegrownCacheIsDeletedPermanentlyOnlyWhenTheUserPicksIt() async throws {
        let cache = try makeFolder(".npm/_cacache")
        let regrown = finding(cache).copy(riskLevel: .review, annotations: [.regrew(days: 2, originalRisk: .safe)])

        let quick = try await makeEngine().quickClean(
            findings: [regrown], profileName: "test", deletesCachesPermanently: true
        )
        XCTAssertEqual(quick.succeeded.count, 0)
        XCTAssertEqual(removed.paths, [])

        let picked = try await makeEngine().clean(
            findings: [regrown], profileName: "test", deletesCachesPermanently: true
        )
        XCTAssertEqual(picked.succeeded.map(\.route), [.permanent], "\(picked.skipped.map(\.reason))")
        XCTAssertEqual(trashed.paths, [])
    }

    // MARK: - Helpers

    private var storeDirectory: URL { root.appending(path: "transactions") }

    private func makeFolder(_ relativePath: String) throws -> URL {
        let folder = home.appending(path: relativePath)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: 4096).write(to: folder.appending(path: "payload.bin"))
        return URL(fileURLWithPath: folder.path)
    }

    private func finding(
        _ url: URL, _ category: ScanCategory = .developerPackageCaches, risk: RiskLevel = .safe
    ) -> ScanFinding {
        ScanFinding(category: category, riskLevel: risk, reason: "Test", path: url.path,
                    sizeBytes: 4096, lastUsed: nil, confidence: 1)
    }

    private func makeDeletion(mounts: [String]? = []) -> PermanentCacheDeletion {
        let log = removed!
        return PermanentCacheDeletion(removeItem: { url in
            log.append(url.path)
            try FileManager.default.removeItem(at: url)
        }, mountPoints: { mounts })
    }

    private func makeEngine(
        snapshot: OpenFileSnapshot? = .nothingOpen,
        exclusions: ExclusionList = .empty,
        deletion: PermanentCacheDeletion? = nil,
        openFiles: (any OpenFileSnapshotProviding)? = nil
    ) -> CleanupEngine {
        let trash = root.appending(path: "Trash")
        let log = trashed!
        return CleanupEngineFixture.make(
            store: store,
            projectRootsProvider: { [] },
            exclusionsProvider: { exclusions },
            now: { .distantFuture },
            trashItem: { url in
                log.append(url.path)
                let destination = trash.appending(path: "\(UUID().uuidString)-\(url.lastPathComponent)")
                try FileManager.default.moveItem(at: url, to: destination)
                return destination
            },
            openFiles: openFiles ?? CountingSnapshotProvider(snapshot: snapshot),
            permanentDeletion: deletion ?? makeDeletion(),
            homeDirectory: home
        )
    }
}

private final class PathLog: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String] = []

    var paths: [String] { lock.withLock { entries } }

    func append(_ path: String) { lock.withLock { entries.append(path) } }
}

/// Hands out one listing per call, in order; the last one repeats.
private final class SequencedSnapshots: OpenFileSnapshotProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var remaining: [OpenFileSnapshot?]

    init(_ snapshots: [OpenFileSnapshot?]) { remaining = snapshots }

    func snapshot() async -> OpenFileSnapshot? {
        lock.withLock { remaining.count > 1 ? remaining.removeFirst() : remaining.first ?? nil }
    }
}

/// Nothing is open; keeps the saved record as it stood at each listing.
private final class RecordReadingSnapshots: OpenFileSnapshotProviding, @unchecked Sendable {
    private let store: CleanupTransactionStore
    private let lock = NSLock()
    private var seen: [CleanupTransaction] = []

    init(store: CleanupTransactionStore) { self.store = store }

    var records: [CleanupTransaction] { lock.withLock { seen } }

    func snapshot() async -> OpenFileSnapshot? {
        let record = try? store.loadAll().first
        lock.withLock { seen += [record].compactMap { $0 } }
        return .nothingOpen
    }
}
