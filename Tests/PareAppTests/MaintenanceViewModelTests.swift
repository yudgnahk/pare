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

        viewModel.requestRun(MaintenanceCatalog.dockerPrune)
        viewModel.cancelPending()
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertNil(viewModel.pendingConfirmation)
        XCTAssertEqual(viewModel.state(for: MaintenanceCatalog.dockerPrune), .idle)
        XCTAssertTrue(stub.executables.isEmpty)
    }

    func testConfirmStartsTheRun() {
        let viewModel = MaintenanceViewModel(runner: MaintenanceRunner(processRunner: RecordingProcessRunner()))

        viewModel.requestRun(MaintenanceCatalog.dockerPrune)
        viewModel.confirm(MaintenanceCatalog.dockerPrune)

        XCTAssertNil(viewModel.pendingConfirmation)
        XCTAssertNotEqual(viewModel.state(for: MaintenanceCatalog.dockerPrune), .idle)
    }

    func testNothingRunsWhileATaskIsInProgress() async throws {
        let stub = RecordingProcessRunner()
        let viewModel = MaintenanceViewModel(runner: MaintenanceRunner(processRunner: stub))
        let waiting = MaintenanceViewModel.ActionState.nothingDone("Waiting for “Uninstalling 2 of 5”.")
        viewModel.busyCheck = { "Uninstalling 2 of 5" }

        viewModel.requestRun(MaintenanceCatalog.dockerPrune)
        XCTAssertNil(viewModel.pendingConfirmation, "No question while nothing may run")
        XCTAssertEqual(viewModel.state(for: MaintenanceCatalog.dockerPrune), waiting)

        // The task starts while the question is open.
        viewModel.busyCheck = { nil }
        viewModel.requestRun(MaintenanceCatalog.restartFinder)
        viewModel.busyCheck = { "Uninstalling 2 of 5" }
        viewModel.confirm(MaintenanceCatalog.restartFinder)
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertEqual(viewModel.state(for: MaintenanceCatalog.restartFinder), waiting)
        XCTAssertTrue(stub.executables.isEmpty)
    }

    func testRestartFinderAsksFirst() async throws {
        let stub = RecordingProcessRunner()
        let viewModel = MaintenanceViewModel(runner: MaintenanceRunner(processRunner: stub))

        viewModel.requestRun(MaintenanceCatalog.restartFinder)
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertEqual(viewModel.pendingConfirmation, MaintenanceCatalog.restartFinder)
        XCTAssertEqual(viewModel.confirmationLines(for: MaintenanceCatalog.restartFinder), ["Stops any copy in progress."])
        XCTAssertTrue(stub.executables.isEmpty)

        viewModel.confirm(MaintenanceCatalog.restartFinder)
        for _ in 0..<40 where stub.executables.isEmpty {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(stub.executables, ["/usr/bin/killall"])
    }

    func testBothHeadingsStayWithoutDocker() {
        let viewModel = MaintenanceViewModel(runner: MaintenanceRunner(processRunner: RecordingProcessRunner()))
        XCTAssertEqual(viewModel.visibleSections.map(\.title), ["Fix glitches", "Free up space"])
        XCTAssertEqual(viewModel.visibleSections.last?.actions, [MaintenanceCatalog.vacuumDatabases])
    }

    func testStoppedKeepsItsReason() {
        let state = MaintenanceViewModel.ActionState(outcome: .stopped("macOS starts it later."))
        XCTAssertEqual(state, .stopped("macOS starts it later."))
        XCTAssertEqual(state.reason, "macOS starts it later.")
        XCTAssertFalse(state.isRunning)
    }

    func testVoiceOverHearsTheEndWithItsReason() {
        typealias State = MaintenanceViewModel.ActionState
        XCTAssertEqual(State.success.announcement(for: "Restart Finder"), "Restart Finder: Done.")
        XCTAssertEqual(
            State.partlyDone("Mail is open.").announcement(for: "Vacuum"), "Vacuum: Partly done. Mail is open."
        )
        XCTAssertEqual(
            State.failed("Stopped before it finished.").announcement(for: "Vacuum"), "Vacuum: Failed. Stopped before it finished."
        )
        XCTAssertNil(State.running.announcement(for: "Vacuum"))
        XCTAssertNil(State.idle.announcement(for: "Vacuum"))
    }

    func testRunThatFoundNothingEndsAsNothingDone() async throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "pare-maintenance-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let stub = RecordingProcessRunner()
        let viewModel = MaintenanceViewModel(runner: MaintenanceRunner(processRunner: stub, homeDirectory: home))
        var spoken: [String] = []
        viewModel.announce = { spoken.append($0) }

        viewModel.requestRun(MaintenanceCatalog.vacuumDatabases)
        XCTAssertNil(viewModel.pendingConfirmation)
        XCTAssertEqual(spoken, [], "only the end is said")
        for _ in 0..<40 where viewModel.state(for: MaintenanceCatalog.vacuumDatabases).isRunning {
            try await Task.sleep(nanoseconds: 50_000_000)
        }

        XCTAssertEqual(viewModel.state(for: MaintenanceCatalog.vacuumDatabases), .nothingDone("No databases found."))
        XCTAssertEqual(spoken, ["\(MaintenanceCatalog.vacuumDatabases.title): Nothing done. No databases found."])
        XCTAssertTrue(stub.executables.isEmpty)
    }

    func testDockerActionsHiddenWhileDockerIsNotRunning() async throws {
        let stub = RecordingProcessRunner()
        let probe = ContextProbe(host: "unix:///Users/u/.docker/run/docker.sock", daemonUp: false)
        let docker = try ConfirmedDocker()
        let viewModel = MaintenanceViewModel(
            runner: MaintenanceRunner(processRunner: stub, toolRegistry: docker.registry, boundedRunner: probe),
            leftBehind: LeftBehindKit.quiet()
        )

        viewModel.onAppear()
        for _ in 0..<40 where probe.commands.count < 2 {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(probe.commands, ["context", "version"])
        // Let onAppear's detection task publish its answer.
        try await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertTrue(stub.executables.isEmpty)
        XCTAssertFalse(viewModel.visibleActions.contains(where: \.isDocker))
        XCTAssertEqual(viewModel.visibleActions.count, MaintenanceCatalog.all.filter { !$0.isDocker }.count)
    }

    func testDockerActionsHiddenOnRemoteContext() async throws {
        let probe = ContextProbe(host: "ssh://me@prod", daemonUp: true)
        let docker = try ConfirmedDocker()
        let viewModel = MaintenanceViewModel(
            runner: MaintenanceRunner(processRunner: RecordingProcessRunner(), toolRegistry: docker.registry, boundedRunner: probe),
            leftBehind: LeftBehindKit.quiet()
        )

        viewModel.onAppear()
        for _ in 0..<40 where probe.commands.isEmpty {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertEqual(probe.commands, ["context"])
        XCTAssertFalse(viewModel.visibleActions.contains(where: \.isDocker))
    }

    func testDockerActionsShownOnLocalContextAndConfirmationNamesIt() async throws {
        let stub = RecordingProcessRunner()
        let probe = ContextProbe(host: "unix:///Users/u/.docker/run/docker.sock", daemonUp: true)
        let docker = try ConfirmedDocker()
        let viewModel = MaintenanceViewModel(
            runner: MaintenanceRunner(processRunner: stub, toolRegistry: docker.registry, boundedRunner: probe),
            leftBehind: LeftBehindKit.quiet()
        )

        viewModel.onAppear()
        for _ in 0..<40 where !viewModel.visibleActions.contains(where: \.isDocker) {
            try await Task.sleep(nanoseconds: 50_000_000)
        }

        XCTAssertEqual(viewModel.visibleActions.filter(\.isDocker).count, 1)
        XCTAssertEqual(viewModel.visibleActions.count, MaintenanceCatalog.all.count)
        XCTAssertTrue(viewModel.confirmationLines(for: MaintenanceCatalog.dockerPrune).joined().contains("desktop-linux"))
        XCTAssertFalse(viewModel.confirmationLines(for: MaintenanceCatalog.restartFinder).joined().contains("desktop-linux"))

        viewModel.requestRun(MaintenanceCatalog.dockerPrune)
        viewModel.confirm(MaintenanceCatalog.dockerPrune)
        for _ in 0..<40 where stub.executables.isEmpty {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(stub.executables, [docker.path])
    }
}

/// Answers `docker context inspect` with `desktop-linux <host>` and `docker version` per `daemonUp`.
private final class ContextProbe: BoundedCommandRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []
    private let host: String
    private let daemonUp: Bool

    init(host: String, daemonUp: Bool) {
        self.host = host
        self.daemonUp = daemonUp
    }

    var commands: [String] { lock.withLock { recorded } }

    func run(executable: URL, arguments: [String], exactEnvironment: [String: String]) async -> (exitCode: Int32, stdout: Data)? {
        let command = arguments.first ?? ""
        lock.withLock { recorded.append(command) }
        if command == "context" { return (0, Data("desktop-linux \(host)\n".utf8)) }
        return (daemonUp ? 0 : 1, Data((daemonUp ? "29.1.0\n" : "").utf8))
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
