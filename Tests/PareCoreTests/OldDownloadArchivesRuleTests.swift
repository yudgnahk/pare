import XCTest
@testable import PareCore

/// Big, long-unchanged archives at the top of ~/Downloads are explained, never offered for cleanup.
final class OldDownloadArchivesRuleTests: XCTestCase {

    private static let fileBytes = 2 * 1024 * 1024
    private static let threshold: Int64 = 1024 * 1024
    // Files are created "now", so scanning 200 days ahead makes them old without faking dates.
    private static let scanDate = Date().addingTimeInterval(200 * 86_400)

    private var tmp: URL!
    private var home: URL { tmp.appending(path: "home") }
    private var downloads: URL { home.appending(path: "Downloads") }

    override func setUpWithError() throws {
        tmp = ScanPolicy.canonicalPathURL(FileManager.default.temporaryDirectory)
            .appending(path: "pare_oldarchives_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
    }

    @discardableResult
    private func makeFile(_ relative: String, bytes: Int = fileBytes) throws -> URL {
        let url = downloads.appending(path: relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = Data((0..<bytes).map { _ in UInt8.random(in: 0...255) })
        try data.write(to: url)
        return url
    }

    private func rule() -> OldDownloadArchivesRule {
        let scanDate = Self.scanDate
        return OldDownloadArchivesRule(minimumAllocatedBytes: Self.threshold, now: { scanDate })
    }

    private func scan() async throws -> [ScanFinding] {
        let findings = await rule().customScan(environment: ScanEnvironment(homeDirectory: home))
        return try XCTUnwrap(findings, "a custom-scan rule must answer non-nil")
    }

    func testBigOldZipIsOneExplainOnlyFinding() async throws {
        let url = try makeFile("photos-2019.zip")

        let findings = try await scan()

        XCTAssertEqual(findings.count, 1)
        let finding = try XCTUnwrap(findings.first)
        XCTAssertEqual(finding.path, url.path)
        XCTAssertEqual(finding.category, .diagnostics)
        XCTAssertEqual(finding.riskLevel, .advanced)
        XCTAssertGreaterThan(finding.sizeBytes, Self.threshold)
        XCTAssertTrue(finding.reason.hasPrefix("\"photos-2019.zip\" in Downloads, unchanged for "), finding.reason)
        XCTAssertTrue(finding.reason.hasSuffix(" days — \(OldDownloadArchivesRule.action)"), finding.reason)
        XCTAssertEqual(finding.annotationsWithoutBrief, [
            .explainOnly(action: OldDownloadArchivesRule.action), .noteAction(.revealInFinder(path: url.path)),
        ])
        let brief = assertBrief(finding, kind: .oldDownloadArchives, namedTitle: true)
        XCTAssertEqual(brief?.title, "photos-2019.zip")
        XCTAssertTrue(brief?.fact?.hasPrefix(ScanReportPresenter.formatBytes(finding.sizeBytes) + " · ") == true, brief?.fact ?? "nil")
    }

    func testCompoundArchiveExtensionsAreReported() async throws {
        try makeFile("dump.tar.gz")
        try makeFile("logs.tar.zst")
        try makeFile("set.7z")
        let findings = try await scan()
        XCTAssertEqual(findings.count, 3)
    }

    func testOnlyTheFiveLargestAreListedAndTheLastCountsTheRest() async throws {
        for index in 1...7 {
            try makeFile("set-\(index).zip", bytes: Self.fileBytes + index * 64 * 1024)
        }

        let findings = try await scan()

        XCTAssertEqual(findings.count, 5)
        XCTAssertEqual(findings.map { URL(fileURLWithPath: $0.path).lastPathComponent },
                       ["set-7.zip", "set-6.zip", "set-5.zip", "set-4.zip", "set-3.zip"])
        let last = try XCTUnwrap(findings.last)
        XCTAssertTrue(last.reason.contains(" days (+2 more) — "), last.reason)
        XCTAssertFalse(findings.dropLast().contains { $0.reason.contains("more)") })
    }

    func testEqualSizesAreOrderedByPath() async throws {
        for name in ["c.zip", "a.zip", "b.zip"] {
            try makeFile(name)
        }

        let findings = try await scan()

        XCTAssertEqual(findings.map { URL(fileURLWithPath: $0.path).lastPathComponent }, ["a.zip", "b.zip", "c.zip"])
    }

    func testSmallArchiveIsIgnored() async throws {
        try makeFile("small.zip", bytes: 64 * 1024)
        let findings = try await scan()
        XCTAssertTrue(findings.isEmpty)
    }

    func testRecentArchiveIsIgnored() async throws {
        let url = try makeFile("recent.zip")
        let recent = Self.scanDate.addingTimeInterval(-30 * 86_400)
        try FileManager.default.setAttributes([.modificationDate: recent], ofItemAtPath: url.path)
        let findings = try await scan()
        XCTAssertTrue(findings.isEmpty)
    }

    func testDefaultThresholdIgnoresAFewMegabytes() async throws {
        try makeFile("medium.zip")
        let scanDate = Self.scanDate
        let findings = await OldDownloadArchivesRule(now: { scanDate })
            .customScan(environment: ScanEnvironment(homeDirectory: home))
        XCTAssertEqual(findings?.isEmpty, true)
    }

    func testNestedArchiveIsIgnored() async throws {
        try makeFile("Projects/archive.zip")
        let findings = try await scan()
        XCTAssertTrue(findings.isEmpty)
    }

    func testSymlinkedArchiveIsIgnored() async throws {
        let target = tmp.appending(path: "elsewhere.zip")
        try Data((0..<Self.fileBytes).map { _ in UInt8.random(in: 0...255) }).write(to: target)
        try FileManager.default.createSymbolicLink(at: downloads.appending(path: "link.zip"), withDestinationURL: target)
        let findings = try await scan()
        XCTAssertTrue(findings.isEmpty)
    }

    func testEncryptedAndBackupNamesAreIgnored() async throws {
        try makeFile("secrets.tar.gz.gpg")
        try makeFile("secrets.age")
        try makeFile("vault.gpg.zip")
        try makeFile("laptop-backup-2023.zip")
        try makeFile("db.bak.tar.gz")
        let findings = try await scan()
        XCTAssertTrue(findings.isEmpty, findings.map(\.path).description)
    }

    func testBakeryIsNotABackupToken() async throws {
        try makeFile("bakery-photos.zip")
        let findings = try await scan()
        XCTAssertEqual(findings.count, 1)
    }

    func testDiskImageIsLeftToInstallerRule() async throws {
        try makeFile("Tool.dmg")
        let findings = try await scan()
        XCTAssertTrue(findings.isEmpty)
    }

    func testInstallerZipIsLeftToInstallerRule() async throws {
        let staging = tmp.appending(path: "staging")
        let binary = staging.appending(path: "Tool.app/Contents/MacOS/Tool")
        try FileManager.default.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((0..<Self.fileBytes).map { _ in UInt8.random(in: 0...255) }).write(to: binary)
        let zip = downloads.appending(path: "Tool.zip")
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-c", "-k", "--keepParent", staging.appending(path: "Tool.app").path, zip.path]
        try ditto.run()
        ditto.waitUntilExit()
        XCTAssertEqual(ditto.terminationStatus, 0)
        XCTAssertTrue(InstallerFileRule.isInstallerZip(at: zip), "fixture must be an installer zip")

        let findings = try await scan()

        XCTAssertTrue(findings.isEmpty)
    }

    func testFindingAddsNothingToReclaimableTotal() async throws {
        try makeFile("photos-2019.zip")
        let runner = ScanRunner(environment: ScanEnvironment(homeDirectory: home))

        let report = await runner.run(rules: [rule()])

        XCTAssertEqual(report.findings.count, 1)
        XCTAssertEqual(report.totalReclaimableBytes, 0)
    }

    func testRegisteredInBaseline() {
        let ids = RuleCatalog.baseline.map(\.id)
        XCTAssertTrue(ids.contains("old-download-archives"))
    }
}
