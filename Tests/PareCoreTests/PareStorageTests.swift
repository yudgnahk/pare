import XCTest
@testable import PareCore

/// Undo records and exclusions live here: a path that moves loses them.
final class PareStorageTests: XCTestCase {

    private let home = FileManager.default.homeDirectoryForCurrentUser.path

    func testUsesTheFolderMacOSNames() {
        let named = URL(fileURLWithPath: "/Volumes/Named/Application Support")

        for fallback in [PareStorage.Fallback.home, .temporary] {
            XCTAssertEqual(
                PareStorage.directory(fallback: fallback, applicationSupport: named).path,
                "/Volumes/Named/Application Support/Pare"
            )
        }
    }

    func testFallbacksKeepRecordsAtHomeAndCachesInTheTemporaryFolder() {
        XCTAssertEqual(
            PareStorage.directory(fallback: .home, applicationSupport: nil).path,
            home + "/Library/Application Support/Pare"
        )
        XCTAssertEqual(
            PareStorage.directory(fallback: .temporary, applicationSupport: nil).path,
            FileManager.default.temporaryDirectory.appendingPathComponent("Pare").path
        )
    }

    func testDefaultLocationsStayWhereEarlierVersionsWroteThem() throws {
        let support = try XCTUnwrap(
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        ).path

        XCTAssertEqual(GrowthSnapshotStore.defaultDirectory.path, support + "/Pare/growth")
        XCTAssertEqual(ScanMetadataCache.defaultURL().path, support + "/Pare/scan-cache.json")
        XCTAssertEqual(CaskLeaveHomebrew.stagingFolder.path, home + "/Library/Application Support/Pare/leaving")
    }
}
