import XCTest
@testable import PareCore

/// Some folders in `~/Library/Caches` hold live environments, system state or downloads nobody rebuilds: never `.safe`.
final class CachesFolderLiveDataTests: XCTestCase {

    private static let systemStateNames = [
        "com.apple.HomeKit", "com.apple.homed", "com.apple.containermanagerd", "CloudKit", "com.apple.bird",
    ]
    private static let reviewNames = ["llama.cpp", "Buzz", "pdm", "org.R-project.R", "deno", "Coursier"]
    private static let sizeOnlyNames = ["JetBrains", "ms-playwright-mcp"]

    private var tmp: URL!

    private var caches: URL { tmp.appending(path: "Library/Caches") }

    override func setUpWithError() throws {
        tmp = ScanPolicy.canonicalPathURL(FileManager.default.temporaryDirectory)
            .appending(path: "pare_test_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
    }

    // MARK: - Poetry

    func testOnlyPoetryDownloadsAreOutsideTheProtectedPart() {
        let cases: [(relative: String, protected: Bool)] = [
            ("Library/Caches/pypoetry", true),
            ("Library/Caches/pypoetry/virtualenvs", true),
            ("Library/Caches/pypoetry/virtualenvs/app-AbC-py3.12", true),
            ("Library/Caches/pypoetry/virtualenvs/app-AbC-py3.12/lib/cache", true),
            ("Library/Caches/PyPoetry/VirtualEnvs", true),
            ("Library/Caches/pypoetry/something-new", true),
            ("Library/Caches/pypoetry/cache-old", true),
            ("Library/Caches/pypoetry/cache", false),
            ("Library/Caches/pypoetry/cache/repositories/PyPI", false),
            ("Library/Caches/pypoetry/artifacts", false),
            ("Library/Caches/pypoetry/artifacts/ab/cd", false),
            ("Library/Caches/pypoetry-old", false),
            ("Projects/pypoetry/virtualenvs", false),
        ]
        for testCase in cases {
            let url = URL(fileURLWithPath: "/Users/u/" + testCase.relative)
            XCTAssertEqual(ScanPolicy.isProtectedUserDataPath(url, aiDataRoots: []), testCase.protected, testCase.relative)
            XCTAssertEqual(
                ScanPolicy.isNeverCleanPath(url, customRoots: [], aiDataRoots: []), testCase.protected, testCase.relative
            )
        }
    }

    func testPythonRuleOffersOnlyPoetryDownloads() async throws {
        let cache = try makeFolder("pypoetry/cache")
        let artifacts = try makeFolder("pypoetry/artifacts")
        try makeFolder("pypoetry/virtualenvs/app-AbC-py3.12")

        let findings = await PythonCachesRule().customScan(environment: ScanEnvironment(homeDirectory: tmp)) ?? []

        XCTAssertEqual(Set(findings.map(\.path)), [cache.path, artifacts.path])
        XCTAssertTrue(findings.allSatisfy { $0.riskLevel == .safe })
    }

    func testPythonRuleOffersNothingWhenPoetryHasOnlyEnvironments() async throws {
        try makeFolder("pypoetry/virtualenvs/app-AbC-py3.12")

        let findings = await PythonCachesRule().customScan(environment: ScanEnvironment(homeDirectory: tmp)) ?? []

        XCTAssertEqual(findings.map(\.path), [])
    }

    func testEngineRefusesPoetryEnvironmentsWhateverTheLabel() async throws {
        let environment = try makeFolder("pypoetry/virtualenvs/app-AbC-py3.12")
        let paths = [
            URL(fileURLWithPath: caches.appending(path: "pypoetry").path),
            URL(fileURLWithPath: caches.appending(path: "pypoetry/virtualenvs").path),
            environment,
            environment.appending(path: "entry.bin"),
        ]

        try await assertProtectedForEveryLabel(paths, category: .developerPackageCaches)
    }

    func testFoldersAbovePoetryHoldANeverCleanLocation() {
        let home = URL(fileURLWithPath: "/Users/u")
        for relative in ["Library/Caches", "Library"] {
            XCTAssertTrue(
                ScanPolicy.holdsNeverCleanLocation(
                    home.appending(path: relative), home: home, customRoots: [], aiDataRoots: []
                ),
                relative
            )
        }
    }

    func testEngineStillCleansPoetryDownloads() async throws {
        let folders = [try makeFolder("pypoetry/cache"), try makeFolder("pypoetry/artifacts")]
        try makeFolder("pypoetry/virtualenvs/app-AbC-py3.12")

        let result = try await makeEngine().quickClean(
            findings: folders.map { finding($0, risk: .safe, category: .developerPackageCaches) },
            profileName: "test", dryRun: true
        )

        XCTAssertEqual(Set(result.succeeded.map(\.originalPath)), Set(folders.map(\.path)), "\(result.skipped)")
    }

    // MARK: - System state

    func testSystemStateIsNeverOffered() async throws {
        for name in Self.systemStateNames {
            try makeFolder(name)
        }
        let ordinary = try makeFolder("com.example.app")

        let findings = await UserCachesRule().customScan(environment: ScanEnvironment(homeDirectory: tmp)) ?? []

        XCTAssertEqual(findings.map(\.path), [ordinary.path])
    }

    func testEngineRefusesSystemStateWhateverTheLabel() async throws {
        let folders = try Self.systemStateNames.map { try makeFolder($0) }

        try await assertProtectedForEveryLabel(
            folders + folders.map { $0.appending(path: "entry.bin") }, category: .userCaches
        )
    }

    func testSystemStateNamesMatchWholeFoldersOnly() {
        for relative in ["Library/Caches/CloudKit-old", "Library/Caches/com.apple.homed2", "Projects/CloudKit"] {
            let url = URL(fileURLWithPath: "/Users/u/" + relative)
            XCTAssertFalse(ScanPolicy.isNeverCleanPath(url, customRoots: [], aiDataRoots: []), relative)
        }
    }

    // MARK: - Review

    func testModelsPackagesAndSavedDataAreReview() async throws {
        for name in Self.reviewNames {
            try makeFolder(name)
        }

        let findings = await UserCachesRule().customScan(environment: ScanEnvironment(homeDirectory: tmp)) ?? []

        XCTAssertEqual(
            Set(findings.map(\.path)), Set(Self.reviewNames.map { caches.appending(path: $0).path })
        )
        for found in findings {
            let name = URL(fileURLWithPath: found.path).lastPathComponent
            XCTAssertEqual(found.riskLevel, .review, name)
            XCTAssertTrue(found.reason.contains("(\(name))"), found.reason)
            XCTAssertFalse(found.reason.contains("reconstructible"), found.reason)
        }
    }

    /// The engine always refuses Local History and signed-in profiles, so the rows must not count or be tickable.
    func testFoldersTheEngineAlwaysRefusesAreSizeOnly() async throws {
        for name in Self.sizeOnlyNames {
            try makeFolder(name)
        }
        try makeFolder("com.apple.nsurlsessiond")

        let findings = await UserCachesRule().customScan(environment: ScanEnvironment(homeDirectory: tmp)) ?? []

        XCTAssertEqual(Set(findings.map(\.path)), Set(Self.sizeOnlyNames.map { caches.appending(path: $0).path }))
        for found in findings {
            XCTAssertEqual(found.riskLevel, .advanced, found.path)
            XCTAssertTrue(found.reason.hasPrefix("Size only"), found.reason)
        }
    }

    func testEngineRefusesTheirContentUnderAReviewLabelToo() async throws {
        try makeFolder("JetBrains/GoLand2026.1/LocalHistory")
        try makeFolder("ms-playwright-mcp/profile/Default/Cookies")
        for name in Self.sizeOnlyNames {
            let folder = URL(fileURLWithPath: caches.appending(path: name).path)
            let result = try await makeEngine().deepClean(
                findings: [finding(folder, risk: .review, category: .userCaches)],
                profileName: "test", dryRun: true, confirmed: true
            )
            XCTAssertTrue(result.succeeded.isEmpty, name)
        }
    }

    func testEngineRefusesASafeLabelButTakesReview() async throws {
        for name in Self.reviewNames {
            let folder = try makeFolder(name)
            let engine = makeEngine()

            let safe = try await engine.quickClean(
                findings: [finding(folder, risk: .safe, category: .userCaches)], profileName: "test", dryRun: true
            )
            let review = try await engine.deepClean(
                findings: [finding(folder, risk: .review, category: .userCaches)],
                profileName: "test", dryRun: true, confirmed: true
            )

            XCTAssertTrue(safe.succeeded.isEmpty, name)
            guard case .some(.reviewRequired(_)) = safe.skipped.first?.error else {
                XCTFail("\(name): expected .reviewRequired, got \(safe.skipped)")
                continue
            }
            XCTAssertEqual(review.succeeded.map(\.originalPath), [folder.path], "\(name): \(review.skipped)")
        }
    }

    // MARK: - Helpers

    /// Creates `<tmp>/Library/Caches/<relative>` with one file, back-dated past the cache age gate.
    @discardableResult
    private func makeFolder(_ relative: String) throws -> URL {
        let folder = caches.appending(path: relative)
        let file = folder.appending(path: "entry.bin")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(repeating: 0x42, count: 2048).write(to: file)
        let old = Date().addingTimeInterval(-30 * 86400)
        for url in [file, folder] {
            try FileManager.default.setAttributes([.modificationDate: old, .creationDate: old], ofItemAtPath: url.path)
        }
        return URL(fileURLWithPath: folder.path)
    }

    private func assertProtectedForEveryLabel(
        _ urls: [URL], category: ScanCategory, file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        for risk in [RiskLevel.safe, .review] {
            let result = try await makeEngine().clean(
                findings: urls.map { finding($0, risk: risk, category: category) }, profileName: "test", dryRun: true
            )
            XCTAssertTrue(result.succeeded.isEmpty, "\(result.succeeded.map(\.originalPath))", file: file, line: line)
            XCTAssertEqual(Set(result.skipped.map(\.path)), Set(urls.map(\.path)), file: file, line: line)
            for item in result.skipped {
                guard case .workingSetProtected = item.error else {
                    XCTFail("expected .workingSetProtected for \(item.path), got \(item.error)", file: file, line: line)
                    continue
                }
            }
        }
    }

    private func makeEngine() -> CleanupEngine {
        CleanupEngineFixture.make(
            store: CleanupTransactionStore(directory: tmp.appending(path: "store")),
            projectRootsProvider: { [] },
            exclusionsProvider: { .empty },
            goCacheLocations: GoCacheLocations(query: { nil }, environment: [:], home: tmp.appending(path: "nohome"))
        )
    }

    private func finding(_ url: URL, risk: RiskLevel, category: ScanCategory) -> ScanFinding {
        ScanFinding(
            category: category,
            riskLevel: risk,
            reason: "fixture",
            path: url.path,
            sizeBytes: 2048,
            lastUsed: Date().addingTimeInterval(-30 * 86400),
            confidence: 1.0
        )
    }
}
