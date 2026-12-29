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

    /// Every catalog action runs through a stub, so nothing real executes; none may reach a banned tool or process.
    func testNoCatalogActionInvokesABannedCommand() async {
        let stub = StubProcessRunner(lines: [.stdout("ok")])
        let runner = MaintenanceRunner(
            processRunner: stub, processes: SequencedProcesses([[]]), glitchTiming: GlitchFixTiming(checks: 1, interval: .zero)
        )

        for action in MaintenanceCatalog.all {
            do {
                for try await _ in runner.run(action: action) {}
            } catch {
                // Missing tools (e.g. docker) are fine; only the invoked executables matter.
            }
        }

        XCTAssertFalse(stub.invocations.isEmpty, "precondition: actions reached the stub")
        let bannedTools = ["lsregister", "purge", "diskutil", "tccutil", "sudo", "osascript"]
        // The clipboard, AirDrop, input methods and the two processes behind every window.
        let bannedNames = ["pboard", "sharingd", "imklaunchagent", "Dock", "WindowServer"]
        for invocation in stub.invocations {
            let tool = URL(fileURLWithPath: invocation.executablePath).lastPathComponent
            XCTAssertFalse(bannedTools.contains(tool), invocation.executablePath)
            XCTAssertTrue(Set(invocation.arguments).isDisjoint(with: bannedNames), "\(invocation.arguments)")
            XCTAssertFalse(invocation.arguments.contains { $0.contains("chat.db") }, "\(invocation.arguments)")
            if tool == "killall" {
                XCTAssertFalse(invocation.arguments.contains { $0.hasPrefix("-") }, "SIGTERM to exact names only")
            }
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

    /// Only what can interrupt the user's work or delete something asks.
    func testActionsThatCanLoseSomethingAskFirst() {
        XCTAssertEqual(MaintenanceCatalog.all.map(\.id), [
            "restart-finder", "restart-notification-center", "restart-universal-clipboard", "restart-input-menu",
            "reset-quick-look", "vacuum-databases", "docker-prune",
        ])
        XCTAssertEqual(MaintenanceCatalog.all.filter { $0.confirmation != nil }.map(\.id), [
            "restart-finder", "restart-universal-clipboard", "docker-prune",
        ])
        XCTAssertEqual(
            MaintenanceCatalog.restartUniversalClipboard.confirmation?.message, "May stop a paste from another device."
        )
        XCTAssertFalse(MaintenanceCatalog.all.contains(where: \.requiresSudo))
        XCTAssertEqual(MaintenanceCatalog.all.filter { $0.confirmation?.command != nil }.map(\.id), ["docker-prune"])
    }

    func testActionsAreGroupedByPurpose() {
        XCTAssertEqual(MaintenanceCatalog.sections.map(\.title), ["Fix glitches", "Free up space"])
        XCTAssertEqual(MaintenanceCatalog.sections.map { $0.actions.map(\.id) }, [
            [
                "restart-finder", "restart-notification-center", "restart-universal-clipboard", "restart-input-menu",
                "reset-quick-look",
            ],
            ["vacuum-databases", "docker-prune"],
        ])
    }

    func testDockerTextNamesEverythingItDeletes() throws {
        let action = MaintenanceCatalog.dockerPrune
        for text in [action.description, try XCTUnwrap(action.confirmation?.message)] {
            for deleted in ["stopped containers", "unused networks", "dangling images", "build cache"] {
                XCTAssertTrue(text.contains(deleted), "\(deleted) missing from: \(text)")
            }
            XCTAssertTrue(text.contains("Volumes stay."), text)
        }
    }

    /// A `builder` alias in config.json reroutes `docker builder prune` to any plugin, even with BuildKit off.
    func testBuilderPruneIsNeverOfferedOrRun() async throws {
        let stub = StubProcessRunner(lines: [.stdout("ok")])
        let fixture = try ConfirmedDockerFixture()
        let probe = StubBoundedRunner.context()
        let runner = MaintenanceRunner(processRunner: stub, toolRegistry: fixture.registry, boundedRunner: probe)
        let endpoint = await runner.localDockerEndpoint()

        for action in MaintenanceCatalog.all {
            XCTAssertFalse(action.confirmation?.command?.contains("builder") == true, action.id)
        }
        for id in ["docker-builder-prune-7d", "docker-builder-prune-1d"] {
            let removed = MaintenanceAction(id: id, title: id, description: "", systemImage: "cube", estimatedSeconds: 1)
            do {
                for try await _ in runner.run(action: removed, docker: endpoint) {}
                XCTFail("\(id) must not run")
            } catch MaintenanceError.unknownAction {}
        }
        XCTAssertEqual(stub.invocations, [])
    }

    /// The confirmation must show exactly the command the runner executes.
    func testDockerConfirmationMatchesExecutedCommand() async throws {
        let stub = StubProcessRunner(lines: [.stdout("ok")])
        let fixture = try ConfirmedDockerFixture()
        let runner = MaintenanceRunner(processRunner: stub, toolRegistry: fixture.registry, boundedRunner: StubBoundedRunner.context())
        let resolved = await runner.localDockerEndpoint()
        let endpoint = try XCTUnwrap(resolved)

        for action in MaintenanceCatalog.all where action.isDocker {
            let before = stub.invocations.count
            for try await _ in runner.run(action: action, docker: endpoint) {}
            let invocation = try XCTUnwrap(stub.invocations.dropFirst(before).first, action.id)
            XCTAssertEqual(invocation.executablePath, fixture.docker)
            XCTAssertEqual(
                action.confirmation?.command,
                (["docker"] + invocation.arguments).joined(separator: " "),
                action.id
            )
        }
    }

    /// docker on PATH is user-writable while Pare holds Full Disk Access, so only a confirmed copy may run.
    func testUnconfirmedDockerIsNeverLaunched() async throws {
        let stub = StubProcessRunner(lines: [.stdout("ok")])
        let probe = StubBoundedRunner.context()
        let runner = MaintenanceRunner(
            processRunner: stub,
            toolRegistry: ConfirmedToolRegistry(store: InMemoryConfirmedToolStore()),
            boundedRunner: probe
        )

        let endpoint = await runner.localDockerEndpoint()
        XCTAssertNil(endpoint)
        for action in MaintenanceCatalog.all where action.isDocker {
            do {
                for try await _ in runner.run(action: action, docker: LocalDockerEndpoint(context: "x", host: "unix:///x.sock")) {}
                XCTFail("Expected toolNotConfirmed for \(action.id)")
            } catch MaintenanceError.toolNotConfirmed(let name) {
                XCTAssertEqual(name, "docker")
            }
        }
        XCTAssertEqual(stub.invocations, [])
        XCTAssertEqual(probe.calls, [])
    }

    func testChangedDockerIsRefused() async throws {
        let stub = StubProcessRunner(lines: [.stdout("ok")])
        let probe = StubBoundedRunner.context()
        let fixture = try ConfirmedDockerFixture()
        try Data("#!/bin/sh\n".utf8).write(to: URL(fileURLWithPath: fixture.docker))
        let runner = MaintenanceRunner(processRunner: stub, toolRegistry: fixture.registry, boundedRunner: probe)

        let endpoint = await runner.localDockerEndpoint()
        XCTAssertNil(endpoint)
        XCTAssertEqual(stub.invocations, [])
        XCTAssertEqual(probe.calls, [])
    }

    /// `docker info` lists (and so runs) every plugin; `context inspect` and `version` run none.
    func testDetectionReadsContextThenVersionThroughBoundedRunner() async throws {
        let stub = StubProcessRunner()
        let probe = StubBoundedRunner.context()
        let fixture = try ConfirmedDockerFixture()
        let runner = MaintenanceRunner(processRunner: stub, toolRegistry: fixture.registry, boundedRunner: probe)

        let endpoint = await runner.localDockerEndpoint()

        XCTAssertEqual(endpoint, LocalDockerEndpoint(context: "desktop-linux", host: "unix:///Users/u/.docker/run/docker.sock"))
        XCTAssertEqual(probe.calls.map(\.arguments), [
            ["context", "inspect", "--format", "{{.Name}} {{.Endpoints.docker.Host}}"],
            ["version", "--format", "{{.Server.Version}}"],
        ])
        XCTAssertEqual(Set(probe.calls.map(\.executable)), [fixture.docker])
        XCTAssertEqual(probe.calls.last?.environment["DOCKER_HOST"], endpoint?.host)
        XCTAssertEqual(stub.invocations, [], "detection must not use the unbounded runner")
    }

    func testDaemonDownOrTimedOutHidesDocker() async throws {
        let fixture = try ConfirmedDockerFixture()
        for probe in [StubBoundedRunner.context(daemonUp: false), StubBoundedRunner(replies: [:])] {
            let runner = MaintenanceRunner(processRunner: StubProcessRunner(), toolRegistry: fixture.registry, boundedRunner: probe)
            let endpoint = await runner.localDockerEndpoint()
            XCTAssertNil(endpoint)
        }
    }

    /// A remote context would prune another machine, and dialing `ssh://` runs ssh under Pare.
    func testNonLocalContextIsHiddenWithoutDialing() async throws {
        let fixture = try ConfirmedDockerFixture()
        for host in ["ssh://me@prod", "tcp://10.0.0.5:2376", "npipe:////./pipe/docker_engine", "<no value>", ""] {
            let probe = StubBoundedRunner.context("prod", host: host)
            let runner = MaintenanceRunner(processRunner: StubProcessRunner(), toolRegistry: fixture.registry, boundedRunner: probe)
            let endpoint = await runner.localDockerEndpoint()
            XCTAssertNil(endpoint, host)
            XCTAssertEqual(probe.calls.map { $0.arguments.first }, ["context"], host)
        }
    }

    func testPruneThatRemovedNothingIsNotDone() async throws {
        let fixture = try ConfirmedDockerFixture()
        let nothing = MaintenanceOutcome.nothingDone("Docker had nothing to remove.")
        let cases: [(lines: [String], outcome: MaintenanceOutcome)] = [
            (["Total reclaimed space: 0B"], nothing),
            (["Deleted Networks:", "app_default", "", "Total reclaimed space: 0B"], .done),
            (["Deleted Containers:", "3f2a", "", "Total reclaimed space: 12MB"], .done),
            (["some other wording"], .done),
        ]
        for testCase in cases {
            let stub = StubProcessRunner(lines: testCase.lines.map { .stdout($0) })
            let runner = MaintenanceRunner(processRunner: stub, toolRegistry: fixture.registry, boundedRunner: StubBoundedRunner.context())
            let endpoint = await runner.localDockerEndpoint()
            var last: MaintenanceEvent?
            for try await event in runner.run(action: MaintenanceCatalog.dockerPrune, docker: endpoint) { last = event }
            XCTAssertEqual(last, .finished(testCase.outcome), testCase.lines.joined(separator: "|"))
        }
    }

    func testPruneRefusedWhenContextChangedSinceConfirmation() async throws {
        let stub = StubProcessRunner(lines: [.stdout("ok")])
        let fixture = try ConfirmedDockerFixture()
        let confirmed = LocalDockerEndpoint(context: "desktop-linux", host: "unix:///Users/u/.docker/run/docker.sock")
        let probes = [
            StubBoundedRunner.context("colima", host: "unix:///Users/u/.colima/default/docker.sock"),
            StubBoundedRunner.context("prod", host: "ssh://me@prod"),
            StubBoundedRunner(replies: [:]),
        ]
        for probe in probes {
            let runner = MaintenanceRunner(processRunner: stub, toolRegistry: fixture.registry, boundedRunner: probe)
            for endpoint in [confirmed, nil] {
                do {
                    for try await _ in runner.run(action: MaintenanceCatalog.dockerPrune, docker: endpoint) {}
                    XCTFail("prune must not run")
                } catch MaintenanceError.dockerContextNotLocal {}
            }
        }
        XCTAssertEqual(stub.invocations, [])
    }

    /// Plants the variables a same-user attacker would set, so removing any filter makes this fail.
    func testDockerSpawnsDropPluginConfigAndLoaderVariables() async throws {
        let stub = StubProcessRunner(lines: [.stdout("ok")])
        let probe = StubBoundedRunner.context()
        let fixture = try ConfirmedDockerFixture()
        let planted = [
            "PATH": "/usr/bin:/bin",
            "DOCKER_CLI_PLUGIN_EXTRA_DIRS": "/tmp/evil-plugins",
            "DOCKER_CONFIG": "/tmp/evil-config",
            "DYLD_INSERT_LIBRARIES": "/tmp/evil.dylib",
            "DOCKER_CONTEXT": "prod",
            "DOCKER_BUILDKIT": "1",
        ]
        let runner = MaintenanceRunner(
            processRunner: stub,
            toolRegistry: fixture.registry,
            boundedRunner: probe,
            baseEnvironment: planted
        )

        let resolved = await runner.localDockerEndpoint()
        let endpoint = try XCTUnwrap(resolved)
        for try await _ in runner.run(action: MaintenanceCatalog.dockerPrune, docker: endpoint) {}

        let pruneEnvironment = try XCTUnwrap(stub.environments.first ?? nil)
        let spawned = probe.calls.map(\.environment) + [pruneEnvironment]
        XCTAssertEqual(spawned.count, 4)
        for environment in spawned {
            for key in ["DOCKER_CLI_PLUGIN_EXTRA_DIRS", "DOCKER_CONFIG", "DYLD_INSERT_LIBRARIES"] {
                XCTAssertNil(environment[key], key)
            }
            XCTAssertEqual(environment["DOCKER_BUILDKIT"], "0")
            XCTAssertEqual(environment["PATH"], "/usr/bin:/bin")
        }
        // Lookups see the user's context; the version check and prune are pinned to the confirmed socket.
        for environment in [probe.calls[0].environment, probe.calls[2].environment] {
            XCTAssertEqual(environment["DOCKER_CONTEXT"], "prod")
        }
        for environment in [probe.calls[1].environment, pruneEnvironment] {
            XCTAssertEqual(environment["DOCKER_HOST"], endpoint.host)
            XCTAssertNil(environment["DOCKER_CONTEXT"])
        }
    }
}

