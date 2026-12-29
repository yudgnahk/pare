import XCTest
import PareCore
@testable import PareApp

/// What used to be a dialog still needs two answers: one that opens the question and one that runs, both refused while a task runs.
@MainActor
final class InlineConfirmTests: XCTestCase {
    private static let label = "Uninstalling 2 of 5"
    private static let waiting = "Waiting for “Uninstalling 2 of 5”."

    // MARK: - Focus

    /// Without Keyboard Navigation, asking for the focus would give it to a text field.
    func testTheSafeAnswerAsksForTheKeyboardFocusOnlyWithKeyboardNavigation() {
        var asks = 0

        SafeAnswerFocus.take(window: nil, hasKeyboardNavigation: false) { asks += 1 }
        XCTAssertEqual(asks, 0)
        SafeAnswerFocus.take(window: nil, hasKeyboardNavigation: true) { asks += 1 }
        XCTAssertEqual(asks, 1)
    }

    // MARK: - Maintenance

    private func maintenance() -> (MaintenanceViewModel, CountingRunner) {
        let runner = CountingRunner()
        return (MaintenanceViewModel(runner: MaintenanceRunner(processRunner: runner), leftBehind: LeftBehindKit.quiet()), runner)
    }

    private var actionsThatAsk: [MaintenanceAction] { MaintenanceCatalog.all.filter { $0.confirmation != nil } }

    func testAConfirmWithoutAnOpenQuestionRunsNothing() async throws {
        let (model, runner) = maintenance()
        XCTAssertEqual(actionsThatAsk.count, 3)

        for action in actionsThatAsk {
            model.confirm(action)
            XCTAssertEqual(model.state(for: action), .idle, action.id)
        }

        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(runner.starts, 0)
    }

    func testOneQuestionIsOpenAtATimeAndOnlyItsOwnConfirmCounts() async throws {
        let (model, runner) = maintenance()
        model.requestRun(MaintenanceCatalog.restartFinder)
        model.requestRun(MaintenanceCatalog.restartUniversalClipboard)
        XCTAssertEqual(model.pendingConfirmation, MaintenanceCatalog.restartUniversalClipboard)

        model.confirm(MaintenanceCatalog.restartFinder)

        XCTAssertEqual(model.pendingConfirmation, MaintenanceCatalog.restartUniversalClipboard, "The open question stays")
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(runner.starts, 0)
    }

    func testATaskThatStartsUnderTheQuestionStopsTheConfirm() async throws {
        let (model, runner) = maintenance()
        model.requestRun(MaintenanceCatalog.restartFinder)
        XCTAssertEqual(model.pendingConfirmation, MaintenanceCatalog.restartFinder)
        model.busyCheck = { Self.label }

        model.confirm(MaintenanceCatalog.restartFinder)

        XCTAssertNil(model.pendingConfirmation)
        XCTAssertEqual(model.state(for: MaintenanceCatalog.restartFinder), .nothingDone(Self.waiting))
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(runner.starts, 0)
    }

    func testTheQuestionSaysWhatTheDialogSaid() {
        let (model, _) = maintenance()
        XCTAssertEqual(model.confirmationLines(for: MaintenanceCatalog.dockerPrune), [
            "Deletes stopped containers, unused networks, dangling images and build cache for good. Volumes stay.",
            "Runs `docker system prune -f`.",
        ])

        model.applySnapshot(docker: LocalDockerEndpoint(context: "desktop-linux", host: "unix:///var/run/docker.sock"))
        XCTAssertEqual(
            model.confirmationLines(for: MaintenanceCatalog.dockerPrune).last,
            "Runs `docker system prune -f` on Docker context `desktop-linux`."
        )
        XCTAssertEqual(model.confirmationLines(for: MaintenanceCatalog.restartFinder), ["Stops any copy in progress."])
        XCTAssertEqual(model.confirmationLines(for: MaintenanceCatalog.resetQuickLook), [], "Runs at once, so it asks nothing")
    }

    // MARK: - Clear History

    private func history() throws -> (HistoryViewModel, CleanupTransactionStore) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pare-confirm-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let store = CleanupTransactionStore(directory: folder)
        try store.save(CleanupTransaction(
            timestamp: Date(), profileName: "test", isDryRun: false,
            items: [CleanupItem(originalPath: "/fake/x.bin", trashedPath: nil, sizeBytes: 1024, reason: "Test", riskLevel: .safe)]
        ))
        return (HistoryViewModel(store: store), store)
    }

    func testClearingNeedsTheQuestionFirst() throws {
        let (model, store) = try history()

        model.confirmClear()
        XCTAssertEqual(try store.loadAll().count, 1, "No question was open")

        model.requestClear()
        XCTAssertTrue(model.isConfirmingClear)
        XCTAssertEqual(try store.loadAll().count, 1, "The first click only asks")

        model.cancelClear()
        model.confirmClear()
        XCTAssertFalse(model.isConfirmingClear)
        XCTAssertEqual(try store.loadAll().count, 1, "A cancelled question can't be confirmed")

        model.requestClear()
        model.confirmClear()
        XCTAssertFalse(model.isConfirmingClear)
        XCTAssertTrue(try store.loadAll().isEmpty)
        XCTAssertTrue(model.transactions.isEmpty)
    }

    func testClearingWaitsForATask() throws {
        let (model, store) = try history()
        model.busyCheck = { Self.label }

        model.requestClear()
        XCTAssertFalse(model.isConfirmingClear, "No question while nothing may run")
        XCTAssertEqual(model.errorMessage, Self.waiting)

        // The task starts while the question is open.
        model.busyCheck = { nil }
        model.errorMessage = nil
        model.requestClear()
        model.busyCheck = { Self.label }
        model.confirmClear()

        XCTAssertFalse(model.isConfirmingClear)
        XCTAssertEqual(model.errorMessage, Self.waiting)
        XCTAssertEqual(try store.loadAll().count, 1)
        XCTAssertEqual(model.transactions.count, 1)
    }

    func testAnEmptyListAsksNothing() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pare-confirm-\(UUID().uuidString)")
        let model = HistoryViewModel(store: CleanupTransactionStore(directory: folder))

        model.requestClear()

        XCTAssertFalse(model.isConfirmingClear)
        XCTAssertNil(model.errorMessage)
    }
}

/// Counts starts and never spawns anything.
private final class CountingRunner: ProcessRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var starts: Int { lock.withLock { count } }

    func run(executablePath: String, arguments: [String], environment: [String: String]?) async throws -> ProcessResult {
        lock.withLock { count += 1 }
        return ProcessResult(standardOutput: "", standardError: "", exitCode: 0)
    }

    func streamLines(
        executablePath: String, arguments: [String], environment: [String: String]?
    ) -> AsyncThrowingStream<ProcessOutputLine, Error> {
        lock.withLock { count += 1 }
        return AsyncThrowingStream { $0.finish() }
    }
}
