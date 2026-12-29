import XCTest
@testable import PareCore

/// Large files, database dumps, old browser versions and extra Go toolchains are explained, never cleaned.
final class LargeFileDiagnosticsTests: XCTestCase {

    private static let megabyte = 1024 * 1024
    private static let scanDate = Date().addingTimeInterval(40.5 * 86_400)
    private var tmp: URL!
    private var home: URL { tmp.appending(path: "home") }
    private var apps: URL { tmp.appending(path: "Applications") }

    override func setUpWithError() throws {
        tmp = ScanPolicy.canonicalPathURL(FileManager.default.temporaryDirectory)
            .appending(path: "pare_largefiles_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
    }

    @discardableResult
    private func write(_ relative: String, megabytes: Int = 3, under base: URL? = nil) throws -> URL {
        let url = (base ?? home).appending(path: relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x5A, count: megabytes * Self.megabyte).write(to: url)
        return url
    }

    private var environment: ScanEnvironment {
        ScanEnvironment(homeDirectory: home, systemApplicationDirectories: [apps])
    }

    private func refusedByCleanup(_ finding: ScanFinding) async throws {
        let engine = CleanupEngineFixture.make(
            store: CleanupTransactionStore(directory: tmp.appending(path: "transactions")),
            projectRootsProvider: { [] },
            exclusionsProvider: { .empty },
            trashItem: { url in
                XCTFail("a diagnostic must never reach the Trash: \(url.path)")
                return nil
            }
        )
        let result = try await engine.clean(findings: [finding], profileName: "test")
        XCTAssertTrue(result.succeeded.isEmpty)
        XCTAssertEqual(result.skipped.count, 1)
    }

    // MARK: - Large files and dumps

    private func largeFiles(at date: Date = scanDate) async throws -> [ScanFinding] {
        let rule = LargeFilesRule(largeFileBytes: 4 * Int64(Self.megabyte), dumpBytes: 2 * Int64(Self.megabyte), now: { date })
        let findings = await rule.customScan(environment: environment)
        return try XCTUnwrap(findings)
    }

    func testLargeFileAndDumpAreExplainOnlyFindings() async throws {
        let movie = try write("Movies/raw/take1.mov", megabytes: 5)
        let dump = try write("Downloads/prod.sql.gz", megabytes: 3)
        try write("Documents/notes.txt", megabytes: 3)

        let findings = try await largeFiles()

        XCTAssertEqual(findings.map(\.path), [movie.path, dump.path])
        XCTAssertTrue(findings.allSatisfy { $0.category == .diagnostics && $0.riskLevel == .advanced })
        XCTAssertEqual(findings[0].annotationsWithoutBrief, [
            .explainOnly(action: LargeFilesRule.fileAction), .noteAction(.revealInFinder(path: movie.path)),
        ])
        let file = assertBrief(findings[0], kind: .largeFiles, namedTitle: true)
        XCTAssertEqual(file?.title, "take1.mov")
        XCTAssertEqual(file?.fact, "\(ScanReportPresenter.formatBytes(findings[0].sizeBytes)) · 40 days")
        XCTAssertNil(file?.tag)
        XCTAssertEqual(assertBrief(findings[1], kind: .largeFiles, namedTitle: true)?.tag, "Database dump")
        XCTAssertEqual(findings[1].noteButton, .revealInFinder(path: dump.path))
        XCTAssertEqual(findings[1].reason, "Database dump \"prod.sql.gz\" untouched for 40 days — \(LargeFilesRule.dumpAction)")
        try await refusedByCleanup(findings[0])
    }

    func testRecentFilesDependencyTreesAndVMBundlesAreSkipped() async throws {
        try write("Documents/app/node_modules/big.bin", megabytes: 5)
        try write("Documents/Linux.utm/Data/disk.qcow2", megabytes: 5)
        try write("Desktop/new.mov", megabytes: 5)

        let recent = try await largeFiles(at: Date())
        XCTAssertTrue(recent.isEmpty, recent.map(\.path).description)

        let later = try await largeFiles()
        XCTAssertEqual(later.map(\.path), [home.appending(path: "Desktop/new.mov").path])
    }

    func testDumpNames() {
        for name in ["dump.rdb", "appendonly.AOF", "db.sql", "db.sql.gz", "x.dump", "x.pgdump", "c.bson"] {
            XCTAssertTrue(LargeFilesRule.isDatabaseDump(name), name)
        }
        XCTAssertFalse(LargeFilesRule.isDatabaseDump("schema.sqlite"))
        XCTAssertFalse(LargeFilesRule.isDatabaseDump("sql-notes.md"))
    }

    // MARK: - Browser versions

    private func makeChrome(versions: [String], current: String) throws -> URL {
        let root = apps.appending(path: "Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Versions")
        for version in versions { try write("\(version)/Framework", megabytes: 2, under: root) }
        try FileManager.default.createSymbolicLink(atPath: root.appending(path: "Current").path, withDestinationPath: current)
        return root
    }

    func testOldChromeVersionIsExplained() async throws {
        let root = try makeChrome(versions: ["130.0.1", "131.0.2"], current: "131.0.2")

        let scanned = await BrowserOldVersionsRule(minimumBytes: Int64(Self.megabyte)).customScan(environment: environment)
        let findings = try XCTUnwrap(scanned)

        let finding = try XCTUnwrap(findings.first)
        XCTAssertEqual(findings.count, 1)
        XCTAssertEqual(finding.path, root.path)
        XCTAssertEqual(finding.reason, "Google Chrome still holds version 130.0.1 — \(BrowserOldVersionsRule.action(for: "Google Chrome"))")
        XCTAssertGreaterThanOrEqual(finding.sizeBytes, 2 * Int64(Self.megabyte))
        let brief = assertBrief(finding, kind: .browserOldVersions)
        XCTAssertEqual(brief?.title, "Reopen Chrome to finish its update")
        XCTAssertEqual(brief?.fact, ScanReportPresenter.formatBytes(finding.sizeBytes))
        XCTAssertEqual(finding.noteButton, .openApp(bundleID: "com.google.Chrome", name: "Chrome"))
        try await refusedByCleanup(finding)
    }

    func testSingleVersionOrUnreadableCurrentIsNotReported() async throws {
        let root = try makeChrome(versions: ["131.0.2"], current: "131.0.2")
        XCTAssertEqual(BrowserOldVersionsRule.oldVersions(in: root), [])
        try FileManager.default.removeItem(at: root.appending(path: "Current"))
        try write("130.0.1/Framework", megabytes: 2, under: root)
        XCTAssertEqual(BrowserOldVersionsRule.oldVersions(in: root), [], "without Current nothing is old")
    }

    // MARK: - Go toolchains

    func testOlderToolchainsAndSDKsAreExplained() async throws {
        let mod = home.appending(path: "go/pkg/mod/golang.org")
        for version in ["1.21.13", "1.26.4", "1.27.1"] {
            try write("toolchain@v0.0.1-go\(version).darwin-arm64/bin/go", megabytes: 2, under: mod)
        }
        try write("x/tools@v0.1.0/go.mod", megabytes: 1, under: mod)
        try write("sdk/go1.20.1/bin/go", megabytes: 2)
        try write("sdk/go1.22.3/bin/go", megabytes: 2)

        let rule = GoToolchainsRule(environment: [:], minimumBytes: Int64(Self.megabyte))
        let scanned = await rule.customScan(environment: environment)
        let findings = try XCTUnwrap(scanned)

        XCTAssertEqual(findings.map(\.path), [mod.path, home.appending(path: "sdk/go1.20.1").path])
        XCTAssertEqual(findings[0].reason, "2 older Go toolchains in the module cache (go1.21.13, go1.26.4) — \(GoToolchainsRule.moduleCacheAction)")
        XCTAssertGreaterThanOrEqual(findings[0].sizeBytes, 4 * Int64(Self.megabyte))
        XCTAssertEqual(findings[1].annotationsWithoutBrief, [
            .explainOnly(action: GoToolchainsRule.sdkAction(for: "go1.20.1")), .noteAction(.revealInFinder(path: findings[1].path)),
        ])
        XCTAssertEqual(assertBrief(findings[1], kind: .goToolchains)?.title, "Go SDK go1.20.1")
        let cache = assertBrief(findings[0], kind: .goToolchains)
        XCTAssertEqual(cache?.title, "2 older Go toolchains")
        XCTAssertEqual(cache?.secondLine, "Also removes every cached module.")
        XCTAssertEqual(findings[0].noteButton, .copyCommand("go clean -modcache"))
        try await refusedByCleanup(findings[1])
    }

    func testToolchainVersionParsing() {
        XCTAssertEqual(GoToolchainsRule.toolchainVersion("toolchain@v0.0.1-go1.21.13.darwin-arm64"), ["1", "21", "13"])
        XCTAssertEqual(GoToolchainsRule.toolchainVersion("toolchain@v0.0.1-go1.22.darwin-amd64"), ["1", "22"])
        XCTAssertNil(GoToolchainsRule.toolchainVersion("tools@v0.1.0"))
        XCTAssertEqual(GoToolchainsRule.sdkVersion("go1.22.3"), ["1", "22", "3"])
        XCTAssertNil(GoToolchainsRule.sdkVersion("gopls"))
    }

    func testModuleCacheFollowsEnvironment() {
        XCTAssertEqual(GoToolchainsRule(environment: ["GOMODCACHE": "/m"]).moduleCache(home: home).path, "/m")
        XCTAssertEqual(GoToolchainsRule(environment: ["GOPATH": "/g:/h"]).moduleCache(home: home).path, "/g/pkg/mod")
        XCTAssertEqual(GoToolchainsRule(environment: ["GOPATH": "rel"]).moduleCache(home: home), home.appending(path: "go/pkg/mod"))
    }
}
