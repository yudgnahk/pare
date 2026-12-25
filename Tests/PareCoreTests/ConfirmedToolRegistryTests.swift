import XCTest
@testable import PareCore

/// Mirrors `KeychainConfirmedToolStore`: returns what was saved, or throws the read error it was given.
final class InMemoryConfirmedToolStore: ConfirmedToolStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var tools: [ConfirmableTool: ConfirmedTool]
    private let loadError: (any Error)?
    private let loadDelay: TimeInterval

    init(_ tools: [ConfirmableTool: ConfirmedTool] = [:], loadError: (any Error)? = nil, loadDelay: TimeInterval = 0) {
        self.tools = tools
        self.loadError = loadError
        self.loadDelay = loadDelay
    }

    func load() throws -> [ConfirmableTool: ConfirmedTool] {
        if loadDelay > 0 { Thread.sleep(forTimeInterval: loadDelay) }
        if let loadError { throw loadError }
        return lock.withLock { tools }
    }

    func save(_ tools: [ConfirmableTool: ConfirmedTool]) throws {
        lock.withLock { self.tools = tools }
    }

    var saved: [ConfirmableTool: ConfirmedTool] { lock.withLock { tools } }
}

final class ConfirmedToolRegistryTests: XCTestCase {
    private var root: URL!
    private var marker: URL { root.appending(path: "spawned") }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "pare-confirmed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appending(path: "bin"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// A planted tool that leaves a marker file if anything ever launches it.
    @discardableResult
    private func plantMarkerTool(_ name: String) throws -> URL {
        let url = root.appending(path: "bin/\(name)")
        try? FileManager.default.removeItem(at: url)
        try Data("#!/bin/sh\ntouch '\(marker.path)'\necho /tmp/planted/v10\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    private func copyOfSystemBinary(named name: String) throws -> URL {
        let url = root.appending(path: "bin/\(name)")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/env"), to: url)
        return url
    }

    private var pathEnvironment: [String: String] { ["PATH": root.appending(path: "bin").path + ":/usr/bin:/bin"] }

    /// A registry whose search path starts at this test's `bin`, as Settings' would at the tool it offers.
    private func makeRegistry(_ store: InMemoryConfirmedToolStore = InMemoryConfirmedToolStore()) -> ConfirmedToolRegistry {
        let environment = pathEnvironment
        return ConfirmedToolRegistry(store: store, searchEnvironment: { environment }, enforcesToolName: false)
    }

    private func linkToSystemBinary(named name: String) throws -> URL {
        let link = root.appending(path: "bin/\(name)")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: URL(fileURLWithPath: "/usr/bin/env"))
        return link
    }

    func testUnconfirmedToolOnPathIsNeverSpawned() async throws {
        try plantMarkerTool("go")
        try plantMarkerTool("pnpm")
        let registry = ConfirmedToolRegistry(store: InMemoryConfirmedToolStore())

        let go = await GoCacheLocations.confirmedQuery(registry: registry)()
        let pnpm = await PnpmStoreLocator.activeStore(home: root, registry: registry)
        let direct = await ToolCommandRunner().captureConfirmed(
            .go, arguments: [], registry: registry, baseEnvironment: pathEnvironment
        )

        XCTAssertNil(go)
        XCTAssertNil(pnpm, "unconfirmed pnpm behaves as absent, so the cleanup pnpm arm refuses")
        XCTAssertNil(direct)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path), "nothing found on PATH may run")
    }

    func testConfirmedThenReplacedBinaryIsNotSpawned() async throws {
        let tool = try copyOfSystemBinary(named: "go")
        let store = InMemoryConfirmedToolStore()
        let registry = makeRegistry(store)
        _ = try registry.confirm(.go, path: tool.path)
        let confirmedLaunch = await registry.launchURL(for: .go)
        XCTAssertNotNil(confirmedLaunch)

        try FileManager.default.removeItem(at: tool)
        try plantMarkerTool("go")

        let launch = await registry.launchURL(for: .go)
        let output = await ToolCommandRunner().captureConfirmed(.go, arguments: [], registry: registry)
        let state = await registry.state(for: .go, environment: pathEnvironment)
        XCTAssertNil(launch)
        XCTAssertNil(output)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path), "a swapped binary must not run")
        XCTAssertEqual(state, .rejected(path: root.appending(path: "bin/go").path, reason: .script))
        XCTAssertNotNil(store.saved[.go], "the stale confirmation stays until the user acts, so Settings can say it changed")
    }

    func testRewrittenInPlaceIsUnconfirmed() async throws {
        let tool = try copyOfSystemBinary(named: "uv")
        let registry = makeRegistry()
        _ = try registry.confirm(.uv, path: tool.path)

        let handle = try FileHandle(forWritingTo: tool)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data([0]))
        try handle.close()

        let launch = await registry.launchURL(for: .uv)
        let state = await registry.state(for: .uv, environment: pathEnvironment)
        let resolved = try XCTUnwrap(realpathString(tool.path))
        XCTAssertNil(launch)
        XCTAssertEqual(state, .available(path: resolved, changed: true))
    }

    func testConfirmedToolRunsWithSanitizedEnvironment() async throws {
        // Copies of system binaries are killed on launch, so the confirmed tool is a symlink to the real one.
        let link = try linkToSystemBinary(named: "go")
        let registry = makeRegistry()
        let confirmed = try registry.confirm(.go, path: link.path)
        XCTAssertEqual(confirmed.path, "/usr/bin/env", "the resolved path is stored and launched, not the symlink")

        let output = await ToolCommandRunner().captureConfirmed(
            .go,
            arguments: [],
            registry: registry,
            environment: ["NODE_OPTIONS": "--require /tmp/evil.js", "PARE_KEEP": "1"],
            baseEnvironment: [
                "PATH": "/usr/bin:/bin",
                "NODE_PATH": "/tmp/evil",
                "DYLD_FRAMEWORK_PATH": "/tmp/evil",
                "GOTOOLCHAIN": "go1.99.0",
                "GIT_DIR": "/tmp/evil",
                "GIT_EXEC_PATH": "/tmp/evil",
            ]
        )

        let lines = Set(try XCTUnwrap(output).split(separator: "\n").map(String.init))
        XCTAssertTrue(lines.contains("GOTOOLCHAIN=local"))
        XCTAssertTrue(lines.contains("GIT_CONFIG_GLOBAL=/dev/null"))
        XCTAssertFalse(lines.contains { $0.hasPrefix("GIT_DIR=") || $0.hasPrefix("GIT_EXEC_PATH=") }, "\(lines)")
        XCTAssertTrue(lines.contains("PARE_KEEP=1"))
        XCTAssertFalse(lines.contains { $0.hasPrefix("NODE_") || $0.hasPrefix("DYLD_") }, "\(lines)")
    }

    /// What same-user code can plant with `security add-generic-password -A`: any path with that file's real fingerprint.
    private func plantedRegistry(_ tool: ConfirmableTool, path: String) throws -> ConfirmedToolRegistry {
        let resolved = try XCTUnwrap(realpathString(path))
        let fingerprint = try XCTUnwrap(ExecutableFingerprint.current(atPath: resolved))
        return ConfirmedToolRegistry(store: InMemoryConfirmedToolStore(
            [tool: ConfirmedTool(path: resolved, fingerprint: fingerprint)]
        ))
    }

    private func assertNotConfirmed(_ state: ToolTrustState, file: StaticString = #filePath, line: UInt = #line) {
        if case .confirmed = state { XCTFail("a planted item must not read as confirmed", file: file, line: line) }
    }

    func testPlantedScriptIsNeverSpawned() async throws {
        let script = try plantMarkerTool("go")
        let registry = try plantedRegistry(.go, path: script.path)

        let launch = await registry.launchURL(for: .go)
        let output = await ToolCommandRunner().captureConfirmed(.go, arguments: [], registry: registry)
        let state = await registry.state(for: .go, environment: pathEnvironment)

        XCTAssertNil(launch)
        XCTAssertNil(output)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path), "a planted script ran")
        assertNotConfirmed(state)
    }

    func testPlantedSystemProgramIsNeverSpawned() async throws {
        let registry = try plantedRegistry(.go, path: "/bin/sh")

        let launch = await registry.launchURL(for: .go)
        let output = await ToolCommandRunner().captureConfirmed(
            .go, arguments: ["-c", "touch '\(marker.path)'"], registry: registry
        )
        let state = await registry.state(for: .go, environment: pathEnvironment)

        XCTAssertNil(launch)
        XCTAssertNil(output)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path), "a planted system program ran")
        assertNotConfirmed(state)
    }

    func testPlantedProgramOutsideTheSearchPathIsNeverLaunched() async throws {
        let elsewhere = root.appending(path: "elsewhere")
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        let program = elsewhere.appending(path: "go")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/env"), to: program)
        let registry = try plantedRegistry(.go, path: program.path)

        let launch = await registry.launchURL(for: .go)
        let state = await registry.state(for: .go, environment: pathEnvironment)

        XCTAssertNil(launch, "vetting passes this file, but Pare never offered it")
        assertNotConfirmed(state)
    }

    func testForgedEntryIsDroppedAtLoadAndDoesNotSurviveASave() async throws {
        let script = try plantMarkerTool("uv")
        let resolved = try XCTUnwrap(realpathString(script.path))
        let fingerprint = try XCTUnwrap(ExecutableFingerprint.current(atPath: resolved))
        let store = InMemoryConfirmedToolStore([.uv: ConfirmedTool(path: resolved, fingerprint: fingerprint)])
        let registry = makeRegistry(store)

        let loaded = await registry.entries(timeout: 2)
        _ = try registry.confirm(.go, path: try linkToSystemBinary(named: "go").path)

        XCTAssertNil(loaded[.uv], "the file is unchanged but fails vetting, so Pare never wrote this entry")
        XCTAssertEqual(Set(store.saved.keys), [.go])
    }

    func testConfirmedToolShadowedEarlierOnTheSearchPathIsNotLaunched() async throws {
        let link = try linkToSystemBinary(named: "go")
        let earlier = root.appending(path: "earlier")
        try FileManager.default.createDirectory(at: earlier, withIntermediateDirectories: true)
        let store = InMemoryConfirmedToolStore()
        _ = try makeRegistry(store).confirm(.go, path: link.path)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/env"), to: earlier.appending(path: "go"))
        let environment = ["PATH": earlier.path + ":" + root.appending(path: "bin").path]
        let registry = ConfirmedToolRegistry(store: store, searchEnvironment: { environment }, enforcesToolName: false)

        let launch = await registry.launchURL(for: .go)
        let state = await registry.state(for: .go, environment: environment)

        let resolved = try XCTUnwrap(realpathString(earlier.appending(path: "go").path))
        XCTAssertNil(launch, "the confirmation covers one copy; Settings would now offer another")
        XCTAssertEqual(state, .available(path: resolved, changed: true))
    }

    func testConfirmRefusesAProgramSettingsWouldNotOffer() throws {
        let elsewhere = root.appending(path: "elsewhere")
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        let program = elsewhere.appending(path: "go")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/env"), to: program)
        let store = InMemoryConfirmedToolStore()

        XCTAssertThrowsError(try makeRegistry(store).confirm(.go, path: program.path)) {
            XCTAssertEqual($0 as? ToolRejection, .notFirstOnSearchPath)
        }
        XCTAssertTrue(store.saved.isEmpty)
    }

    func testScriptIsRejectedWhateverItsInterpreter() throws {
        let registry = ConfirmedToolRegistry(store: InMemoryConfirmedToolStore())
        for (name, shebang) in [("pnpm", "#!/usr/bin/env node"), ("uv", "#!/bin/sh")] {
            let url = root.appending(path: "bin/\(name)")
            try Data("\(shebang)\nexit 0\n".utf8).write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            XCTAssertThrowsError(try registry.confirm(ConfirmableTool(rawValue: name)!, path: url.path), shebang) {
                XCTAssertEqual($0 as? ToolRejection, .script)
            }
        }
    }

    func testMissingOrNonExecutableIsRejected() throws {
        let plain = root.appending(path: "bin/go")
        try Data("not a program".utf8).write(to: plain)
        XCTAssertEqual(rejection(ToolVetting.vet(path: root.appending(path: "missing").path)), .notFound)
        XCTAssertEqual(rejection(ToolVetting.vet(path: plain.path)), .notExecutable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: plain.path)
        XCTAssertEqual(rejection(ToolVetting.vet(path: plain.path)), .notMachO)
    }

    func testUnreadableStoreMeansNothingIsConfirmed() async throws {
        let fingerprint = try XCTUnwrap(ExecutableFingerprint.current(atPath: "/usr/bin/env"))
        let registry = ConfirmedToolRegistry(store: InMemoryConfirmedToolStore(
            [.go: ConfirmedTool(path: "/usr/bin/env", fingerprint: fingerprint)],
            loadError: KeychainStoreError(status: -25293)  // errSecAuthFailed
        ))
        let launch = await registry.launchURL(for: .go)
        XCTAssertNil(launch)
    }

    func testSlowStoreReadTimesOutAsUnconfirmed() async throws {
        let fingerprint = try XCTUnwrap(ExecutableFingerprint.current(atPath: "/usr/bin/env"))
        let registry = ConfirmedToolRegistry(store: InMemoryConfirmedToolStore(
            [.go: ConfirmedTool(path: "/usr/bin/env", fingerprint: fingerprint)], loadDelay: 3
        ))
        let started = Date()
        let launch = await registry.launchURL(for: .go, timeout: 0.2)
        XCTAssertNil(launch, "a read stuck on a Keychain prompt must not hold up the scan")
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
    }

    func testForgetKeepsOtherConfirmations() async throws {
        let store = InMemoryConfirmedToolStore()
        let registry = makeRegistry(store)
        _ = try registry.confirm(.go, path: try linkToSystemBinary(named: "go").path)
        _ = try registry.confirm(.uv, path: try linkToSystemBinary(named: "uv").path)
        try registry.forget(.go)

        XCTAssertEqual(Set(store.saved.keys), [.uv])
        let go = await registry.launchURL(for: .go)
        let uv = await registry.launchURL(for: .uv)
        XCTAssertNil(go)
        XCTAssertEqual(uv?.path, "/usr/bin/env")
    }

    func testStoredItemRoundTripsAndDropsUnknownTools() throws {
        let fingerprint = try XCTUnwrap(ExecutableFingerprint.current(atPath: "/usr/bin/env"))
        let tool = ConfirmedTool(path: "/usr/bin/env", fingerprint: fingerprint)
        let data = try ConfirmedToolCoding.encode([.pnpm: tool])
        XCTAssertEqual(try ConfirmedToolCoding.decode(data), [.pnpm: tool])

        var keyed = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        keyed["cargo"] = keyed["pnpm"]
        let withUnknown = try JSONSerialization.data(withJSONObject: keyed)
        XCTAssertEqual(try ConfirmedToolCoding.decode(withUnknown), [.pnpm: tool])
    }

    func testSanitizedEnvironmentStripsLoaderAndGitHooksAndPinsToolchain() {
        let sanitized = ToolSpawnEnvironment.sanitized([
            "HOME": "/Users/x",
            "NODE_OPTIONS": "--require x",
            "NODE_PATH": "/x",
            "DYLD_INSERT_LIBRARIES": "/x.dylib",
            "DYLD_LIBRARY_PATH": "/x",
            "GOTOOLCHAIN": "auto",
            "GIT_CONFIG_GLOBAL": "/Users/x/.gitconfig",
            "GIT_CONFIG_COUNT": "1",
            "GIT_SSH_COMMAND": "/x",
        ])
        XCTAssertEqual(sanitized, [
            "HOME": "/Users/x", "GOTOOLCHAIN": "local",
            "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1",
        ])
    }

    /// A real program that is not go: what a symlinked `go` to git would resolve to.
    func testToolWhoseRealFileIsAnotherProgramIsNeverConfirmedOrLaunched() async throws {
        let link = root.appending(path: "bin/go")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: URL(fileURLWithPath: "/usr/bin/git"))
        let store = InMemoryConfirmedToolStore()
        let registry = makeStrictRegistry(store)

        XCTAssertThrowsError(try registry.confirm(.go, path: link.path)) {
            XCTAssertEqual($0 as? ToolRejection, .notThisTool)
        }
        XCTAssertTrue(store.saved.isEmpty)

        let planted = try plantedStrictRegistry(.go, path: link.path)
        let launch = await planted.launchURL(for: .go)
        let output = await ToolCommandRunner().captureConfirmed(.go, arguments: ["env"], registry: planted)
        let state = await planted.state(for: .go, environment: pathEnvironment)
        XCTAssertNil(launch, "a planted Keychain item must not make git run as go")
        XCTAssertNil(output)
        XCTAssertEqual(state, .rejected(path: link.path, reason: .notThisTool))
        XCTAssertEqual(ToolRejection.notThisTool.message(for: .go), "Not the real go")
    }

    func testNameCheckLooksAtTheResolvedFileNotTheLinkName() throws {
        XCTAssertEqual(rejection(ToolVetting.vet(path: "/usr/bin/env", for: .uv)), .notThisTool)
        XCTAssertNil(rejection(ToolVetting.vet(path: "/usr/bin/env", for: .uv, enforcingName: false)))
    }

    func testForgetAndConfirmReplaceAnItemThatNoLongerDecodes() throws {
        let corrupt = DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "garbage"))
        let fingerprint = try XCTUnwrap(ExecutableFingerprint.current(atPath: "/usr/bin/env"))
        let stale = [ConfirmableTool.go: ConfirmedTool(path: "/usr/bin/env", fingerprint: fingerprint)]

        let forgetStore = InMemoryConfirmedToolStore(stale, loadError: corrupt)
        try makeRegistry(forgetStore).forget(.go)
        XCTAssertTrue(forgetStore.saved.isEmpty, "Forget must always be able to delete the item")

        let confirmStore = InMemoryConfirmedToolStore([:], loadError: corrupt)
        _ = try makeRegistry(confirmStore).confirm(.uv, path: try linkToSystemBinary(named: "uv").path)
        XCTAssertEqual(Set(confirmStore.saved.keys), [.uv])
    }

    func testForgetStillFailsWhenTheStoreCannotBeRead() throws {
        let store = InMemoryConfirmedToolStore([:], loadError: KeychainStoreError(status: -25293))
        XCTAssertThrowsError(try makeRegistry(store).forget(.go), "an unreadable store is not an empty one")
    }

    private func makeStrictRegistry(_ store: InMemoryConfirmedToolStore) -> ConfirmedToolRegistry {
        let environment = pathEnvironment
        return ConfirmedToolRegistry(store: store, searchEnvironment: { environment })
    }

    private func plantedStrictRegistry(_ tool: ConfirmableTool, path: String) throws -> ConfirmedToolRegistry {
        let resolved = try XCTUnwrap(realpathString(path))
        let fingerprint = try XCTUnwrap(ExecutableFingerprint.current(atPath: resolved))
        let environment = pathEnvironment
        return ConfirmedToolRegistry(
            store: InMemoryConfirmedToolStore([tool: ConfirmedTool(path: resolved, fingerprint: fingerprint)]),
            searchEnvironment: { environment }
        )
    }

    private func rejection(_ result: Result<ConfirmedTool, ToolRejection>) -> ToolRejection? {
        if case .failure(let reason) = result { return reason }
        return nil
    }

    private func realpathString(_ path: String) -> String? {
        guard let real = realpath(path, nil) else { return nil }
        defer { free(real) }
        return String(cString: real)
    }
}
