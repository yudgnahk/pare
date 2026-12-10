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

    func testDockerActionsHiddenWhileDockerIsNotRunning() async throws {
        let stub = RecordingProcessRunner(exitCode: 1)
        let runner = MaintenanceRunner(processRunner: stub)
        let viewModel = MaintenanceViewModel(runner: runner)

        viewModel.onAppear()
        if runner.dockerExecutable != nil {
            for _ in 0..<40 where stub.executables.isEmpty {
                try await Task.sleep(nanoseconds: 50_000_000)
            }
            XCTAssertFalse(stub.executables.isEmpty)
        }
        // Let onAppear's detection task publish its answer.
        try await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertFalse(viewModel.visibleActions.contains(where: \.isDocker))
        XCTAssertEqual(viewModel.visibleActions.count, MaintenanceCatalog.all.filter { !$0.isDocker }.count)
    }

    func testDockerActionsShownWhileDockerIsRunning() async throws {
        let stub = RecordingProcessRunner(exitCode: 0)
        let runner = MaintenanceRunner(processRunner: stub)
        try XCTSkipIf(runner.dockerExecutable == nil, "No docker binary on this machine, so detection never asks the runner")
        let viewModel = MaintenanceViewModel(runner: runner)

        viewModel.onAppear()
        for _ in 0..<40 where !viewModel.visibleActions.contains(where: \.isDocker) {
            try await Task.sleep(nanoseconds: 50_000_000)
        }

        XCTAssertEqual(viewModel.visibleActions.filter(\.isDocker).count, 3)
        XCTAssertEqual(viewModel.visibleActions.count, MaintenanceCatalog.all.count)
    }
}

/// Records executables and returns `exitCode` without spawning anything.
private final class RecordingProcessRunner: ProcessRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []
    private let exitCode: Int32

    init(exitCode: Int32 = 0) {
        self.exitCode = exitCode
    }

    var executables: [String] { lock.withLock { recorded } }

    func run(executablePath: String, arguments: [String], environment: [String: String]?) async throws -> ProcessResult {
        lock.withLock { recorded.append(executablePath) }
        return ProcessResult(standardOutput: "", standardError: "", exitCode: exitCode)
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
