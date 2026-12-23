import XCTest
@testable import PareCore

/// An old version that a command link or a launch agent leads to is in use, although nothing runs from it.
final class CommandLinkTests: XCTestCase {
    private var root: URL!
    private var home: URL { root.appending(path: "home") }
    private var versions: URL { home.appending(path: ".tool/versions") }
    private var oldest: URL { versions.appending(path: "1.0.0") }
    private var systemBin: URL { root.appending(path: "usr/local/bin") }

    override func setUpWithError() throws {
        root = ScanPolicy.canonicalPathURL(FileManager.default.temporaryDirectory)
            .appending(path: "pare_links_\(UUID().uuidString)")
        try makeFolder(home.appending(path: "Library"))
        for version in ["1.0.0", "1.1.0", "1.2.0"] {
            let program = versions.appending(path: "\(version)/bin/tool")
            try makeFolder(program.deletingLastPathComponent())
            try MachOFixture.header(fileType: 2).write(to: program)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        }
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testAnUnlinkedVersionIsStillOfferedAndCleaned() async throws {
        try makeFolder(systemBin)
        try link(systemBin.appending(path: "tool"), to: versions.appending(path: "1.2.0/bin/tool").path)
        try writeAgent(["ProgramArguments": [versions.path + "/1.0.0-beta/bin/tool"]])
        try await assertOutcome(refusal: nil, "links to another version")
    }

    func testALinkInEveryCommandFolderKeepsTheVersion() async throws {
        for folder in [home.appending(path: ".local/bin"), home.appending(path: "bin"), systemBin] {
            try makeFolder(folder)
            let tool = folder.appending(path: "tool")
            try link(tool, to: oldest.path + "/bin/tool")
            try await assertOutcome(refusal: .linkedCommand, folder.path)
            try FileManager.default.removeItem(at: tool)
        }
    }

    func testALinkInTheToolsOwnBinFolderKeepsTheVersion() async throws {
        for folder in [home.appending(path: ".tool/bin"), versions.appending(path: "bin")] {
            try makeFolder(folder)
            let tool = folder.appending(path: "tool")
            try link(tool, to: oldest.path + "/bin/tool")
            try await assertOutcome(refusal: .linkedCommand, folder.path)
            try FileManager.default.removeItem(at: folder)
        }
    }

    func testRelativeChainedAndFolderLinksCount() async throws {
        let bin = home.appending(path: ".local/bin")
        try makeFolder(bin)
        let tool = bin.appending(path: "tool")
        try link(tool, to: "../../.tool/versions/1.0.0/bin/tool")
        try await assertOutcome(refusal: .linkedCommand, "relative")
        try FileManager.default.removeItem(at: tool)

        let hop = root.appending(path: "hop")
        try link(hop, to: oldest.path)
        try link(tool, to: hop.path + "/bin/tool")
        try await assertOutcome(refusal: .linkedCommand, "through another link")
        try FileManager.default.removeItem(at: tool)

        try link(home.appending(path: "bin"), to: oldest.path + "/bin")
        try await assertOutcome(refusal: .linkedCommand, "the command folder itself is a link")
    }

    func testALaunchAgentKeepsTheVersion() async throws {
        let agents: [[String: Any]] = [
            ["Program": oldest.path + "/bin/tool"],
            ["ProgramArguments": ["/bin/sh", "-c", "exec '\(oldest.path)/bin/tool' --serve"]],
            ["ProgramArguments": ["/bin/sh", "-c", "$HOME/.tool/versions/1.0.0/bin/tool"]],
            ["EnvironmentVariables": ["PATH": "/usr/bin:\(oldest.path)/bin"]],
            ["WorkingDirectory": "~/.tool/versions/1.0.0"],
        ]
        for agent in agents {
            try writeAgent(agent)
            try await assertOutcome(refusal: .linkedCommand, "\(agent)")
        }
    }

    func testAnUnreadableFolderOrAgentRefuses() async throws {
        let bin = home.appending(path: ".local/bin")
        let agents = home.appending(path: "Library/LaunchAgents")
        for folder in [bin, agents, systemBin] {
            try makeFolder(folder)
            try setMode(0, folder)
            try await assertOutcome(refusal: .commandLinksUnreadable, folder.path)
            try setMode(0o755, folder)
        }
        try writeAgent(["Program": "/bin/sh"])
        try setMode(0, agents.appending(path: "agent.plist"))
        try await assertOutcome(refusal: .commandLinksUnreadable, "agent file")
    }

    // MARK: - Helpers

    private var environment: ScanEnvironment {
        ScanEnvironment(homeDirectory: home, systemApplicationDirectories: [], systemCommandDirectories: [systemBin])
    }

    /// The rule and the engine must agree; a refused version is never moved.
    private func assertOutcome(refusal: VersionSiblingRefusal?, _ message: String) async throws {
        let offered = await VersionSiblingsRule(runningExecutables: FixedRunningExecutables(paths: []))
            .customScan(environment: environment) ?? []
        XCTAssertEqual(offered.map(\.path), refusal == nil ? [oldest.path] : [], message)

        let trash = root.appending(path: "Trash")
        try makeFolder(trash)
        let engine = CleanupEngineFixture.make(
            store: CleanupTransactionStore(directory: root.appending(path: "store")),
            projectRootsProvider: { [] },
            exclusionsProvider: { .empty },
            now: { Date().addingTimeInterval(30 * 24 * 60 * 60) },
            trashItem: { url in
                let destination = trash.appending(path: UUID().uuidString)
                try FileManager.default.moveItem(at: url, to: destination)
                return destination
            },
            homeDirectory: home,
            commandLinks: environment.commandLinkSources
        )
        let finding = ScanFinding(category: .applications, riskLevel: .safe, reason: "old", path: oldest.path,
                                  sizeBytes: 4096, lastUsed: nil, confidence: 1.0)
        let result = try await engine.clean(findings: [finding], profileName: "test")
        guard let refusal else {
            XCTAssertEqual(result.succeeded.map(\.originalPath), [oldest.path], "\(message): \(result.skipped.map(\.reason))")
            return
        }
        guard case .some(.versionKept(_, let reason)) = result.skipped.first?.error else {
            return XCTFail("\(message): expected .versionKept, got \(result.skipped.map(\.reason))")
        }
        XCTAssertEqual(reason, refusal.reason, message)
        XCTAssertTrue(FileManager.default.fileExists(atPath: oldest.path), message)
    }

    private func makeFolder(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    private func link(_ url: URL, to destination: String) throws {
        try FileManager.default.createSymbolicLink(atPath: url.path, withDestinationPath: destination)
    }

    private func setMode(_ mode: Int, _ url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
    }

    private func writeAgent(_ plist: [String: Any]) throws {
        let folder = home.appending(path: "Library/LaunchAgents")
        try makeFolder(folder)
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: folder.appending(path: "agent.plist"))
    }
}
