import XCTest
@testable import PareCore

/// Real-git checks of the ignore/tracked evidence behind the `build`/`dist`/`target` gate.
final class GitArtifactInspectorTests: XCTestCase {

    private var root: URL!
    private var git: URL!

    override func setUp() async throws {
        git = try await RealGit.locate()
        root = FileManager.default.temporaryDirectory.appending(path: "pare-git-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    func testIgnoredUntrackedDirectory() async throws {
        let repo = try makeRepo("app", gitignore: "dist/\n")
        let dist = try makeArtifact(repo, "dist")

        let statuses = await SystemGitArtifactInspector().statuses(for: [dist])

        XCTAssertEqual(statuses[dist.path], .ignoredUntracked)
    }

    func testNotIgnoredDirectory() async throws {
        let repo = try makeRepo("app", gitignore: "node_modules/\n")
        let build = try makeArtifact(repo, "build")

        let statuses = await SystemGitArtifactInspector().statuses(for: [build])

        XCTAssertEqual(statuses[build.path], .notIgnored)
    }

    func testForceAddedFileMarksDirectoryTracked() async throws {
        let repo = try makeRepo("app", gitignore: "dist/\n")
        let dist = try makeArtifact(repo, "dist")
        try runGit(["add", "-f", "dist/payload.bin"], in: repo)

        let statuses = await SystemGitArtifactInspector().statuses(for: [dist])

        XCTAssertEqual(statuses[dist.path], .containsTrackedFiles)
    }

    func testIgnoredParentCoversNestedArtifact() async throws {
        let repo = try makeRepo("app", gitignore: "android/\n")
        let build = try makeArtifact(repo, "android/build")

        let statuses = await SystemGitArtifactInspector().statuses(for: [build])

        XCTAssertEqual(statuses[build.path], .ignoredUntracked)
    }

    /// Committed-looking outputs in a monorepo whose `.gitignore` does not cover them.
    func testUnignoredNestedOutputsAreNotIgnored() async throws {
        let repo = try makeRepo("app", gitignore: "node_modules/\n")
        let androidBuild = try makeArtifact(repo, "android/build")
        let dashboardDist = try makeArtifact(repo, "dashboard/dist")

        let statuses = await SystemGitArtifactInspector().statuses(for: [androidBuild, dashboardDist])

        XCTAssertEqual(statuses[androidBuild.path], .notIgnored)
        XCTAssertEqual(statuses[dashboardDist.path], .notIgnored)
    }

    func testDirectoryOutsideAnyRepositoryIsNotInRepository() async throws {
        let build = try makeArtifact(root, "plain/build")

        let statuses = await SystemGitArtifactInspector().statuses(for: [build])

        XCTAssertEqual(statuses[build.path], .notInRepository)
    }

    func testInnerRepositoryUsesItsOwnIgnoreRules() async throws {
        let outer = try makeRepo("outer", gitignore: "build/\n")
        let inner = try makeRepo("outer/inner", gitignore: "out/\n")
        let outerBuild = try makeArtifact(outer, "build")
        let innerBuild = try makeArtifact(inner, "build")
        let innerOut = try makeArtifact(inner, "out")

        let statuses = await SystemGitArtifactInspector().statuses(for: [outerBuild, innerBuild, innerOut])

        XCTAssertEqual(statuses[outerBuild.path], .ignoredUntracked)
        XCTAssertEqual(statuses[innerBuild.path], .notIgnored)
        XCTAssertEqual(statuses[innerOut.path], .ignoredUntracked)
    }

    /// `rev-parse` reports the realpath; both spellings of a `/tmp` path must still resolve.
    func testTmpAndPrivateTmpSpellingsBothResolve() async throws {
        let base = URL(fileURLWithPath: "/tmp/pare-git-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let repo = base.appending(path: "app")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        try runGit(["init", "-q"], in: repo)
        try Data("dist/\n".utf8).write(to: repo.appending(path: ".gitignore"))
        _ = try makeArtifact(repo, "dist")
        let tmpSpelling = URL(fileURLWithPath: repo.path + "/dist")
        let privateSpelling = URL(fileURLWithPath: "/private" + repo.path + "/dist")

        let statuses = await SystemGitArtifactInspector().statuses(for: [tmpSpelling, privateSpelling])

        XCTAssertEqual(statuses[tmpSpelling.path], .ignoredUntracked)
        XCTAssertEqual(statuses[privateSpelling.path], .ignoredUntracked)
    }

    func testBatchesAreSplitToStayUnderArgumentLimit() async throws {
        let repo = try makeRepo("app", gitignore: "dist/\n")
        let ignored = try (0..<6).map { try makeArtifact(repo, "pkg\($0)/dist") }
        let visible = try makeArtifact(repo, "pkg-visible/build")
        try runGit(["add", "-f", "pkg5/dist/payload.bin"], in: repo)

        let inspector = SystemGitArtifactInspector(maxArgumentBytesPerCall: 32)
        let statuses = await inspector.statuses(for: ignored + [visible])

        for dist in ignored.dropLast() {
            XCTAssertEqual(statuses[dist.path], .ignoredUntracked, dist.path)
        }
        XCTAssertEqual(statuses[ignored[5].path], .containsTrackedFiles)
        XCTAssertEqual(statuses[visible.path], .notIgnored)
    }

    // MARK: - Helpers

    private func makeRepo(_ relative: String, gitignore: String) throws -> URL {
        let repo = root.appending(path: relative)
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        try runGit(["init", "-q"], in: repo)
        try Data(gitignore.utf8).write(to: repo.appending(path: ".gitignore"))
        return repo
    }

    private func makeArtifact(_ base: URL, _ relative: String) throws -> URL {
        let dir = base.appending(path: relative)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(repeating: 0x42, count: 64).write(to: dir.appending(path: "payload.bin"))
        return URL(fileURLWithPath: dir.path)
    }

    private func runGit(_ arguments: [String], in directory: URL) throws {
        let process = Process()
        process.executableURL = git
        process.arguments = ["-C", directory.path] + arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "git \(arguments.joined(separator: " "))")
    }
}

/// Inspector paths that never reach a real git.
final class GitArtifactInspectorFailureTests: XCTestCase {

    private let dirs = [
        URL(fileURLWithPath: "/Users/u/Projects/app/build"),
        URL(fileURLWithPath: "/Users/u/Projects/app/dist"),
    ]

    func testMissingGitReportsGitUnavailable() async {
        let inspector = SystemGitArtifactInspector(locateGit: { nil })

        let statuses = await inspector.statuses(for: dirs)

        XCTAssertEqual(statuses, Dictionary(uniqueKeysWithValues: dirs.map { ($0.path, .gitUnavailable) }))
    }

    func testRunnerTimeoutReportsFailed() async {
        let inspector = SystemGitArtifactInspector(
            locateGit: { URL(fileURLWithPath: "/opt/homebrew/bin/git") },
            run: { _, _, _ in nil }
        )

        let statuses = await inspector.statuses(for: dirs)

        XCTAssertEqual(statuses, Dictionary(uniqueKeysWithValues: dirs.map { ($0.path, .failed) }))
    }

    func testUnexpectedExitCodeReportsRefused() async throws {
        let project = try GitProjectFolders()
        defer { project.remove() }
        let checkIgnoreCalls = LockedCounter()
        let inspector = SystemGitArtifactInspector(
            locateGit: { URL(fileURLWithPath: "/opt/homebrew/bin/git") },
            run: { [toplevel = project.toplevelOutput] _, arguments, _ in
                if arguments.contains("rev-parse") { return (exitCode: 0, stdout: toplevel) }
                if arguments.contains("check-ignore") { checkIgnoreCalls.increment() }
                return (exitCode: 2, stdout: Data())
            }
        )

        let statuses = await inspector.statuses(for: project.dirs)

        XCTAssertEqual(checkIgnoreCalls.value, 1)
        XCTAssertEqual(statuses, Dictionary(uniqueKeysWithValues: project.dirs.map { ($0.path, .refused) }))
    }

    func testTimeoutAfterTheRepositoryIsKnownReportsFailed() async throws {
        let project = try GitProjectFolders()
        defer { project.remove() }
        for unanswered in ["check-ignore", "ls-files"] {
            let inspector = SystemGitArtifactInspector(
                locateGit: { URL(fileURLWithPath: "/opt/homebrew/bin/git") },
                run: { [toplevel = project.toplevelOutput] _, arguments, _ in
                    if arguments.contains(unanswered) { return nil }
                    return (exitCode: 0, stdout: arguments.contains("rev-parse") ? toplevel : Data())
                }
            )

            let statuses = await inspector.statuses(for: project.dirs)

            XCTAssertEqual(statuses, Dictionary(uniqueKeysWithValues: project.dirs.map { ($0.path, .failed) }), unanswered)
        }
    }

    /// Production gets exit 128 and empty stdout here: stderr is discarded, so the code alone can't say why.
    func testExit128IsNoRepositoryOnlyWithoutAnyGitEntryOnDisk() async throws {
        let base = FileManager.default.temporaryDirectory.appending(path: "pare-git128-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let plain = base.appending(path: "plain/app")
        let owned = base.appending(path: "foreign/packages/app")
        for directory in [plain, owned] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try FileManager.default.createDirectory(at: base.appending(path: "foreign/.git"), withIntermediateDirectories: true)
        let inspector = SystemGitArtifactInspector(
            locateGit: { URL(fileURLWithPath: "/Library/Developer/CommandLineTools/usr/bin/git") },
            run: { _, _, _ in (exitCode: 128, stdout: Data()) }
        )
        let inPlain = URL(fileURLWithPath: plain.path + "/node_modules")
        let inOwned = URL(fileURLWithPath: owned.path + "/node_modules")
        let missing = URL(fileURLWithPath: base.path + "/gone/node_modules")

        let statuses = await inspector.statuses(for: [inPlain, inOwned, missing])

        XCTAssertEqual(statuses[inPlain.path], .notInRepository)
        XCTAssertEqual(statuses[inOwned.path], .refused, "dubious ownership and corrupt repos answer 128 too")
        XCTAssertEqual(statuses[missing.path], .refused)
    }

    func testEmptyInputNeverLocatesGit() async {
        let located = LockedCounter()
        let inspector = SystemGitArtifactInspector(locateGit: {
            located.increment()
            return nil
        })

        let statuses = await inspector.statuses(for: [])

        XCTAssertTrue(statuses.isEmpty)
        XCTAssertEqual(located.value, 0)
    }
}

final class GitLocatorTests: XCTestCase {

    private let cltGit = "/Library/Developer/CommandLineTools/usr/bin/git"
    private let xcodeDeveloper = "/Library/Developer/Xcode-root.app/Contents/Developer"

    func testUsesCommandLineToolsGitWithoutAskingXcodeSelect() async {
        let asked = LockedCounter()
        let locator = GitLocator(
            rootControlledPath: { [cltGit] in $0 == cltGit ? $0 : nil },
            developerDirectory: {
                asked.increment()
                return nil
            }
        )

        let located = await locator.locate()

        XCTAssertEqual(located?.path, cltGit)
        XCTAssertEqual(asked.value, 0)
    }

    func testFallsBackToRootControlledSelectedDeveloperDirectory() async {
        let xcodeGit = xcodeDeveloper + "/usr/bin/git"
        let locator = GitLocator(
            rootControlledPath: { $0 == xcodeGit ? $0 : nil },
            developerDirectory: { [xcodeDeveloper] in xcodeDeveloper }
        )

        let located = await locator.locate()

        XCTAssertEqual(located?.path, xcodeGit)
    }

    func testRejectsDeveloperDirectoryGitOthersCouldReplace() async {
        let locator = GitLocator(
            rootControlledPath: { _ in nil },
            developerDirectory: { "/Applications/Xcode.app/Contents/Developer" }
        )

        let located = await locator.locate()

        XCTAssertNil(located, "a git outside a root-controlled tree must never run")
    }

    func testNeverLooksAtUsrBinShimOrSearchPath() async {
        let probed = LockedPaths()
        let locator = GitLocator(
            rootControlledPath: { path in
                probed.append(path)
                return nil
            },
            developerDirectory: { nil }
        )

        _ = await locator.locate()

        XCTAssertEqual(probed.values, [cltGit], "only developer-directory gits are candidates")
    }

    func testLaunchesTheResolvedPath() async {
        let locator = GitLocator(
            rootControlledPath: { [cltGit] in $0 == cltGit ? "/Library/Developer/CommandLineTools/real/git" : nil },
            developerDirectory: { nil }
        )

        let located = await locator.locate()

        XCTAssertEqual(located?.path, "/Library/Developer/CommandLineTools/real/git")
    }
}

final class RootControlledExecutableTests: XCTestCase {

    func testSystemBinaryIsRootControlled() {
        XCTAssertEqual(RootControlledExecutable.resolve("/bin/sh"), "/bin/sh")
    }

    func testUserOwnedExecutableIsRejected() throws {
        let tool = try makeUserTool()
        defer { try? FileManager.default.removeItem(at: tool.deletingLastPathComponent()) }

        XCTAssertNil(RootControlledExecutable.resolve(tool.path))
    }

    func testSymlinkInUserDirectoryResolvesToItsRootControlledTarget() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "pare-rootctl-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let link = directory.appending(path: "sh")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "/bin/sh")

        XCTAssertEqual(RootControlledExecutable.resolve(link.path), "/bin/sh",
                       "the resolved target is what launches, so only its chain matters")
    }

    func testMissingFileIsRejected() {
        XCTAssertNil(RootControlledExecutable.resolve("/definitely/not/here/\(UUID().uuidString)"))
    }

    private func makeUserTool() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: "pare-rootctl-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let tool = directory.appending(path: "git")
        try Data("#!/bin/sh\necho planted\n".utf8).write(to: tool)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        return tool
    }
}

final class LockedPaths: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []

    var values: [String] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func append(_ path: String) {
        lock.lock()
        storage.append(path)
        lock.unlock()
    }
}

final class ToolCommandRunnerRunTests: XCTestCase {

    func testReturnsExitCodeAndStdoutForNonZeroExit() async {
        let result = await ToolCommandRunner().run(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "printf hi; exit 3"]
        )

        XCTAssertEqual(result?.exitCode, 3)
        XCTAssertEqual(result.map { String(decoding: $0.stdout, as: UTF8.self) }, "hi")
    }

    func testEnvironmentIsAddedToInheritedEnvironment() async {
        let result = await ToolCommandRunner().run(
            executable: URL(fileURLWithPath: "/usr/bin/env"),
            arguments: [],
            environment: ["PARE_RUNNER_PROBE": "1"]
        )

        let output = result.map { String(decoding: $0.stdout, as: UTF8.self) } ?? ""
        XCTAssertTrue(output.contains("PARE_RUNNER_PROBE=1"))
        XCTAssertTrue(output.contains("PATH="), "inherited variables must survive")
    }

    func testExactEnvironmentInheritsNothing() async {
        setenv("PARE_RUNNER_INHERITED", "1", 1)
        defer { unsetenv("PARE_RUNNER_INHERITED") }

        let result = await ToolCommandRunner().run(
            executable: URL(fileURLWithPath: "/usr/bin/env"),
            arguments: [],
            exactEnvironment: ["PARE_RUNNER_PROBE": "1"]
        )

        let output = result.map { String(decoding: $0.stdout, as: UTF8.self) }
        XCTAssertEqual(output, "PARE_RUNNER_PROBE=1\n")
    }

    func testTimeoutReturnsNil() async {
        let result = await ToolCommandRunner(timeoutSeconds: 0.5).run(
            executable: URL(fileURLWithPath: "/bin/sleep"),
            arguments: ["10"]
        )

        XCTAssertNil(result)
    }
}

/// Real folders: the inspector compares real paths, so an answer about a missing folder is refused before any check.
struct GitProjectFolders {
    let top: URL
    let dirs: [URL]

    /// What `rev-parse --show-toplevel --show-prefix` prints in `top`.
    var toplevelOutput: Data { Data("\(top.path)\n\n".utf8) }

    init() throws {
        let top = URL(fileURLWithPath: NSTemporaryDirectory() + "pare_gitproject_\(UUID().uuidString)")
        self.top = top
        dirs = ["build", "dist"].map { URL(fileURLWithPath: top.path + "/" + $0) }
        for dir in dirs { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
    }

    func remove() { try? FileManager.default.removeItem(at: top) }
}

final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    func increment() {
        lock.lock()
        count += 1
        lock.unlock()
    }
}
