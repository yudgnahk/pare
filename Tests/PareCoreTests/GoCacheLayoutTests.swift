import XCTest
@testable import PareCore

/// A Go cache under any name (e.g. `GOCACHE=$PWD/tmp/.cache`) is recognised by its content: never reported, never trashed.
final class GoCacheLayoutTests: XCTestCase {

    private enum Layout: String, CaseIterable {
        case buildCache, moduleCache, combined, goReadmeOnly, plain, foreignReadme, trimOnly
    }

    private static let goReadme = """
        This directory holds cached build artifacts from the Go build system.
        Run "go clean -cache" if the directory is getting too large.
        Run "go clean -fuzzcache" to delete the fuzz testing cache.
        See golang.org to learn more about Go.

        """

    private var tmp: URL!

    override func setUpWithError() throws {
        // Directory listings report `/private/var/…`; keep paths canonical so the engine sees what the walk sees.
        tmp = ScanPolicy.canonicalPathURL(FileManager.default.temporaryDirectory)
            .appending(path: "pare_test_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
    }

    // MARK: - ScanPolicy

    func testGoCacheLayoutTable() throws {
        let expected: [Layout: Bool] = [
            .buildCache: true, .moduleCache: true, .combined: true, .goReadmeOnly: true,
            .plain: false, .foreignReadme: false, .trimOnly: false,
        ]
        for layout in Layout.allCases {
            let url = try makeLayout(layout, at: "\(layout.rawValue)/tmp/.cache")
            XCTAssertEqual(ScanPolicy.isGoCacheLayout(url), expected[layout], layout.rawValue)
            XCTAssertEqual(ScanPolicy.holdsGoCacheLayout(url), expected[layout], layout.rawValue)
        }
    }

    func testFolderDirectlyHoldingGoCacheIsDetected() throws {
        let inner = try makeLayout(.buildCache, at: "repo/tmp/.cache/go")
        let holder = inner.deletingLastPathComponent()

        XCTAssertFalse(ScanPolicy.isGoCacheLayout(holder))
        XCTAssertTrue(ScanPolicy.holdsGoCacheLayout(holder))
    }

    func testPreTrashWalkFindsNestedGoCachesByContent() throws {
        _ = try makeLayout(.buildCache, at: "work/tmp/job1/x/gocache")
        _ = try makeLayout(.moduleCache, at: "work/tmp/job2/x/gomod")
        _ = try makeLayout(.foreignReadme, at: "work/tmp/job3/x/.cache")

        XCTAssertEqual(ScanPolicy.directorySensitiveContent(under: tmp.appending(path: "work/tmp/job1")), .found)
        XCTAssertEqual(ScanPolicy.directorySensitiveContent(under: tmp.appending(path: "work/tmp/job2")), .found)
        XCTAssertEqual(ScanPolicy.directorySensitiveContent(under: tmp.appending(path: "work/tmp/job3")), .clear)
    }

    // MARK: - ProjectArtifactsRule

    func testRuleNeverReportsGoCacheLayouts() async throws {
        var urls: [Layout: URL] = [:]
        for layout in Layout.allCases {
            urls[layout] = try makeLayout(layout, at: "\(layout.rawValue)/tmp/.cache")
        }
        let nested = try makeLayout(.combined, at: "nested/tmp/.cache/go").deletingLastPathComponent()
        try backdate(nested)

        let findings = await scan()
        let paths = Set(findings.map(\.path))

        for layout in [Layout.buildCache, .moduleCache, .combined, .goReadmeOnly] {
            let url = try XCTUnwrap(urls[layout])
            XCTAssertFalse(paths.contains(url.path), layout.rawValue)
        }
        for layout in [Layout.plain, .foreignReadme, .trimOnly] {
            let url = try XCTUnwrap(urls[layout])
            XCTAssertTrue(paths.contains(url.path), "\(layout.rawValue) is an ordinary .cache: \(paths)")
        }
        XCTAssertFalse(paths.contains(nested.path), "a .cache directly holding a Go cache")
        XCTAssertEqual(findings.first { $0.path == urls[.plain]?.path }?.riskLevel, .safe)
    }

    // MARK: - CleanupEngine

    func testCleanupRefusesGoCacheLayoutsLabelledSafe() async throws {
        let build = try makeLayout(.buildCache, at: "a/tmp/.cache")
        let module = try makeLayout(.moduleCache, at: "b/tmp/.cache")
        let plain = try makeLayout(.plain, at: "c/tmp/.cache")

        let result = try await makeEngine().clean(
            findings: [build, module, plain].map { finding($0, category: .projectArtifacts) },
            profileName: "test", dryRun: true
        )

        XCTAssertEqual(result.succeeded.map(\.originalPath), [plain.path], "\(result.skipped)")
        XCTAssertEqual(Set(result.skipped.map(\.path)), [build.path, module.path])
        for item in result.skipped {
            guard case .workingSetProtected = item.error else {
                XCTFail("expected .workingSetProtected for \(item.path), got \(item.error)")
                continue
            }
        }
        XCTAssertFalse(ScanPolicy.isReclaimableProjectArtifact(build, registeredRootPaths: [tmp.path]))
        XCTAssertFalse(ScanPolicy.isReclaimableProjectArtifact(module, registeredRootPaths: [tmp.path]))
        XCTAssertTrue(ScanPolicy.isReclaimableProjectArtifact(plain, registeredRootPaths: [tmp.path]))
    }

    func testCleanupRefusesFolderHoldingGoCacheLayout() async throws {
        _ = try makeLayout(.buildCache, at: "work/tmp/job/.cache")
        let job = tmp.appending(path: "work/tmp/job")
        try backdate(job)

        let result = try await makeEngine().clean(
            findings: [finding(job, category: .temporaryFiles)], profileName: "test", dryRun: true
        )

        XCTAssertTrue(result.succeeded.isEmpty, "\(result.succeeded.map(\.originalPath))")
        let error = try XCTUnwrap(result.skipped.first?.error)
        guard case .holdsProtectedContent = error else { return XCTFail("\(error)") }
    }

    // MARK: - Inside a Go cache (per-project GOMODCACHE)

    /// `GOMODCACHE=$PWD/tmp/pkg/mod`: a module's own `go.mod` must not make its `dist` a project artifact.
    private func makeModuleDist() throws -> URL {
        let mod = try makeLayout(.moduleCache, at: "proj/tmp/pkg/mod")
        let module = mod.appending(path: "github.com/x/y@v1.2.3")
        try write(Data("module github.com/x/y\n".utf8), to: module.appending(path: "go.mod"))
        try write(Data(repeating: 0x04, count: 1024), to: module.appending(path: "dist/bundle.js"))
        try backdate(tmp.appending(path: "proj"))
        return module.appending(path: "dist")
    }

    func testIsInsideGoCacheLayoutWalksAncestors() throws {
        let dist = try makeModuleDist()
        let plain = try makeLayout(.plain, at: "other/dist")

        XCTAssertTrue(ScanPolicy.isInsideGoCacheLayout(dist))
        XCTAssertFalse(ScanPolicy.isInsideGoCacheLayout(plain))
        XCTAssertFalse(ScanPolicy.isInsideGoCacheLayout(tmp.appending(path: "proj/tmp/pkg/mod")), "ancestors only")
    }

    func testRuleSkipsArtifactsInsideGoModuleCache() async throws {
        let dist = try makeModuleDist()
        let plainDist = tmp.appending(path: "app/dist")
        try write(Data("module example.com/app\n".utf8), to: tmp.appending(path: "app/go.mod"))
        try write(Data(repeating: 0x05, count: 1024), to: plainDist.appending(path: "bundle.js"))
        try backdate(tmp.appending(path: "app"))

        // `dist` is git-gated (only `.ignoredUntracked` passes), so the Go-cache check alone must drop the module's.
        let findings = await scan(gitStatus: .ignoredUntracked)
        let paths = Set(findings.map(\.path))

        XCTAssertFalse(paths.contains(dist.path), "\(paths)")
        XCTAssertTrue(paths.contains(URL(fileURLWithPath: plainDist.path).path), "ordinary dist still reported: \(paths)")
        XCTAssertFalse(ScanPolicy.isReclaimableProjectArtifact(dist, registeredRootPaths: [tmp.path]))
    }

    func testCleanupRefusesArtifactInsideGoModuleCache() async throws {
        let dist = try makeModuleDist()

        let result = try await makeEngine().clean(
            findings: [finding(dist, category: .projectArtifacts)], profileName: "test", dryRun: true
        )

        XCTAssertTrue(result.succeeded.isEmpty, "\(result.succeeded.map(\.originalPath))")
        let error = try XCTUnwrap(result.skipped.first?.error)
        guard case .workingSetProtected = error else { return XCTFail("\(error)") }
    }

    func testHolderTwoLevelsAboveGoCacheIsDetected() throws {
        let cache = try makeLayout(.buildCache, at: "repo2/.cache/go/build")
            .deletingLastPathComponent().deletingLastPathComponent()
        let plain = try makeLayout(.plain, at: "repo3/.cache/a/b")
            .deletingLastPathComponent().deletingLastPathComponent()

        XCTAssertTrue(ScanPolicy.holdsGoCacheLayout(cache))
        XCTAssertFalse(ScanPolicy.holdsGoCacheLayout(plain))
    }

    func testRuleDoesNotReportCacheTwoLevelsAboveGoCache() async throws {
        let repo = tmp.appending(path: "repo2")
        try write(Data("{}\n".utf8), to: repo.appending(path: "package.json"))
        _ = try makeLayout(.buildCache, at: "repo2/.cache/go/build")
        try backdate(repo)

        let findings = await scan()
        let paths = Set(findings.map(\.path))

        XCTAssertFalse(paths.contains(URL(fileURLWithPath: repo.appending(path: ".cache").path).path), "\(paths)")
    }

    // MARK: - Helpers

    /// Creates `relative` holding `layout`, then back-dates the folder and its children past every age gate.
    @discardableResult
    private func makeLayout(_ layout: Layout, at relative: String) throws -> URL {
        let dir = tmp.appending(path: relative)
        try write(Data(repeating: 0xAB, count: 1024), to: dir.appending(path: "content.bin"))
        switch layout {
        case .buildCache:
            try writeBuildCache(in: dir)
        case .moduleCache:
            try writeModuleCache(in: dir)
        case .combined:
            try writeBuildCache(in: dir)
            try writeModuleCache(in: dir)
        case .plain:
            try write(Data("cached\n".utf8), to: dir.appending(path: "README"))
        case .foreignReadme:
            try write(Data("This directory holds cached files for the web build.\n".utf8), to: dir.appending(path: "README"))
            try write(Data("1700000000\n".utf8), to: dir.appending(path: "trim.txt"))
        case .goReadmeOnly:
            try write(Data(Self.goReadme.utf8), to: dir.appending(path: "README"))
        case .trimOnly:
            try write(Data("1700000000\n".utf8), to: dir.appending(path: "trim.txt"))
        }
        try backdate(dir)
        return URL(fileURLWithPath: dir.path)
    }

    private func writeBuildCache(in dir: URL) throws {
        try write(Data(Self.goReadme.utf8), to: dir.appending(path: "README"))
        try write(Data("1700000000\n".utf8), to: dir.appending(path: "trim.txt"))
        try write(Data(repeating: 0x01, count: 512), to: dir.appending(path: "00/00ab-a"))
        try write(Data(repeating: 0x02, count: 512), to: dir.appending(path: "ff/ffcd-d"))
    }

    private func writeModuleCache(in dir: URL) throws {
        try write(Data(repeating: 0x03, count: 512), to: dir.appending(path: "cache/download/github.com/acme/lib/@v/v1.2.3.zip"))
        try write(Data("module github.com/acme/lib\n".utf8), to: dir.appending(path: "github.com/acme/lib@v1.2.3/go.mod"))
    }

    private func write(_ data: Data, to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file)
    }

    /// Back-dates `dir` and everything under it, deepest first so parent mtimes are not refreshed afterwards.
    private func backdate(_ dir: URL) throws {
        let old = Date().addingTimeInterval(-30 * 86400)
        let descendants = FileManager.default.enumerator(atPath: dir.path)?.allObjects as? [String] ?? []
        for relative in descendants.sorted(by: { $0.count > $1.count }) {
            try FileManager.default.setAttributes(
                [.modificationDate: old, .creationDate: old], ofItemAtPath: dir.appending(path: relative).path
            )
        }
        try FileManager.default.setAttributes([.modificationDate: old, .creationDate: old], ofItemAtPath: dir.path)
    }

    private func makeEngine() -> CleanupEngine {
        let rootPath = tmp.path
        return CleanupEngineFixture.make(
            store: CleanupTransactionStore(directory: tmp.appending(path: "store")),
            projectRootsProvider: { [rootPath] },
            exclusionsProvider: { .empty },
            goCacheLocations: GoCacheLocations(query: { nil }, environment: [:], home: tmp.appending(path: "nohome"))
        )
    }

    private func finding(_ url: URL, category: ScanCategory) -> ScanFinding {
        ScanFinding(
            category: category,
            riskLevel: .safe,
            reason: "fixture",
            path: url.path,
            sizeBytes: 2048,
            lastUsed: Date().addingTimeInterval(-30 * 86400),
            confidence: 1.0
        )
    }

    private func scan(gitStatus: GitArtifactStatus = .notInRepository) async -> [ScanFinding] {
        let storeURL = FileManager.default.temporaryDirectory
            .appending(path: "pare_test_store_\(UUID().uuidString)/project-roots.json")
        defer { try? FileManager.default.removeItem(at: storeURL.deletingLastPathComponent()) }
        try? FileManager.default.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let store = ProjectRootsStore(confirmed: [], excluded: [], manual: [tmp.path], lastDiscoveredAt: Date())
        try? JSONEncoder().encode(store).write(to: storeURL)
        let suiteName = "pare.tests.go-cache-layout.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let rule = ProjectArtifactsRule(
            discovery: ProjectRootDiscovery(storeURL: storeURL),
            pathStore: ProjectScanPathStore(defaults: defaults),
            gitInspector: StubGitInspector(status: gitStatus)
        )
        return await rule.customScan(environment: ScanEnvironment.current()) ?? []
    }
}
