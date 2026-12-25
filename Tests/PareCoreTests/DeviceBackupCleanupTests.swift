import XCTest
@testable import PareCore

/// Finder updates a device's backup in the same folder, so the engine reads the backup again instead of trusting the row.
final class DeviceBackupCleanupTests: XCTestCase {

    private static let day: TimeInterval = 24 * 60 * 60

    private var root: URL!
    private var home: URL!
    private var backups: URL { home.appending(path: "Library/Application Support/MobileSync/Backup") }

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: "/private/tmp/DeviceBackup-\(UUID().uuidString)")
        home = root.appending(path: "home")
        try FileManager.default.createDirectory(at: root.appending(path: "Trash"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Nothing changed

    func testOfferedBackupsAreCleanedToTheTrash() async throws {
        let only = try makeBackup("tablet", serial: "B", daysOld: 200)
        let older = try makeBackup("phone-old", serial: "A", daysOld: 90)
        let newest = try makeBackup("phone", serial: "A", daysOld: 5)
        let findings = await scan()
        XCTAssertEqual(Set(findings.map(\.path)), [only.path, older.path])

        let result = try await clean(findings)

        XCTAssertEqual(Set(result.succeeded.map(\.originalPath)), [only.path, older.path], "\(result.skipped.map(\.reason))")
        XCTAssertEqual(Set(result.succeeded.map(\.route)), [.trash])
        XCTAssertTrue(FileManager.default.fileExists(atPath: newest.path))
    }

    // MARK: - Changed after the scan

    /// The row says "Back up again before deleting", and doing so must not lose the new backup.
    func testABackupRenewedAfterTheScanIsKept() async throws {
        let only = try makeBackup("phone", serial: "A", daysOld: 200)
        let findings = await scan()
        XCTAssertEqual(findings.map(\.path), [only.path])
        try writeInfo(to: only, serial: "A", daysOld: 0)
        try backdate(only)

        try await assertKept(findings, .changedSinceScan)
    }

    func testABackupWhoseNewerSiblingWasDeletedIsKept() async throws {
        for daysOld in [90.0, 200] {
            let older = try makeBackup("phone-old", serial: "A", daysOld: daysOld)
            let newer = try makeBackup("phone", serial: "A", daysOld: 5)
            let findings = await scan()
            XCTAssertEqual(findings.map(\.path), [older.path])
            try FileManager.default.removeItem(at: newer)

            try await assertKept(findings, daysOld < 180 ? .onlyBackupTooRecent : .onlyBackupSinceScan)
        }
    }

    func testAnUnreadableNewerSiblingDoesNotCount() async throws {
        try makeBackup("phone-old", serial: "A", daysOld: 90)
        let newer = try makeBackup("phone", serial: "A", daysOld: 5)
        let findings = await scan()
        try Data("damaged".utf8).write(to: newer.appending(path: "Info.plist"))

        try await assertKept(findings, .onlyBackupTooRecent)
    }

    // MARK: - Unfinished backups

    /// `Info.plist` gets today's date before any data moves, so only the other files tell an unfinished backup apart.
    func testAnUnfinishedNewerBackupNeverMakesTheCompleteOneDeletable() async throws {
        let cases: [(name: String, damage: (URL) throws -> Void)] = [
            ("no state file", { try FileManager.default.removeItem(at: $0.appending(path: "Status.plist")) }),
            ("damaged state file", { try Data("damaged".utf8).write(to: $0.appending(path: "Status.plist")) }),
            ("another state", { try DeviceBackupFixture.writeStatus(to: $0, state: "uploading", started: Date()) }),
            ("no state", { try DeviceBackupFixture.writeStatus(to: $0, state: nil, started: Date()) }),
            ("no run date", { try DeviceBackupFixture.writeStatus(to: $0, started: nil) }),
            ("state left from an older run", { [self] in
                try DeviceBackupFixture.writeStatus(to: $0, started: date(daysOld: 120))
            }),
            ("no index", { try FileManager.default.removeItem(at: $0.appending(path: "Manifest.db")) }),
            ("empty index", { try Data().write(to: $0.appending(path: "Manifest.db")) }),
            ("no properties", { try FileManager.default.removeItem(at: $0.appending(path: "Manifest.plist")) }),
            ("files still staged", {
                try FileManager.default.createDirectory(at: $0.appending(path: "Snapshot"), withIntermediateDirectories: true)
            }),
        ]
        for testCase in cases {
            let complete = try makeBackup("phone-archived", serial: "A", daysOld: 90)
            let newer = try makeBackup("phone", serial: "A", daysOld: 0)
            let findings = await scan()
            XCTAssertEqual(findings.map(\.path), [complete.path], testCase.name)

            try testCase.damage(newer)

            let rescanned = await scan()
            XCTAssertEqual(rescanned.map(\.path), [], testCase.name)
            let result = try await clean(findings)
            XCTAssertEqual(result.succeeded.map(\.originalPath), [], testCase.name)
            XCTAssertTrue(FileManager.default.fileExists(atPath: complete.path), testCase.name)
            try FileManager.default.removeItem(at: newer)
        }
    }

    func testTheOldCompleteBackupBesideAnUnfinishedOneIsOfferedAsTheOnlyOne() async throws {
        let complete = try makeBackup("phone-archived", serial: "A", daysOld: 200)
        let unfinished = try makeBackup("phone", serial: "A", daysOld: 0)
        try DeviceBackupFixture.writeStatus(to: unfinished, state: "uploading", started: Date())

        let findings = await scan()

        XCTAssertEqual(findings.map(\.path), [complete.path])
        XCTAssertEqual(findings.first?.annotations, [.onlyDeviceBackup])
        XCTAssertEqual(findings.first?.reason.hasPrefix("Only complete backup of Phone"), true)
    }

    /// It can hold the only usable data, so it goes only once a newer backup is complete.
    func testAnUnfinishedBackupIsOfferedOnlyBesideANewerCompleteOne() async throws {
        let unfinished = try makeBackup("phone-old", serial: "A", daysOld: 400)
        try DeviceBackupFixture.writeStatus(to: unfinished, state: "uploading", started: date(daysOld: 400))
        let alone = await scan()
        XCTAssertEqual(alone.map(\.path), [])

        let newer = try makeBackup("phone", serial: "A", daysOld: 5)
        let findings = await scan()
        XCTAssertEqual(findings.map(\.path), [unfinished.path])
        try FileManager.default.removeItem(at: newer)
        try await assertKept(findings, .unfinished)
    }

    func testAnOldFormatBackupCountsAsComplete() async throws {
        let older = try makeBackup("tablet-old", serial: "A", daysOld: 90)
        let newer = try makeBackup("tablet", serial: "A", daysOld: 5)
        try FileManager.default.moveItem(
            at: newer.appending(path: "Manifest.db"), to: newer.appending(path: "Manifest.mbdb"))

        let findings = await scan()

        XCTAssertEqual(findings.map(\.path), [older.path])
    }

    // MARK: - Possible only copies

    /// Unencrypted backups leave out saved passwords and Health data.
    func testAnEncryptedBackupBesideNewerUnencryptedOnesSaysWhatWouldBeLost() async throws {
        let encrypted = try makeBackup("phone-old", serial: "A", daysOld: 90, isEncrypted: true)
        let newer = try makeBackup("phone", serial: "A", daysOld: 5, isEncrypted: true)
        let plain = await scan()
        XCTAssertEqual(plain.map(\.annotations), [[]])

        try DeviceBackupFixture.write(to: newer, serial: "A", lastBackup: date(daysOld: 5))
        let findings = await scan()

        XCTAssertEqual(findings.map(\.path), [encrypted.path])
        XCTAssertEqual(findings.first?.annotations, [.onlyEncryptedDeviceBackup])
        XCTAssertEqual(findings.first?.reason.contains("no saved passwords or Health data"), true)
        try await assertKept(plain, .onlyEncryptedBackupSinceScan)
    }

    func testDeepCleanNeverTakesALastBackup() async throws {
        let only = try makeBackup("tablet", serial: "B", daysOld: 200)
        let encrypted = try makeBackup("phone-old", serial: "A", daysOld: 90, isEncrypted: true)
        try makeBackup("phone", serial: "A", daysOld: 5)
        let superseded = try makeBackup("watch-old", serial: "C", daysOld: 90)
        try makeBackup("watch", serial: "C", daysOld: 5)
        let findings = await scan()
        XCTAssertEqual(Set(findings.map(\.path)), [only.path, encrypted.path, superseded.path])

        let deep = try await makeEngine().deepClean(findings: findings, profileName: "test", confirmed: true)
        XCTAssertEqual(deep.succeeded.map(\.originalPath), [superseded.path], "\(deep.skipped.map(\.reason))")

        let ticked = try await clean(findings.filter(\.mayBeOnlyCopy))
        XCTAssertEqual(Set(ticked.succeeded.map(\.originalPath)), [only.path, encrypted.path], "\(ticked.skipped.map(\.reason))")
    }

    func testMissingOrDamagedInformationKeepsTheBackup() async throws {
        let only = try makeBackup("phone", serial: "A", daysOld: 200)
        let findings = await scan()
        let info = only.appending(path: "Info.plist")

        try writeInfo(to: only, serial: nil, daysOld: 200)
        try await assertKept(findings, .infoUnreadable)
        try writeInfo(to: only, serial: "A", daysOld: nil)
        try await assertKept(findings, .infoUnreadable)
        try Data("damaged".utf8).write(to: info)
        try await assertKept(findings, .infoUnreadable)
        try FileManager.default.removeItem(at: info)
        try await assertKept(findings, .infoUnreadable)

        let rescanned = await scan()
        XCTAssertEqual(rescanned.map(\.path), [], "folder dates never stand in for the backup date")
    }

    /// The content walk can take two minutes; a backup that finishes meanwhile must win.
    func testABackupRenewedDuringTheContentCheckIsKept() async throws {
        let only = try makeBackup("phone", serial: "A", daysOld: 200)
        let findings = await scan()
        let renewed = try infoData(serial: "A", daysOld: 0)
        let openFiles = HookedSnapshotProvider { try? renewed.write(to: only.appending(path: "Info.plist")) }

        try await assertKept(findings, .changedSinceScan, openFiles: openFiles)
    }

    // MARK: - Shape

    func testOnlyOneDevicesFolderEverPasses() async throws {
        let only = try makeBackup("phone", serial: "A", daysOld: 200)
        let copy = home.appending(path: "Library/Application Support/MobileSync/Backup-old/phone")
        try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
        let paths = [backups, backups.deletingLastPathComponent(), only.appending(path: "Manifest.db"), copy]

        for path in paths {
            for category in [ScanCategory.deviceBackups, .userCaches] {
                let finding = ScanFinding(category: category, riskLevel: .review, reason: "test", path: path.path,
                                          sizeBytes: 1, lastUsed: date(daysOld: 200), confidence: 1)
                try await assertKept([finding], .notOneBackup)
            }
        }
    }

    func testDecisionTable() {
        let cases: [(name: String, own: Double, others: [Double], expected: DeviceBackupDecision)] = [
            ("only, old", 181, [], .offered(.noCompleteBackupStays)),
            ("only, recent", 179, [], .kept(.onlyBackupTooRecent)),
            ("older, stale", 31, [1], .offered(.newerCompleteBackupStays)),
            ("older, recent", 29, [1], .kept(.tooRecent)),
            ("newest, very old", 400, [500], .kept(.newestOfDevice)),
            ("same date twice", 400, [400], .kept(.newestOfDevice)),
            ("dated in the future", -1, [], .kept(.onlyBackupTooRecent)),
        ]
        let now = Date()
        func backup(_ name: String, serial: String, daysOld: Double) -> DeviceBackup {
            DeviceBackup(url: backups.appending(path: name), deviceName: "Phone", osVersion: "17.0", serialNumber: serial,
                         lastBackup: now.addingTimeInterval(-daysOld * Self.day),
                         finishedRun: now.addingTimeInterval(-daysOld * Self.day), isEncrypted: false)
        }
        for testCase in cases {
            let own = backup("own", serial: "A", daysOld: testCase.own)
            let others = testCase.others.enumerated().map { backup("other-\($0)", serial: "A", daysOld: $1) }
            let all = [own, backup("tablet", serial: "B", daysOld: 0)] + others
            XCTAssertEqual(ScanPolicy.deviceBackupDecision(for: own, among: all, now: now), testCase.expected, testCase.name)
        }
    }

    // MARK: - Helpers

    private func date(daysOld: Double) -> Date {
        Date(timeIntervalSince1970: (Date().timeIntervalSince1970 - daysOld * Self.day).rounded())
    }

    @discardableResult
    private func makeBackup(_ name: String, serial: String, daysOld: Double, isEncrypted: Bool = false) throws -> URL {
        let folder = URL(fileURLWithPath: backups.appending(path: name).path)
        try DeviceBackupFixture.write(to: folder, serial: serial, lastBackup: date(daysOld: daysOld), isEncrypted: isEncrypted)
        try backdate(folder)
        return folder
    }

    /// Two years old whatever the backup date, as a folder Finder keeps updating.
    private func backdate(_ folder: URL) throws {
        let old = date(daysOld: 730)
        try FileManager.default.setAttributes([.modificationDate: old, .creationDate: old], ofItemAtPath: folder.path)
    }

    private func writeInfo(to folder: URL, serial: String?, daysOld: Double?) throws {
        try infoData(serial: serial, daysOld: daysOld).write(to: folder.appending(path: "Info.plist"))
    }

    private func infoData(serial: String?, daysOld: Double?) throws -> Data {
        try DeviceBackupFixture.infoData(serial: serial, lastBackup: daysOld.map(date(daysOld:)))
    }

    private func scan() async -> [ScanFinding] {
        await MobileSyncBackupsRule().customScan(environment: ScanEnvironment(homeDirectory: home)) ?? []
    }

    private func clean(
        _ findings: [ScanFinding],
        openFiles: any OpenFileSnapshotProviding = CountingSnapshotProvider(snapshot: .nothingOpen)
    ) async throws -> CleanupResult {
        try await makeEngine(openFiles: openFiles)
            .clean(findings: findings, profileName: "test", deletesCachesPermanently: true)
    }

    private func makeEngine(
        openFiles: any OpenFileSnapshotProviding = CountingSnapshotProvider(snapshot: .nothingOpen)
    ) -> CleanupEngine {
        let trash = root.appending(path: "Trash")
        return CleanupEngineFixture.make(
            store: CleanupTransactionStore(directory: root.appending(path: "transactions")),
            projectRootsProvider: { [] },
            exclusionsProvider: { .empty },
            trashItem: { item in
                let destination = trash.appending(path: UUID().uuidString)
                try FileManager.default.moveItem(at: item, to: destination)
                return destination
            },
            openFiles: openFiles,
            homeDirectory: home
        )
    }

    private func assertKept(
        _ findings: [ScanFinding],
        _ refusal: DeviceBackupRefusal,
        openFiles: any OpenFileSnapshotProviding = CountingSnapshotProvider(snapshot: .nothingOpen),
        file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        XCTAssertEqual(findings.count, 1, file: file, line: line)
        let result = try await clean(findings, openFiles: openFiles)
        guard result.succeeded.isEmpty, case .some(.versionKept(_, let reason)) = result.skipped.first?.error else {
            return XCTFail("expected \(refusal), got \(result.skipped)", file: file, line: line)
        }
        XCTAssertEqual(reason, refusal.reason, file: file, line: line)
        XCTAssertTrue(FileManager.default.fileExists(atPath: findings[0].path), file: file, line: line)
    }
}
