import XCTest
@testable import PareCore

/// Unfinished downloads and stuck Docker updates are explained, never offered for cleanup.
final class PartialDownloadsRuleTests: XCTestCase {

    private static let megabyte = 1024 * 1024
    // Files are created "now", so scanning 10.5 days ahead makes them 10 days idle without faking dates.
    private static let scanDate = Date().addingTimeInterval(10.5 * 86_400)
    private var tmp: URL!
    private var home: URL { tmp.appending(path: "home") }

    override func setUpWithError() throws {
        tmp = ScanPolicy.canonicalPathURL(FileManager.default.temporaryDirectory)
            .appending(path: "pare_partial_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home.appending(path: "Downloads"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
    }

    @discardableResult
    private func write(_ relative: String, megabytes: Int = 3) throws -> URL {
        let url = home.appending(path: relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x5A, count: megabytes * Self.megabyte).write(to: url)
        return url
    }

    private func scan(at date: Date = scanDate) async throws -> [ScanFinding] {
        let rule = PartialDownloadsRule(minimumBytes: 2 * Int64(Self.megabyte), now: { date })
        let findings = await rule.customScan(environment: ScanEnvironment(homeDirectory: home))
        return try XCTUnwrap(findings)
    }

    func testStalledBrowserDownloadIsOneExplainOnlyFinding() async throws {
        let url = try write("Downloads/ubuntu.iso.crdownload")

        let findings = try await scan()

        let finding = try XCTUnwrap(findings.first)
        XCTAssertEqual(findings.count, 1)
        XCTAssertEqual(finding.path, url.path)
        XCTAssertEqual(finding.category, .diagnostics)
        XCTAssertEqual(finding.riskLevel, .advanced)
        XCTAssertEqual(finding.reason, "\"ubuntu.iso.crdownload\" stopped 10 days ago — \(PartialDownloadsRule.browserAction)")
        XCTAssertEqual(finding.annotationsWithoutBrief, [
            .explainOnly(action: PartialDownloadsRule.browserAction), .noteAction(.revealInFinder(path: url.path)),
        ])
        let brief = assertBrief(finding, kind: .partialDownloads)
        XCTAssertEqual(brief?.title, "Unfinished download")
        XCTAssertEqual(brief?.tag, "ubuntu.iso.crdownload")
        XCTAssertEqual(brief?.fact, "\(ScanReportPresenter.formatBytes(finding.sizeBytes)) · 10 days")
    }

    func testSafariBundleTmpCopyAndDockerUpdateAreReported() async throws {
        try write("Downloads/movie.mp4.download/movie.mp4", megabytes: 4)
        try write("Downloads/backup.zip.tmp-8f2a", megabytes: 3)
        try write("Library/Application Support/com.docker.install/in_progress/Docker.dmg", megabytes: 5)

        let findings = try await scan()

        XCTAssertEqual(findings.map(\.path), [
            home.appending(path: "Library/Application Support/com.docker.install/in_progress").path,
            home.appending(path: "Downloads/movie.mp4.download").path,
            home.appending(path: "Downloads/backup.zip.tmp-8f2a").path,
        ])
        let docker = try XCTUnwrap(findings.first)
        XCTAssertEqual(docker.annotationsWithoutBrief, [
            .explainOnly(action: PartialDownloadsRule.dockerAction), .noteAction(.revealInFinder(path: docker.path)),
        ])
        XCTAssertEqual(assertBrief(docker, kind: .partialDownloads)?.title, "Docker update is stuck")
        XCTAssertNil(docker.brief?.tag)
    }

    func testActiveSmallAndFinishedDownloadsAreNotReported() async throws {
        try write("Downloads/active.iso.part")
        try write("Downloads/tiny.pdf.crdownload", megabytes: 1)
        try write("Downloads/finished.iso")

        let recent = try await scan(at: Date())
        XCTAssertTrue(recent.isEmpty, recent.map(\.path).description)

        let later = try await scan()
        XCTAssertEqual(later.map(\.path), [home.appending(path: "Downloads/active.iso.part").path])
    }

    func testPartialNames() {
        for name in ["a.crdownload", "a.DOWNLOAD", "a.part", "a.partial", "a.opdownload", "a.zip.tmp-1"] {
            XCTAssertTrue(PartialDownloadsRule.isPartialName(name), name)
        }
        for name in ["a.zip", "partial.txt", "tmp-notes.md", "a.parts"] {
            XCTAssertFalse(PartialDownloadsRule.isPartialName(name), name)
        }
    }

    func testCleanupEngineRefusesTheFinding() async throws {
        try write("Downloads/ubuntu.iso.crdownload")
        let findings = try await scan()
        let finding = try XCTUnwrap(findings.first)
        let engine = CleanupEngineFixture.make(
            store: CleanupTransactionStore(directory: tmp.appending(path: "transactions")),
            projectRootsProvider: { [] },
            exclusionsProvider: { .empty },
            trashItem: { url in
                XCTFail("a partial-download diagnostic must never reach the Trash: \(url.path)")
                return nil
            }
        )

        let result = try await engine.clean(findings: [finding], profileName: "test")

        XCTAssertTrue(result.succeeded.isEmpty)
        XCTAssertEqual(result.skipped.count, 1)
    }
}
