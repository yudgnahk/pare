import XCTest
import PareCore
@testable import PareApp

@MainActor
final class CleanupCoordinatorTests: XCTestCase {

    private var fixture: HermeticCleanupFixture!

    override func setUp() async throws {
        fixture = try HermeticCleanupFixture(name: "CleanupCoordinatorTests")
    }

    override func tearDown() async throws {
        fixture.remove()
    }

    private func makeFinding(path: String, sizeBytes: Int64 = 4) -> ScanFinding {
        ScanFinding(
            category: .userCaches,
            riskLevel: .safe,
            reason: "Test",
            path: path,
            sizeBytes: sizeBytes,
            lastUsed: Date(),
            confidence: 1.0
        )
    }

    /// The result card's reclaim line compares the engine's estimate with the measured free-space delta.
    func testLastReclaimCarriesTheEstimate() async throws {
        let file = try fixture.makeFile(named: "reclaim.bin")
        let coordinator = CleanupCoordinator(engine: fixture.makeEngine())

        coordinator.confirm(.selected, reportOnly: .none, findings: [makeFinding(path: file.path)])
        await waitForCleanupToFinish(coordinator)

        XCTAssertEqual(coordinator.lastReclaim?.estimatedBytes, 4)
    }

    /// The injected engine (backed by a temp store) must be the one actually used,
    /// not the default `CleanupEngine()` writing to the shared app-support store.
    func testConfirmUsesInjectedEngine() async throws {
        let file = try fixture.makeFile(named: "fixture.bin")
        let coordinator = CleanupCoordinator(engine: fixture.makeEngine())

        coordinator.confirm(.selected, reportOnly: .none, findings: [makeFinding(path: file.path)])
        await waitForCleanupToFinish(coordinator)

        XCTAssertEqual(coordinator.state, .done(bytesFreed: 4, skippedCount: 0))
        XCTAssertFalse((try? fixture.store.loadAll())?.isEmpty ?? true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        let trashed = try FileManager.default.contentsOfDirectory(atPath: fixture.trashDirectory.path)
        XCTAssertEqual(trashed.count, 1, "the item must land in the fixture's trash, not the real Trash")
    }

    /// Screens sharing one coordinator each register a handler; every one must run.
    func testEveryCompletionHandlerRunsAfterCleanup() async throws {
        let file = try fixture.makeFile(named: "shared.bin")
        let coordinator = CleanupCoordinator(engine: fixture.makeEngine())
        let first = expectation(description: "first handler")
        let second = expectation(description: "second handler")
        coordinator.addCompletionHandler { first.fulfill() }
        coordinator.addCompletionHandler { second.fulfill() }

        coordinator.confirm(.selected, reportOnly: .none, findings: [makeFinding(path: file.path)])

        await fulfillment(of: [first, second], timeout: 10)
    }

    /// A screen tells its own clean from the other screen's by these two values.
    func testEveryStartedCleanNamesItsOwnerAndCountsUp() async throws {
        let files = try ["first.bin", "second.bin"].map { try fixture.makeFile(named: $0) }
        let coordinator = CleanupCoordinator(engine: fixture.makeEngine())
        var seen: [String] = []
        // `@Published` sends before the change, so the state is read from the sent value only.
        let watch = coordinator.$state.sink { [unowned coordinator] state in
            if state == .cleaning { seen.append("\(coordinator.owner?.rawValue ?? "none") \(coordinator.cleanSerial)") }
        }
        defer { watch.cancel() }
        XCTAssertNil(coordinator.owner)
        XCTAssertEqual(coordinator.cleanSerial, 0)

        coordinator.confirm(.selected, reportOnly: .none, findings: [makeFinding(path: files[0].path)])
        coordinator.confirm(.diskReview, reportOnly: .none, findings: [makeFinding(path: files[1].path)])
        XCTAssertEqual(coordinator.cleanSerial, 1, "A refused clean is not counted")
        XCTAssertEqual(coordinator.owner, .selected)
        await waitForCleanupToFinish(coordinator)

        coordinator.confirm(.diskReview, reportOnly: .none, findings: [makeFinding(path: files[1].path)])
        await waitForCleanupToFinish(coordinator)

        XCTAssertEqual(seen, ["selected 1", "diskReview 2"], "The owner is known when the clean shows")
        XCTAssertEqual(coordinator.owner, .diskReview, "It stays with the result")
        coordinator.dismissResult()
        XCTAssertEqual(coordinator.cleanSerial, 2)
    }

    func testARefusedCleanChangesNeitherOwnerNorCount() {
        let coordinator = CleanupCoordinator(engine: fixture.makeEngine())
        coordinator.busyCheck = { "Uninstalling 1 of 2" }

        coordinator.confirm(.selected, reportOnly: .none, findings: [makeFinding(path: fixture.cacheDirectory.appending(path: "none.bin").path)])

        XCTAssertNil(coordinator.owner)
        XCTAssertEqual(coordinator.cleanSerial, 0)
        XCTAssertEqual(coordinator.state, .idle)
    }
}
