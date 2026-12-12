import XCTest
@testable import PareCore

/// Rebuilding the Launch Services database drops VPN tunnels and forces a reindex, so Pare never offers it.
final class MaintenanceCatalogSafetyTests: XCTestCase {

    func testCatalogExcludesLaunchServicesRebuild() {
        for action in MaintenanceCatalog.all {
            XCTAssertNotEqual(action.id, "rebuild-launch-services")
            XCTAssertFalse(action.title.localizedCaseInsensitiveContains("launch services"), action.title)
            XCTAssertFalse(action.description.localizedCaseInsensitiveContains("launch services"), action.id)
        }
    }

    /// Every catalog action runs through a stub, so nothing real executes; none may reach `lsregister`.
    func testNoCatalogActionInvokesLsregister() async {
        let stub = StubProcessRunner(lines: [.stdout("ok")])
        let runner = MaintenanceRunner(processRunner: stub)

        for action in MaintenanceCatalog.all {
            do {
                for try await _ in runner.run(action: action) {}
            } catch {
                // Missing tools (e.g. docker) are fine; only the invoked executables matter.
            }
        }

        XCTAssertFalse(stub.invocations.isEmpty, "precondition: actions reached the stub")
        for invocation in stub.invocations {
            XCTAssertFalse(invocation.executablePath.hasSuffix("/lsregister"), invocation.executablePath)
        }
    }

    func testRemovedActionIdIsRejected() async {
        let removed = MaintenanceAction(
            id: "rebuild-launch-services",
            title: "Rebuild Launch Services",
            description: "",
            systemImage: "arrow.clockwise.circle",
            estimatedSeconds: 15
        )
        let stub = StubProcessRunner()

        do {
            for try await _ in MaintenanceRunner(processRunner: stub).run(action: removed) {}
            XCTFail("a removed action must not run")
        } catch {
            guard case MaintenanceError.unknownAction = error else {
                return XCTFail("expected unknownAction, got \(error)")
            }
        }
        XCTAssertTrue(stub.invocations.isEmpty)
    }

    func testOnlyDockerActionsRequireConfirmation() {
        let docker = MaintenanceCatalog.all.filter(\.isDocker)
        XCTAssertEqual(docker.map(\.id).sorted(), ["docker-builder-prune-1d", "docker-builder-prune-7d", "docker-prune"])
        for action in MaintenanceCatalog.all {
            if action.isDocker {
                XCTAssertNotNil(action.confirmationCommand, action.id)
            } else {
                XCTAssertNil(action.confirmationCommand, action.id)
            }
        }
    }

    /// The confirmation must show exactly the command the runner executes.
    func testDockerConfirmationMatchesExecutedCommand() async throws {
        let stub = StubProcessRunner(lines: [.stdout("ok")])
        let fixture = try ConfirmedDockerFixture()
        let runner = MaintenanceRunner(processRunner: stub, toolRegistry: fixture.registry)
        let docker = fixture.docker

        for action in MaintenanceCatalog.all where action.isDocker {
            let before = stub.invocations.count
            for try await _ in runner.run(action: action) {}
            let invocation = try XCTUnwrap(stub.invocations.dropFirst(before).first, action.id)
            XCTAssertEqual(invocation.executablePath, docker)
            XCTAssertEqual(
                action.confirmationCommand,
                (["docker"] + invocation.arguments).joined(separator: " "),
                action.id
            )
        }
    }

    /// docker on PATH is user-writable while Pare holds Full Disk Access, so only a confirmed copy may run.
    func testUnconfirmedDockerIsNeverLaunched() async throws {
        let stub = StubProcessRunner(lines: [.stdout("ok")])
        let runner = MaintenanceRunner(
            processRunner: stub,
            toolRegistry: ConfirmedToolRegistry(store: InMemoryConfirmedToolStore())
        )

        let running = await runner.isDockerRunning()
        XCTAssertFalse(running)
        for action in MaintenanceCatalog.all where action.isDocker {
            do {
                for try await _ in runner.run(action: action) {}
                XCTFail("Expected toolNotConfirmed for \(action.id)")
            } catch MaintenanceError.toolNotConfirmed(let name) {
                XCTAssertEqual(name, "docker")
            }
        }
        XCTAssertEqual(stub.invocations, [])
    }

    func testChangedDockerIsRefused() async throws {
        let stub = StubProcessRunner(lines: [.stdout("ok")])
        let fixture = try ConfirmedDockerFixture()
        try Data("#!/bin/sh\n".utf8).write(to: URL(fileURLWithPath: fixture.docker))
        let runner = MaintenanceRunner(processRunner: stub, toolRegistry: fixture.registry)

        let running = await runner.isDockerRunning()
        XCTAssertFalse(running)
        XCTAssertEqual(stub.invocations, [])
    }

    func testConfirmedDockerRunsWithSanitizedEnvironment() async throws {
        let stub = StubProcessRunner(lines: [.stdout("ok")])
        let fixture = try ConfirmedDockerFixture()
        let runner = MaintenanceRunner(processRunner: stub, toolRegistry: fixture.registry)

        for try await _ in runner.run(action: MaintenanceCatalog.dockerPrune) {}
        XCTAssertEqual(stub.invocations.map(\.executablePath), [fixture.docker])
        let environment = try XCTUnwrap(stub.environments.first ?? nil)
        XCTAssertFalse(environment.keys.contains { $0.hasPrefix("DYLD_") || $0 == "DOCKER_CLI_PLUGIN_EXTRA_DIRS" })
    }
}
