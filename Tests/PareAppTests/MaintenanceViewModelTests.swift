import XCTest
import PareCore
@testable import PareApp

@MainActor
final class MaintenanceViewModelTests: XCTestCase {

    func testDockerRequestWaitsForConfirmation() async throws {
        let stub = RecordingProcessRunner()
        let viewModel = MaintenanceViewModel(runner: MaintenanceRunner(processRunner: stub))

        viewModel.requestRun(MaintenanceCatalog.dockerPrune)
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertEqual(viewModel.pendingConfirmation, MaintenanceCatalog.dockerPrune)
        XCTAssertEqual(viewModel.state(for: MaintenanceCatalog.dockerPrune), .idle)
        XCTAssertTrue(stub.executables.isEmpty)
    }

    func testCancelClearsPendingWithoutRunning() async throws {
        let stub = RecordingProcessRunner()
        let viewModel = MaintenanceViewModel(runner: MaintenanceRunner(processRunner: stub))

        viewModel.requestRun(MaintenanceCatalog.dockerBuilderPrune7d)
        viewModel.cancelPending()
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertNil(viewModel.pendingConfirmation)
        XCTAssertEqual(viewModel.state(for: MaintenanceCatalog.dockerBuilderPrune7d), .idle)
        XCTAssertTrue(stub.executables.isEmpty)
    }

    func testConfirmPendingStartsTheRun() {
        let viewModel = MaintenanceViewModel(runner: MaintenanceRunner(processRunner: RecordingProcessRunner()))

        viewModel.requestRun(MaintenanceCatalog.dockerPrune)
        viewModel.confirmPending()

        XCTAssertNil(viewModel.pendingConfirmation)
        XCTAssertNotEqual(viewModel.state(for: MaintenanceCatalog.dockerPrune), .idle)
    }

    func testNonDockerRequestRunsWithoutConfirmation() async throws {
        let stub = RecordingProcessRunner()
        let viewModel = MaintenanceViewModel(runner: MaintenanceRunner(processRunner: stub))

        viewModel.requestRun(MaintenanceCatalog.flushDNS)

        XCTAssertNil(viewModel.pendingConfirmation)
        for _ in 0..<40 where stub.executables.isEmpty {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(stub.executables, ["/usr/bin/dscacheutil"])
    }

    func testDockerActionsHiddenWhileDockerIsNotRunning() {
        let viewModel = MaintenanceViewModel(runner: MaintenanceRunner(processRunner: RecordingProcessRunner()))

        XCTAssertFalse(viewModel.visibleActions.contains(where: \.isDocker))
        XCTAssertEqual(viewModel.visibleActions.count, MaintenanceCatalog.all.filter { !$0.isDocker }.count)
    }
}

/// Records executables and returns success without spawning anything.
private final class RecordingProcessRunner: ProcessRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []

    var executables: [String] { lock.withLock { recorded } }

    func run(executablePath: String, arguments: [String], environment: [String: String]?) async throws -> ProcessResult {
        lock.withLock { recorded.append(executablePath) }
        return ProcessResult(standardOutput: "", standardError: "", exitCode: 0)
    }

    func streamLines(
        executablePath: String,
        arguments: [String],
        environment: [String: String]?
    ) -> AsyncThrowingStream<ProcessOutputLine, Error> {
        lock.withLock { recorded.append(executablePath) }
        return AsyncThrowingStream { $0.finish() }
    }
}
