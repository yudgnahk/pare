import XCTest
@testable import PareCore

/// The Docker inventory only reads, and degrades to a clear state when docker or its daemon is missing.
final class DockerStorageInventoryTests: XCTestCase {

    private final class FakeDocker: DockerCommandRunning, @unchecked Sendable {
        let confirmed: Bool
        let outputs: [[String]: String]
        private let lock = NSLock()
        private var calls: [[String]] = []

        init(confirmed: Bool = true, outputs: [[String]: String] = [:]) {
            self.confirmed = confirmed
            self.outputs = outputs
        }

        var recorded: [[String]] { lock.withLock { calls } }

        func isConfirmed() async -> Bool { confirmed }

        func output(_ arguments: [String]) async -> String? {
            lock.withLock { calls.append(arguments) }
            return outputs[arguments]
        }
    }

    private var home: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appending(path: "pare_dockerinv_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    private static let summary = """
    {"Active":"3","Reclaimable":"1.2GB (40%)","Size":"3GB","TotalCount":"5","Type":"Images"}
    {"Active":"1","Reclaimable":"0B","Size":"12kB","TotalCount":"2","Type":"Containers"}
    {"Active":"1","Reclaimable":"512MB (4%)","Size":"13.1GB","TotalCount":"3","Type":"Local Volumes"}
    not json at all
    {"Active":"0","Reclaimable":"2.9GB","Size":"2.9GB","TotalCount":"40","Type":"Build Cache"}
    """

    private static let anonymous = String(repeating: "ab", count: 32)

    private static let verbose = """
    {"BuildCache":[],"Containers":[],"Images":[],"Volumes":[\
    {"Driver":"local","Labels":"com.docker.compose.project=shop,com.docker.compose.volume=pgdata","Links":"1","Name":"shop_pgdata","Size":"12.6GB"},\
    {"Driver":"local","Labels":"","Links":"0","Name":"\(anonymous)","Size":"512MB"},\
    {"Driver":"local","Labels":"","Links":"0","Name":"misc","Size":"N/A"}]}
    """

    private static let containers = """
    {"Names":"shop-db-1","Mounts":"shop_pgdata","Labels":"com.docker.compose.project=shop","State":"running"}
    {"Names":"old-job","Mounts":"\(anonymous.prefix(12))…","Labels":"","State":"exited"}
    """

    private var readyDocker: FakeDocker {
        FakeDocker(outputs: [
            DockerStorageInventory.commands[0]: "29.1.0",
            DockerStorageInventory.commands[1]: Self.summary,
            DockerStorageInventory.commands[2]: Self.verbose,
            DockerStorageInventory.commands[3]: Self.containers,
        ])
    }

    func testReadyReportHasTotalsAndVolumeOwnership() async throws {
        let report = await DockerStorageInventory(runner: readyDocker, homeDirectory: home).report()

        XCTAssertEqual(report.state, .ready)
        XCTAssertEqual(report.categories.map(\.type), ["Images", "Containers", "Local Volumes", "Build Cache"])
        XCTAssertEqual(report.managedBytes, 3_000_000_000 + 12_000 + 13_100_000_000 + 2_900_000_000)
        XCTAssertEqual(report.reclaimableBytes, 1_200_000_000 + 512_000_000 + 2_900_000_000)
        XCTAssertEqual(report.volumes.map(\.name), ["shop_pgdata", Self.anonymous, "misc"])
        let pg = report.volumes[0]
        XCTAssertEqual(pg.sizeBytes, 12_600_000_000)
        XCTAssertEqual(pg.composeProject, "shop")
        XCTAssertEqual(pg.attachedContainers, ["shop-db-1"])
        XCTAssertEqual(pg.purpose, "PostgreSQL data")
        XCTAssertEqual(report.volumes[1].attachedContainers, ["old-job"], "a shortened mount name still matches")
        XCTAssertEqual(report.volumes[1].purpose, "Anonymous volume")
        XCTAssertNil(report.volumes[2].sizeBytes)
        XCTAssertEqual(report.volumes[2].purpose, "Unknown")
    }

    func testUnconfirmedDockerRunsNothing() async {
        let docker = FakeDocker(confirmed: false)

        let report = await DockerStorageInventory(runner: docker, homeDirectory: home).report()

        XCTAssertEqual(report.state, .unavailable)
        XCTAssertEqual(docker.recorded, [])
    }

    func testStoppedDaemonStopsAfterVersion() async {
        let docker = FakeDocker()

        let report = await DockerStorageInventory(runner: docker, homeDirectory: home).report()

        XCTAssertEqual(report.state, .daemonStopped)
        XCTAssertEqual(docker.recorded, [DockerStorageInventory.commands[0]])
        XCTAssertNil(report.managedBytes)
    }

    func testTimedOutSectionsLeaveTheRestReadable() async {
        let docker = FakeDocker(outputs: [
            DockerStorageInventory.commands[0]: "29.1.0",
            DockerStorageInventory.commands[1]: Self.summary,
        ])

        let report = await DockerStorageInventory(runner: docker, homeDirectory: home).report()

        XCTAssertEqual(report.state, .ready)
        XCTAssertEqual(report.categories.count, 4)
        XCTAssertEqual(report.volumes, [])
    }

    func testRawDiskIsMeasuredByAllocation() async throws {
        let raw = home.appending(path: DockerStorageInventory.rawDiskRelativePath)
        try FileManager.default.createDirectory(at: raw.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 1, count: 1_000_000).write(to: raw)

        let report = await DockerStorageInventory(runner: FakeDocker(confirmed: false), homeDirectory: home).report()

        XCTAssertGreaterThanOrEqual(report.rawAllocatedBytes ?? 0, 1_000_000)
    }

    func testNoCommandChangesDockerState() {
        let forbidden = ["prune", "rm", "rmi", "kill", "stop", "start", "restart", "run", "create", "pull", "--volumes", "-f", "--force"]
        for command in DockerStorageInventory.commands {
            XCTAssertFalse(command.contains { forbidden.contains($0) }, command.joined(separator: " "))
        }
    }

    func testNoCommandListsPlugins() {
        XCTAssertFalse(DockerStorageInventory.commands.contains { $0.first == "info" }, "docker info executes every plugin")
    }

    func testRemoteContextIsNeverQueried() async throws {
        let fixture = try ConfirmedDockerFixture()
        let bounded = StubBoundedRunner.context("prod", host: "ssh://root@example.com")
        let runner = ConfirmedDockerCommandRunner(registry: fixture.registry, boundedRunner: bounded)

        let report = await DockerStorageInventory(runner: runner, homeDirectory: home).report()

        XCTAssertEqual(report.state, .daemonStopped)
        XCTAssertEqual(bounded.calls.map(\.arguments), [MaintenanceRunner.dockerContextArguments])
    }

    func testCommandsArePinnedToTheLocalSocket() async throws {
        let fixture = try ConfirmedDockerFixture()
        let bounded = StubBoundedRunner.context()
        let runner = ConfirmedDockerCommandRunner(registry: fixture.registry, boundedRunner: bounded)

        let version = await runner.output(MaintenanceRunner.dockerVersionArguments)

        XCTAssertEqual(version, "29.1.0")
        let call = try XCTUnwrap(bounded.calls.last)
        XCTAssertEqual(call.executable, fixture.docker)
        XCTAssertEqual(call.environment["DOCKER_HOST"], "unix:///Users/u/.docker/run/docker.sock")
        XCTAssertEqual(call.environment["DOCKER_BUILDKIT"], "0")
    }

    func testSizeParser() {
        XCTAssertEqual(DockerSizeParser.bytes("12.6GB"), 12_600_000_000)
        XCTAssertEqual(DockerSizeParser.bytes("512kB"), 512_000)
        XCTAssertEqual(DockerSizeParser.bytes("0B"), 0)
        XCTAssertEqual(DockerSizeParser.bytes("1.2GB (45%)"), 1_200_000_000)
        XCTAssertEqual(DockerSizeParser.bytes("2GiB"), 2_147_483_648)
        XCTAssertNil(DockerSizeParser.bytes("N/A"))
        XCTAssertNil(DockerSizeParser.bytes(""))
        XCTAssertNil(DockerSizeParser.bytes("12XB"))
    }

    func testLabelsAcceptTextOrObject() {
        XCTAssertEqual(DockerStorageInventory.labels("a=1,b=x=y,bad"), ["a": "1", "b": "x=y"])
        XCTAssertEqual(DockerStorageInventory.labels(["a": "1"]), ["a": "1"])
        XCTAssertEqual(DockerStorageInventory.labels(nil), [:])
    }
}
