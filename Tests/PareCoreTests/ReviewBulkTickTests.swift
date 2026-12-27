import XCTest
@testable import PareCore

/// Which Review rows a category checkbox may take: only the listed kinds, never what may hold the user's own data.
final class ReviewBulkTickTests: XCTestCase {

    private static let home = "/nonexistent/pare-bulk/home"
    private let homeURL = URL(fileURLWithPath: home)
    private let mb: Int64 = 1_000_000

    private func mayTick(_ path: String, _ category: ScanCategory) -> Bool {
        ScanPolicy.mayTickReviewInBulk(URL(fileURLWithPath: Self.home + path), category: category, home: homeURL)
    }

    private func finding(
        _ category: ScanCategory, _ path: String, _ megabytes: Int64, risk: RiskLevel = .review
    ) -> ScanFinding {
        ScanFinding(
            category: category, riskLevel: risk, reason: "test", path: path, sizeBytes: megabytes * mb,
            lastUsed: nil, confidence: 1
        )
    }

    func testListedKindsMayBeTicked() {
        let cases: [(path: String, category: ScanCategory)] = [
            ("/Code/shop/node_modules", .projectArtifacts),
            ("/Code/shop/.venv", .projectArtifacts),
            ("/Library/Caches/ms-playwright", .userCaches),
            ("/Library/Caches/Cypress", .userCaches),
            ("/Library/Caches/llama.cpp", .userCaches),
            ("/Library/Caches/com.apple.Safari", .browserCaches),
            ("/Library/pnpm/store/v3", .developerPackageCaches),
            ("/Library/Developer/CoreSimulator/Caches/dyld", .developerSimulatorCaches),
            ("/Library/Application Support/Adobe/Common/Peak Files/a.pek", .designerCaches),
            ("/Movies/Final Cut Pro Render Files/a.mov", .videoBuilderCaches),
        ]
        for testCase in cases {
            XCTAssertTrue(mayTick(testCase.path, testCase.category), testCase.path)
        }
    }

    func testWhatMayHoldTheUsersDataNeedsItsOwnTick() {
        let cases: [(path: String, category: ScanCategory)] = [
            ("/.npm/_npx/abc", .developerPackageCaches),
            ("/Library/Caches/pnpm/dlx/abc", .developerPackageCaches),
            ("/.m2/repository", .developerBuildArtifacts),
            ("/Library/Application Support/JetBrains/GoLand2024.1", .developerPackageCaches),
            ("/Library/Application Support/Code/User/History/a", .developerPackageCaches),
            ("/Library/Application Support/Code/User/workspaceStorage/a", .developerPackageCaches),
            ("/Library/Caches/coursier", .userCaches),
            ("/Library/Caches/pdm", .userCaches),
            ("/Library/Caches/deno", .userCaches),
            ("/Library/Caches/com.acme.notes", .userCaches),
            ("/Documents/Zoom", .productivityCaches),
            ("/Movies/Final Cut Pro Backups/a.fcpbundle", .videoBuilderCaches),
            ("/Movies/Holiday/a.mov", .videoBuilderCaches),
            ("/Library/Application Support/Google/Chrome/Default/IndexedDB", .browserCaches),
            ("/Library/Application Support/Google/Chrome/Default/Service Worker", .browserCaches),
            ("/Library/Developer/Xcode/Archives/2026-01-01/Shop.xcarchive", .developerBuildArtifacts),
            ("/Library/Developer/Xcode/DerivedData/my notes", .developerBuildArtifacts),
            ("/Library/Application Support/MobileSync/Backup/00008110-000A", .deviceBackups),
            ("/Downloads/Setup.dmg", .installerFiles),
            ("/Code/shop/dist", .projectArtifacts),
            ("/Code/shop/build", .projectArtifacts),
        ]
        for testCase in cases {
            XCTAssertFalse(mayTick(testCase.path, testCase.category), testCase.path)
        }
    }

    /// Another folder of the same name, outside the home folder's own place for it.
    func testAListedNameElsewhereIsNotEnough() {
        XCTAssertFalse(mayTick("/Backup/Library/Caches/ms-playwright", .userCaches))
        XCTAssertFalse(mayTick("/Documents/Movies/Final Cut Pro Render Files/a.mov", .videoBuilderCaches))
        XCTAssertFalse(ScanPolicy.mayTickReviewInBulk(
            URL(fileURLWithPath: "/nonexistent/else/Library/Caches/ms-playwright"), category: .userCaches, home: homeURL))
    }

    /// pnpm's whole cache counts as installed tools while its `dlx` folder holds any.
    func testPnpmsCacheHoldingToolsIsNeverABulkRow() throws {
        let home = URL(fileURLWithPath: "/private/tmp/ReviewBulkTick-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let cache = home.appending(path: "Library/Caches/pnpm")
        try FileManager.default.createDirectory(at: cache.appending(path: "dlx/abc"), withIntermediateDirectories: true)
        let aggregate = FolderRollup.buildAggregate(from: [
            finding(.developerPackageCaches, cache.path, 100),
            finding(.developerPackageCaches, home.path + "/.npm/_npx/abc", 100),
            finding(.userCaches, home.path + "/Library/Caches/ms-playwright", 100),
        ])

        let ids = CleanListing.bulkReviewIds(in: aggregate, home: home)

        XCTAssertEqual(ids, [try XCTUnwrap(aggregate.folderIdByPath[home.path + "/Library/Caches/ms-playwright"])])
    }

    func testOneOtherMemberKeepsAFolderOutAndSafeFoldersAreNotListed() {
        let caches = Self.home + "/Library/Developer/CoreSimulator"
        let aggregate = FolderRollup.buildAggregate(from: [
            finding(.developerSimulatorCaches, caches + "/Caches/a", 10),
            finding(.developerSimulatorCaches, caches + "/Devices/b", 10),
            finding(.projectArtifacts, Self.home + "/Code/shop/target", 10, risk: .safe),
        ])

        XCTAssertEqual(CleanListing.bulkReviewIds(in: aggregate, home: homeURL), [])
    }

    func testSiteDataAndOldVersionsTakeNoReviewRowEvenWhenItsKindIsListed() {
        XCTAssertEqual(CleanCategory.allCases.filter { !$0.takesReviewInBulk }, [.siteData, .oldVersions, .sizeOnly])

        let record = FolderRecord(
            id: "a", folderPath: Self.home + "/a", category: .browserCaches, bytes: 100 * mb, itemCount: 1,
            riskLevel: .review, hasPartialSize: false
        )
        let siteData = CleanListing.rows(records: [record], owners: [:], bulkReviewIds: ["a"])
        let cache = CleanListing.rows(records: [record], owners: [:], rebuildableIds: ["a"], bulkReviewIds: ["a"])

        XCTAssertEqual(siteData.map(\.group), [.siteData])
        XCTAssertEqual(siteData.map(\.mayTickInBulk), [false])
        XCTAssertEqual(cache.map(\.group), [.appCaches])
        XCTAssertEqual(cache.map(\.mayTickInBulk), [true])
        XCTAssertEqual(CleanListing.sections(rows: siteData).first?.bulkReviewRows, [])
        XCTAssertEqual(CleanListing.sections(rows: cache).first?.bulkReviewRows.map(\.id), ["a"])
        XCTAssertEqual(CleanListing.rows(records: [record], owners: [:]).map(\.mayTickInBulk), [false], "off unless listed")
    }

    func testBulkRowsCoverFoldedAndHiddenRows() {
        let sizes: [(id: String, megabytes: Int64)] = [("big1", 300), ("big2", 200), ("small1", 2), ("small2", 1)]
        let rows = sizes.map { id, megabytes in
            CleanRow(
                record: FolderRecord(
                    id: id, folderPath: Self.home + "/" + id, category: .userCaches, bytes: megabytes * mb, itemCount: 1,
                    riskLevel: .review, hasPartialSize: false
                ),
                owner: .other, group: .appCaches, mayTickInBulk: true
            )
        }

        let section = CleanListing.sections(rows: rows, maxRowsShown: 1).first

        XCTAssertEqual(section?.rows.map(\.id), ["big1"])
        XCTAssertEqual(section?.bulkReviewRows.map(\.id), ["big1", "big2", "small1", "small2"])
    }
}
