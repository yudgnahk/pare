import XCTest
@testable import PareCore

/// Hundreds of dependency folders in one go: what the time budgets let through, and that the rest stays on disk.
final class ManyProjectsBudgetTests: XCTestCase {

    /// Folders that must stay, whatever the budgets do.
    private struct Controls {
        let edited: URL
        let open: URL
        let unlocked: URL

        var paths: Set<String> { Set([edited, open, unlocked].map { $0.path + "/node_modules" }) }
    }

    private struct Timings {
        var label: TimeInterval = 0
        var gate: TimeInterval = 0
        var engine: TimeInterval = 0
        var git: TimeInterval = 0
    }

    private static let projectCount = 300
    private static let repositories = 3..<23
    private static let idleDays: Double = 30
    /// What may keep a folder that should pass.
    private static let ranOutReasons: Set<CleanupSkipReason> = [.activityUnknown, .gitCheckFailed, .tooLarge]

    private var root: URL!

    override func setUpWithError() throws {
        root = ScanPolicy.canonicalPathURL(FileManager.default.temporaryDirectory)
            .appending(path: "pare_many_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Measurement

    /// Prints one `MEASURE A10` line; the times are never asserted, because they depend on the machine.
    func testThreeHundredProjectsThroughLabelsAndEngine() async throws {
        let git = try await RealGit.locate()
        let fixture = try ManyProjectsFixture(
            in: root, count: Self.projectCount, idleDays: Self.idleDays, sourceFiles: Self.sourceFiles)
        let controls = try makeControls(in: fixture)
        let repositories = try fixture.projects[Self.repositories].map { try makeRepository($0, git: git) }
        var timings = Timings()

        let labels = await measureLabels(fixture, into: &timings)
        checkLabels(labels, fixture: fixture, edited: controls.edited)
        measureGate(fixture, into: &timings)

        let inspector = SampledGitInspector(repositoryFolders: Set(repositories))
        let trash = try ManyProjectsTrash(folder: root.appending(path: "trash"))
        let listing = OpenFileSnapshot(lsofFieldOutput: "p77\ncnode\nfcwd\nn\(controls.open.path)\n")
        let engine = makeEngine(fixture, trash: trash, gitInspector: inspector, openFiles: listing)
        let started = Date()
        let result = try await engine.clean(findings: fixture.dependencies.map(fixture.finding(for:)), profileName: "test")
        timings.engine = Date().timeIntervalSince(started)
        timings.git = inspector.seconds

        checkResult(result, fixture: fixture, controls: controls, trashed: trash.taken)
        checkGitProof(result, answers: inspector.gitAnswers, repositories: repositories)
        report(result, labels: labels, fixture: fixture, controls: controls, timings: timings)
    }

    // MARK: - The tail

    func testLabelsPastTheTotalBudgetAreUnknownAndCountAsActive() {
        let clock = ManyProjectsClock(step: 0.125)
        let edited = Date(timeIntervalSinceNow: -Self.idleDays * .day)
        let roots = (0..<Self.projectCount).map { "/p/project-\($0)" }

        let labels = ProjectActivityLabeler.labels(
            forRoots: roots, homeDirectory: root, now: { clock.now() }, probe: { _, _ in edited })

        let known = roots.prefix { labels[$0]?.newestEditDate != nil }
        XCTAssertFalse(known.isEmpty)
        XCTAssertLessThan(known.count, roots.count)
        XCTAssertEqual(labels.count, roots.count, "every project gets a label")
        for path in known { XCTAssertEqual(labels[path]?.isActive(now: Date()), false, path) }
        for path in roots.dropFirst(known.count) {
            XCTAssertEqual(labels[path], ProjectActivityLabel(newestEditDate: nil), path)
            XCTAssertEqual(labels[path]?.isActive(now: Date()), true, path)
        }
    }

    func testFoldersPastTheBatchBudgetStayAndANewCleanTakesMoreOfThem() async throws {
        let fixture = try ManyProjectsFixture(in: root, count: 80, idleDays: Self.idleDays, sourceFiles: { _ in 2 })
        let trash = try ManyProjectsTrash(folder: root.appending(path: "trash"))
        // Far under the 2 s of one project, so only the budget of the whole batch can run out.
        let clock = ManyProjectsClock(step: 0.25)
        let engine = makeEngine(fixture, trash: trash, now: { clock.now() })
        let folders = fixture.dependencies.map(\.path)

        let first = try await engine.clean(findings: fixture.dependencies.map(fixture.finding(for:)), profileName: "test")

        let passed = first.succeeded.map(\.originalPath)
        XCTAssertFalse(passed.isEmpty)
        XCTAssertLessThan(passed.count, folders.count)
        XCTAssertEqual(passed, Array(folders.prefix(passed.count)), "only the tail stays")
        XCTAssertEqual(trash.taken, passed)
        XCTAssertEqual(first.skipped.map(\.path), Array(folders.dropFirst(passed.count)))
        XCTAssertEqual(Set(first.skipped.map { CleanupSkipReason($0.error) }), [.activityUnknown])
        for path in folders.dropFirst(passed.count) { XCTAssertTrue(FileManager.default.fileExists(atPath: path), path) }

        let rest = first.skipped.map { fixture.finding(for: URL(fileURLWithPath: $0.path)) }
        let second = try await engine.clean(findings: rest, profileName: "test")

        XCTAssertFalse(second.succeeded.isEmpty, "each clean has its own budget")
        XCTAssertEqual(trash.taken, passed + second.succeeded.map(\.originalPath))
    }

    // MARK: - Checks

    private func checkLabels(_ labels: [String: ProjectActivityLabel], fixture: ManyProjectsFixture, edited: URL) {
        XCTAssertEqual(labels.count, fixture.projects.count)
        XCTAssertEqual(labels[edited.path]?.isActive(now: Date()), true, "edited today")
        for project in fixture.projects where project != edited {
            guard let date = labels[project.path]?.newestEditDate else { continue }
            XCTAssertEqual(date.timeIntervalSince(fixture.idleSince), 0, accuracy: 1, project.path)
        }
    }

    private func checkResult(
        _ result: CleanupResult, fixture: ManyProjectsFixture, controls: Controls, trashed: [String]
    ) {
        let passed = result.succeeded.map(\.originalPath)
        XCTAssertEqual(trashed, passed, "nothing moves without being reported")
        XCTAssertEqual(Set(passed).union(result.skipped.map(\.path)), Set(fixture.dependencies.map(\.path)))
        XCTAssertEqual(passed.count + result.skipped.count, fixture.projects.count)
        XCTAssertTrue(controls.paths.isDisjoint(with: passed), "edited, open and without a lockfile")
        for item in result.skipped {
            XCTAssertTrue(FileManager.default.fileExists(atPath: item.path), item.path)
            let isOpen = item.path == controls.open.path + "/node_modules"
            let isEdited = item.path == controls.edited.path + "/node_modules"
            let isUnlocked = item.path == controls.unlocked.path + "/node_modules"
            let own: Set<CleanupSkipReason> = isOpen ? [.inUse] : isEdited ? [.tooRecent] : isUnlocked ? [.noLongerSafe] : []
            let allowed = Self.ranOutReasons.union(own)
            XCTAssertTrue(CleanupSkipReason(item.error).map(allowed.contains) ?? false, item.reason)
        }
    }

    /// A folder in a repository goes only on git's word, and git running out of time is never blamed on the user.
    private func checkGitProof(_ result: CleanupResult, answers: [String: GitArtifactStatus], repositories: [String]) {
        let passed = Set(result.succeeded.map(\.originalPath))
        let blamed = Set(result.skipped.filter { CleanupSkipReason($0.error) == .notIgnoredByGit }.map(\.path))
        for path in repositories {
            let answer = answers[path]
            XCTAssertTrue(answer == .ignoredUntracked || answer == .failed, "\(path): \(String(describing: answer))")
            if passed.contains(path) { XCTAssertEqual(answer, .ignoredUntracked, path) }
            XCTAssertFalse(blamed.contains(path), path)
        }
    }

    // MARK: - Steps

    private func measureLabels(
        _ fixture: ManyProjectsFixture, into timings: inout Timings
    ) async -> [String: ProjectActivityLabel] {
        let roots = fixture.projects.map(\.path)
        let home: URL = root.appending(path: "home")
        let started = Date()
        // As after a scan: detached, at utility priority.
        let labels = await Task.detached(priority: .utility) {
            ProjectActivityLabeler.labels(forRoots: roots, homeDirectory: home)
        }.value
        timings.label = Date().timeIntervalSince(started)
        return labels
    }

    /// The call whose time the engine counts against its budget of 30 s, on its own.
    private func measureGate(_ fixture: ManyProjectsFixture, into timings: inout Timings) {
        let started = Date()
        for dependency in fixture.dependencies {
            _ = ScanPolicy.isReclaimableProjectDependency(
                dependency, registeredRootPaths: [fixture.folder.path], tier: .comfortable, now: Date())
        }
        timings.gate = Date().timeIntervalSince(started)
    }

    private func report(
        _ result: CleanupResult, labels: [String: ProjectActivityLabel], fixture: ManyProjectsFixture,
        controls: Controls, timings: Timings
    ) {
        let ranOut = result.skipped.filter { !controls.paths.contains($0.path) }
        let noAnswer = ranOut.filter { CleanupSkipReason($0.error) == .gitCheckFailed }.count
        let fields = [
            "projects=\(fixture.projects.count)", "source_files=\(fixture.sourceFileCount)",
            "label_s=\(seconds(timings.label))", "labelled=\(labels.values.filter { $0.newestEditDate != nil }.count)",
            "gate_s=\(seconds(timings.gate))", "engine_s=\(seconds(timings.engine))",
            "passed=\(result.succeeded.count)", "must_stay=\(controls.paths.count)",
            "ran_out=\(ranOut.count - noAnswer)", "git_no_answer=\(noAnswer)",
            "git_repos=\(Self.repositories.count)", "git_s=\(seconds(timings.git))",
        ]
        print("MEASURE A10 " + fields.joined(separator: " "))
    }

    private func seconds(_ value: TimeInterval) -> String { String(format: "%.3f", value) }

    // MARK: - Fixture

    /// 200 small projects, 90 with 120 source files and 10 with 1,000.
    private static func sourceFiles(_ index: Int) -> Int {
        if index % 30 == 29 { return 1_000 }
        return index % 10 < 3 ? 120 : 8
    }

    private func makeControls(in fixture: ManyProjectsFixture) throws -> Controls {
        let controls = Controls(edited: fixture.projects[0], open: fixture.projects[1], unlocked: fixture.projects[2])
        try ManyProjectsFixture.makeFile(controls.edited.path + "/src/today.txt", modified: Date())
        try FileManager.default.removeItem(atPath: controls.unlocked.path + "/" + ManyProjectsFixture.lockfile)
        return controls
    }

    /// Returns the path of the ignored `node_modules`.
    private func makeRepository(_ project: URL, git: URL) throws -> String {
        let process = Process()
        process.executableURL = git
        process.arguments = ["-C", project.path, "init", "-q"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "git init")
        let ignore = project.appending(path: ".gitignore")
        try Data("node_modules/\n".utf8).write(to: ignore)
        let idle = Date(timeIntervalSinceNow: -Self.idleDays * .day)
        try FileManager.default.setAttributes([.modificationDate: idle], ofItemAtPath: ignore.path)
        return project.path + "/node_modules"
    }

    private func makeEngine(
        _ fixture: ManyProjectsFixture, trash: ManyProjectsTrash,
        gitInspector: any GitArtifactInspecting = StubGitInspector(status: .notInRepository),
        openFiles: OpenFileSnapshot = .nothingOpen, now: @escaping @Sendable () -> Date = { Date() }
    ) -> CleanupEngine {
        let folder = fixture.folder.path
        return CleanupEngineFixture.make(
            store: CleanupTransactionStore(directory: root.appending(path: "store")),
            projectRootsProvider: { [folder] },
            exclusionsProvider: { .empty },
            now: now,
            trashItem: { try trash.take($0) },
            gitInspector: gitInspector,
            openFiles: CountingSnapshotProvider(snapshot: openFiles),
            freeSpace: FixedVolumeFreeSpace.tier(.comfortable)
        )
    }
}
