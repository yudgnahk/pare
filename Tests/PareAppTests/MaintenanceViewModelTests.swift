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
        let docker = try ConfirmedDocker()
        let runner = MaintenanceRunner(processRunner: stub, toolRegistry: docker.registry)
        let viewModel = MaintenanceViewModel(runner: runner)

        viewModel.onAppear()
        for _ in 0..<40 where stub.executables.isEmpty {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(stub.executables, [docker.path])
        // Let onAppear's detection task publish its answer.
        try await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertFalse(viewModel.visibleActions.contains(where: \.isDocker))
        XCTAssertEqual(viewModel.visibleActions.count, MaintenanceCatalog.all.filter { !$0.isDocker }.count)
    }

    func testDockerActionsShownWhileDockerIsRunning() async throws {
        let stub = RecordingProcessRunner(exitCode: 0)
        let docker = try ConfirmedDocker()
        let runner = MaintenanceRunner(processRunner: stub, toolRegistry: docker.registry)
        let viewModel = MaintenanceViewModel(runner: runner)

        viewModel.onAppear()
        for _ in 0..<40 where !viewModel.visibleActions.contains(where: \.isDocker) {
            try await Task.sleep(nanoseconds: 50_000_000)
        }

        XCTAssertEqual(viewModel.visibleActions.filter(\.isDocker).count, 3)
        XCTAssertEqual(viewModel.visibleActions.count, MaintenanceCatalog.all.count)
    }
}

/// A registry whose only confirmed tool is a copy of `/usr/bin/env` named `docker`, first on its search path.
private final class ConfirmedDocker {
    private struct Store: ConfirmedToolStoring {
        let tools: [ConfirmableTool: ConfirmedTool]
        func load() throws -> [ConfirmableTool: ConfirmedTool] { tools }
        func save(_ tools: [ConfirmableTool: ConfirmedTool]) throws {}
    }

    let root = FileManager.default.temporaryDirectory.appending(path: "pare-docker-\(UUID().uuidString)")
    let path: String
    let registry: ConfirmedToolRegistry

    init() throws {
        let bin = root.appending(path: "bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let url = bin.appending(path: "docker")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/env"), to: url)
        let vetted = try ToolVetting.vet(path: url.path, for: .docker).get()
        path = vetted.path
        let environment = ["PATH": bin.path]
        registry = ConfirmedToolRegistry(store: Store(tools: [.docker: vetted]), searchEnvironment: { environment })
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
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
