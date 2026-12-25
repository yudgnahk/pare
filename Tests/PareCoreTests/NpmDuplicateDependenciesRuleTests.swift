import XCTest
@testable import PareCore

/// Large npm `node_modules` are explained with a pnpm hint, never offered for cleanup.
final class NpmDuplicateDependenciesRuleTests: XCTestCase {

    private static let threshold: Int64 = 1024 * 1024
    private var tmp: URL!
    private var projects: URL { tmp.appending(path: "Projects") }

    override func setUpWithError() throws {
        tmp = ScanPolicy.canonicalPathURL(FileManager.default.temporaryDirectory)
            .appending(path: "pare_npmdeps_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: projects, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
    }

    private func write(_ relative: String, bytes: Int = 16) throws {
        let url = projects.appending(path: relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((0..<bytes).map { _ in UInt8.random(in: 0...255) }).write(to: url)
    }

    /// A project with `lockfiles` and a `node_modules` holding `bytes` of package data.
    private func makeProject(_ name: String, lockfiles: [String] = ["package-lock.json"], bytes: Int = 2 * 1024 * 1024) throws {
        try write("\(name)/package.json")
        for lockfile in lockfiles { try write("\(name)/\(lockfile)") }
        try write("\(name)/node_modules/left-pad/index.js", bytes: bytes)
    }

    private func scan(roots: [URL]? = nil) async throws -> [ScanFinding] {
        let roots = roots ?? [projects]
        let rule = NpmDuplicateDependenciesRule(rootsProvider: { roots }, minimumBytes: Self.threshold)
        let findings = await rule.customScan(environment: ScanEnvironment(homeDirectory: tmp))
        return try XCTUnwrap(findings)
    }

    func testLargeNpmNodeModulesIsOneExplainOnlyDiagnostic() async throws {
        try makeProject("web")

        let findings = try await scan()

        XCTAssertEqual(findings.count, 1)
        let finding = try XCTUnwrap(findings.first)
        XCTAssertEqual(finding.path, projects.appending(path: "web/node_modules").path)
        XCTAssertEqual(finding.category, .diagnostics)
        XCTAssertEqual(finding.riskLevel, .advanced)
        XCTAssertEqual(finding.annotationsWithoutBrief, [
            .explainOnly(action: NpmDuplicateDependenciesRule.action), .noteAction(.revealInFinder(path: finding.path)),
        ])
        let brief = assertBrief(finding, kind: .npmDuplicateDependencies, namedTitle: true)
        XCTAssertEqual(brief?.title, "web uses npm")
        XCTAssertEqual(brief?.secondLine, "pnpm would share one package store.")
        XCTAssertEqual(finding.reason, "\"web\" uses npm — \(NpmDuplicateDependenciesRule.action)")
    }

    func testRootThatIsItselfAProjectIsChecked() async throws {
        try makeProject("web")

        let findings = try await scan(roots: [projects.appending(path: "web")])

        XCTAssertEqual(findings.map(\.path), [projects.appending(path: "web/node_modules").path])
    }

    func testPnpmProjectsAndSmallTreesAreNotReported() async throws {
        try makeProject("pnpm-lock", lockfiles: ["package-lock.json", "pnpm-lock.yaml"])
        try makeProject("pnpm-layout")
        try write("pnpm-layout/node_modules/.modules.yaml")
        try makeProject("no-lockfile", lockfiles: [])
        try makeProject("small", bytes: 1024)

        let findings = try await scan()

        XCTAssertTrue(findings.isEmpty, findings.map(\.path).description)
    }

    func testSymlinkedNodeModulesIsNotReported() async throws {
        try makeProject("real")
        try write("linked/package.json")
        try write("linked/package-lock.json")
        try FileManager.default.createSymbolicLink(
            at: projects.appending(path: "linked/node_modules"),
            withDestinationURL: projects.appending(path: "real/node_modules")
        )

        let findings = try await scan()

        XCTAssertEqual(findings.map(\.path), [projects.appending(path: "real/node_modules").path])
    }

    func testOnlyTheLargestFiveAreListed() async throws {
        for index in 0..<7 {
            try makeProject("app\(index)", bytes: (2 + index) * 1024 * 1024)
        }

        let findings = try await scan()

        XCTAssertEqual(findings.count, NpmDuplicateDependenciesRule.maxFindings)
        XCTAssertEqual(findings.first?.path, projects.appending(path: "app6/node_modules").path)
        XCTAssertTrue(findings.last?.reason.contains("(+2 more)") == true)
    }

    func testCleanupEngineRefusesTheFinding() async throws {
        try makeProject("web")
        let findings = try await scan()
        let finding = try XCTUnwrap(findings.first)
        let engine = CleanupEngineFixture.make(
            store: CleanupTransactionStore(directory: tmp.appending(path: "transactions")),
            projectRootsProvider: { [] },
            exclusionsProvider: { .empty },
            trashItem: { url in
                XCTFail("an npm diagnostic must never reach the Trash: \(url.path)")
                return nil
            }
        )

        let result = try await engine.clean(findings: [finding], profileName: "test")

        XCTAssertTrue(result.succeeded.isEmpty)
        guard case .advancedRiskBlocked = try XCTUnwrap(result.skipped.first).error else {
            return XCTFail("expected .advancedRiskBlocked")
        }
    }

    func testRegisteredInTheDeveloperProfileOnly() {
        let id = NpmDuplicateDependenciesRule().id
        XCTAssertTrue(RuleCatalog.developer.contains { $0.id == id })
        XCTAssertFalse(RuleCatalog.baseline.contains { $0.id == id })
    }
}
