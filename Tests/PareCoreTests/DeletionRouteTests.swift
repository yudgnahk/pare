import XCTest
@testable import PareCore

/// Only positively identified rebuildable caches may be deleted for good; anything else must route to the Trash.
final class DeletionRouteTests: XCTestCase {

    private let home = URL(fileURLWithPath: "/Users/u")

    private func route(_ path: String, _ category: ScanCategory, risk: RiskLevel = .safe) -> DeletionRoute {
        let absolute = path.hasPrefix("/") ? path : home.path + "/" + path
        let finding = ScanFinding(category: category, riskLevel: risk, reason: "test", path: absolute,
                                  sizeBytes: 1, lastUsed: nil, confidence: 1)
        return ScanPolicy.deletionRoute(for: finding, home: home)
    }

    func testRebuildableCachesArePermanent() {
        let cases: [(path: String, category: ScanCategory)] = [
            (".npm/_cacache", .developerPackageCaches),
            (".bun/install/cache", .developerPackageCaches),
            (".cargo/registry/cache", .developerPackageCaches),
            (".cargo/registry/src", .developerPackageCaches),
            (".cargo/git/db", .developerPackageCaches),
            (".cargo/git/checkouts", .developerPackageCaches),
            (".rustup/downloads", .developerPackageCaches),
            (".bundle/cache", .developerPackageCaches),
            (".gradle/caches", .developerBuildArtifacts),
            (".gradle/wrapper/dists", .developerBuildArtifacts),
            (".ivy2/cache", .developerBuildArtifacts),
            ("Library/Caches/Yarn", .developerPackageCaches),
            ("Library/Caches/CocoaPods", .developerPackageCaches),
            ("Library/Caches/org.swift.swiftpm", .developerPackageCaches),
            ("Library/Caches/Homebrew", .developerPackageCaches),
            ("Library/Caches/pip", .developerPackageCaches),
            ("Library/Caches/com.microsoft.VSCode.ShipIt/update.zip", .developerPackageCaches),
            ("Library/Application Support/Code/CachedExtensionVSIXs/ms-python.python-1.0.0", .developerPackageCaches),
            ("Library/Application Support/Cursor/Cache", .aiToolCaches),
            ("Library/Application Support/Claude/Code Cache", .aiToolCaches),
            ("Library/Application Support/Windsurf/CachedData", .aiToolCaches),
            ("Library/Application Support/Google/Chrome/GrShaderCache", .browserCaches),
            ("Library/Application Support/Google/Chrome/Profile 1/Code Cache", .browserCaches),
            ("Library/Application Support/Microsoft Edge/Default/GPUCache", .browserCaches),
        ]
        for testCase in cases {
            XCTAssertEqual(route(testCase.path, testCase.category), .permanent, testCase.path)
        }
    }

    func testReviewAndAdvancedLabelsNeverRoutePermanent() {
        for risk in [RiskLevel.review, .advanced] {
            XCTAssertEqual(route(".npm/_cacache", .developerPackageCaches, risk: risk), .trash)
            XCTAssertEqual(
                route("Library/Application Support/Google/Chrome/Default/GPUCache", .browserCaches, risk: risk), .trash
            )
        }
    }

    func testRegrownFindingKeepsTheRouteOfItsOriginalLabel() {
        let cases: [(path: String, category: ScanCategory, risk: RiskLevel, expected: DeletionRoute)] = [
            (".npm/_cacache", .developerPackageCaches, .safe, .permanent),
            (".npm/_cacache", .developerPackageCaches, .review, .trash),
            (".npm/_cacache", .developerPackageCaches, .advanced, .trash),
            ("Library/Caches/com.example.unknown", .userCaches, .safe, .trash),
            ("Library/Application Support/Google/Chrome/Default/Service Worker", .browserCaches, .safe, .trash),
        ]
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        for testCase in cases {
            let path = home.path + "/" + testCase.path
            let original = ScanFinding(category: testCase.category, riskLevel: testCase.risk, reason: "test", path: path,
                                       sizeBytes: 4096, lastUsed: nil, confidence: 1)
            let item = CleanupItem(originalPath: path, trashedPath: nil, sizeBytes: 4096, reason: "", riskLevel: .safe)
            let record = CleanupTransaction(timestamp: now.addingTimeInterval(-86_400), profileName: "all",
                                            isDryRun: false, items: [item])

            let regrown = RegrowthDetector(history: { [record] }, now: { now }).apply(to: [original])

            XCTAssertEqual(regrown.map(\.riskLevel), [testCase.risk == .advanced ? .advanced : .review], testCase.path)
            XCTAssertEqual(regrown.map { ScanPolicy.deletionRoute(for: $0, home: home) }, [testCase.expected],
                           "\(testCase.path) \(testCase.risk)")
        }
    }

    func testAdvancedNeverRoutesPermanentWhateverItsAnnotation() {
        let finding = ScanFinding(category: .developerPackageCaches, riskLevel: .advanced, reason: "test",
                                  path: home.path + "/.npm/_cacache", sizeBytes: 1, lastUsed: nil, confidence: 1,
                                  annotations: [.regrew(days: 1, originalRisk: .safe)])

        XCTAssertEqual(ScanPolicy.deletionRoute(for: finding, home: home), .trash)
    }

    func testSafeItemsThatAreNotCachesGoToTheTrash() {
        let cases: [(path: String, category: ScanCategory)] = [
            // Old IDE versions; Caches/JetBrains also holds LocalHistory
            ("Library/Application Support/JetBrains/GoLand2023.1", .developerPackageCaches),
            ("Library/Caches/JetBrains/GoLand2024.1", .developerPackageCaches),
            // Duplicate extensions and wrong-platform content
            (".vscode/extensions/ms-python.python-1.0.0", .developerPackageCaches),
            (".vscode/extensions/tool-1.0.0/bin/win32-x64", .developerPackageCaches),
            ("Library/Application Support/Code/CachedExtensionVSIXs/tool/win32-x64", .developerPackageCaches),
            // Codex staging, logs, crash reports, Docker
            (".codex/.tmp/bundled-marketplaces/openai-bundled.staging-1", .aiToolCaches),
            ("Library/Logs/App/a.log", .logsAndCrashReports),
            ("Library/DiagnosticReports/a.ips", .logsAndCrashReports),
            (".copilot/logs", .aiToolCaches),
            ("Library/Containers/com.docker.docker/Data/log", .developerPackageCaches),
            // Project build output
            ("code/app/build", .projectArtifacts),
            ("code/app/.build", .developerBuildArtifacts),
            ("Library/Developer/Xcode/DerivedData/App-abc/Build", .projectArtifacts),
            // OpenCode history, tool folders that mix settings or environments with cache
            (".local/share/opencode/log", .aiToolCaches),
            (".local/share/opencode/snapshot", .aiToolCaches),
            (".tabnine", .aiToolCaches),
            (".continue/.index", .aiToolCaches),
            ("Library/Caches/pypoetry", .developerPackageCaches),
            ("Library/Caches/pypoetry/cache", .developerPackageCaches),
            ("Library/Caches/pypoetry/virtualenvs", .developerPackageCaches),
            // Installed tools that can keep user data beside their code
            (".npm/_npx/0a1b2c", .developerPackageCaches),
            ("Library/Caches/pnpm", .developerPackageCaches),
            ("Library/Caches/pnpm/dlx/abc", .developerPackageCaches),
            // Files written by programs run from Xcode
            ("Library/Developer/Xcode/DerivedData/App-abc/Build/a.o", .developerBuildArtifacts),
            ("Library/Developer/Xcode/DerivedData", .developerBuildArtifacts),
            // Contents nobody has confirmed
            ("Library/Caches/com.github.copilot-for-xcode", .aiToolCaches),
            (".continue/cache", .aiToolCaches),
            (".cache/opencode", .aiToolCaches),
            // User folders
            ("Downloads/setup.exe", .developerPackageCaches),
            ("Downloads/.npm/_cacache", .developerPackageCaches),
            ("Desktop/Library/Caches/Yarn", .developerPackageCaches),
            ("Documents/Library/Developer/Xcode/DerivedData", .developerBuildArtifacts),
            // Site data
            ("Library/Application Support/Google/Chrome/Default/Service Worker", .browserCaches),
            ("Library/Application Support/Google/Chrome/Default/IndexedDB", .browserCaches),
        ]
        for testCase in cases {
            XCTAssertEqual(route(testCase.path, testCase.category), .trash, testCase.path)
        }
    }

    func testUnknownAppCachesGoToTheTrash() {
        for category in ScanCategory.allCases {
            XCTAssertEqual(route("Library/Caches/com.example.unknown", category), .trash, category.rawValue)
        }
    }

    func testTemporaryFilesGoToTheTrash() {
        let paths = ["/private/tmp/report.txt", "/tmp/report.txt", "/private/var/folders/ab/cd/T/TemporaryItems/draft",
                     "Library/Caches/TemporaryItems/draft"]
        for path in paths {
            XCTAssertEqual(route(path, .temporaryFiles), .trash, path)
        }
    }

    func testOnlyWholeComponentsMatch() {
        let paths = [
            "Library/Caches/pnpm-old", "Library/Caches/Yarn.backup", "Library/Caches/Homebrew-old", ".cache/uvicorn",
            ".cache/uv", ".cache/opencode-backup", ".npm/_cacache-old", "Library/Developer/Xcode/DerivedData-old",
            "Library/Application Support/Cursor/CachedDataOld",
        ]
        for path in paths {
            XCTAssertEqual(route(path, .developerPackageCaches), .trash, path)
        }
    }

    func testParentsOfACacheAndPathsOutsideHomeGoToTheTrash() {
        let paths = [
            "/Users/u", ".npm", ".cargo/registry", "Library/Caches", ".npm/_cacache/../../Documents/notes",
            "/Users/other/.npm/_cacache", "/Volumes/Backup/Users/u/.npm/_cacache", "/Users/u2/.npm/_cacache",
        ]
        for path in paths {
            XCTAssertEqual(route(path, .developerPackageCaches), .trash, path)
        }
    }

    func testMountPointAtOrInsideTheItemIsFound() {
        let cache = URL(fileURLWithPath: "/Users/u/.npm/_cacache")

        XCTAssertTrue(ScanPolicy.holdsMountPoint(cache, mountPoints: ["/", cache.path]))
        XCTAssertTrue(ScanPolicy.holdsMountPoint(cache, mountPoints: ["/", cache.path + "/disk"]))
        XCTAssertFalse(ScanPolicy.holdsMountPoint(cache, mountPoints: ["/", "/Users/u", cache.path + "-old"]))
    }

    /// Foundation spells an existing `/private/tmp` path differently from a missing one.
    func testMountPointIsFoundWhetherOrNotEitherPathExists() throws {
        let folder = URL(fileURLWithPath: "/private/tmp/DeletionRoute-\(UUID().uuidString)")
        let missing = folder.path + "/disk"
        XCTAssertTrue(ScanPolicy.holdsMountPoint(folder, mountPoints: [missing]))

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertTrue(ScanPolicy.holdsMountPoint(folder, mountPoints: [missing]))
        XCTAssertTrue(ScanPolicy.holdsMountPoint(folder, mountPoints: ["/tmp/" + folder.lastPathComponent + "/disk"]))
        XCTAssertFalse(ScanPolicy.holdsMountPoint(folder, mountPoints: [folder.path + "-old"]))
    }

    func testSystemMountPointsIncludeTheRootVolume() throws {
        let mounts = try XCTUnwrap(PermanentCacheDeletion.systemMountPoints())
        XCTAssertTrue(mounts.contains("/"), "\(mounts)")
    }
}
