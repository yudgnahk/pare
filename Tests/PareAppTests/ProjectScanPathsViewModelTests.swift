import XCTest
import PareCore
@testable import PareApp

@MainActor
final class ProjectScanPathsViewModelTests: XCTestCase {
    private let suite = "pare-tests-\(UUID().uuidString)"

    override func tearDown() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func makeStore() throws -> ProjectScanPathStore {
        ProjectScanPathStore(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
    }

    func testAddAndRemoveAreSavedAndShown() throws {
        let store = try makeStore()
        let model = ProjectScanPathsViewModel(store: store)

        model.add("/tmp/tidepool")
        model.add("/tmp/lumen")
        model.add("/tmp/tidepool")
        XCTAssertEqual(model.paths, ["/tmp/tidepool", "/tmp/lumen"])

        model.removePath("/tmp/tidepool")
        XCTAssertEqual(model.paths, ["/tmp/lumen"])
        XCTAssertEqual(store.paths, ["/tmp/lumen"])
    }

    func testANewPageReadsTheSavedFolders() throws {
        let store = try makeStore()
        store.add("/tmp/tidepool")

        XCTAssertEqual(ProjectScanPathsViewModel(store: store).paths, ["/tmp/tidepool"])
    }
}
