import XCTest
@testable import PareCore

/// DerivedData is one item per project and shared cache, held while Xcode or a build runs; archives are one item each.
final class XcodeFolderTests: XCTestCase {

    private static let hash = "-abcdefghijklmnopqrstuvwxyzab"
    private static let shop = "Shop" + hash
    private static let derivedData = "Library/Developer/Xcode/DerivedData/"
    private static let archives = "Library/Developer/Xcode/Archives/"
    private static let xcodebuild = "/Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild"

    private var root: URL!
    private var home: URL { root.appending(path: "home") }

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: "/private/tmp/XcodeFolder-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appending(path: "Trash"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - DerivedData rule

    func testOneFindingPerProjectAndSharedCacheWithTheFullSize() async throws {
        let files = [
            "Build/Products/Debug/Shop.app/Contents/MacOS/Shop", "Build/Products/Debug/.hidden", "Logs/Build/a.xcactivitylog",
        ].map { Self.derivedData + Self.shop + "/" + $0 }
        let written = try files.map { try write($0) }
        try write(Self.derivedData + "Other\(Self.hash)/info.plist")
        try write(Self.derivedData + "ModuleCache.noindex/1A2B/Swift.pcm")
        try write(Self.derivedData + "loose.txt")

        let report = await scan(XcodeDerivedDataRule())

        XCTAssertEqual(report.findings.map(\.path), ["ModuleCache.noindex", "Other\(Self.hash)", Self.shop].map {
            home.appending(path: Self.derivedData + $0).path
        })
        XCTAssertTrue(report.findings.allSatisfy { $0.riskLevel == .safe && $0.isSizeComplete })
        let project = try XCTUnwrap(report.findings.last)
        XCTAssertEqual(project.sizeBytes, written.reduce(0) { $0 + FileSystemUtils.fileSize(url: $1) })
        XCTAssertEqual(project.reason, "Xcode build files of Shop (rebuilt on next build)")
        XCTAssertEqual(report.summaries.map(\.fileCount), [3])
        XCTAssertEqual(report.totalReclaimableBytes, report.findings.reduce(0) { $0 + $1.sizeBytes })
        XCTAssertTrue(report.incompleteRules.isEmpty)
    }

    func testFolderNamesXcodeDoesNotGiveNeedReview() async throws {
        let cases: [(name: String, kind: ScanPolicy.DerivedDataFolder)] = [
            ("My_App-2\(Self.hash)", .project(name: "My_App-2")),
            ("ModuleCache.noindex", .sharedCache),
            ("SDKStatCaches.noindex", .sharedCache),
            ("ModuleCache", .sharedCache),
            ("SymbolCache.noindex", .sharedCache),
            ("CompilationCache.noindex", .sharedCache),
            ("Notes.noindex", .unknown),
            ("my notes", .unknown),
            ("Shop-abc", .unknown),
            (Self.hash, .unknown),
        ]
        for testCase in cases {
            XCTAssertEqual(ScanPolicy.DerivedDataFolder(folderName: testCase.name), testCase.kind, testCase.name)
        }
        try write(Self.derivedData + "my notes/a.txt")
        try write(Self.derivedData + "Notes.noindex/a.txt")

        let findings = await scan(XcodeDerivedDataRule()).findings

        XCTAssertEqual(findings.map(\.riskLevel), [.review, .review])
        XCTAssertTrue(findings.allSatisfy { $0.reason == "May be your own folder, not Xcode's" })
    }

    func testAFolderXcodeDidNotMakeIsAPossibleOnlyCopyAndNeedsItsOwnTick() async throws {
        let notes = try write(Self.derivedData + "my notes/a.txt").deletingLastPathComponent()
        try write(Self.derivedData + Self.shop + "/a")
        let findings = await scan(XcodeDerivedDataRule()).findings
        XCTAssertEqual(findings.filter(\.mayBeOnlyCopy).map(\.path), [notes.path])

        let deep = try await makeEngine().deepClean(findings: findings, profileName: "test", confirmed: true)

        XCTAssertEqual(deep.succeeded.map(\.originalPath), [home.appending(path: Self.derivedData + Self.shop).path])
        XCTAssertTrue(FileManager.default.fileExists(atPath: notes.path))
        let ticked = try await makeEngine().clean(findings: findings.filter(\.mayBeOnlyCopy), profileName: "test")
        XCTAssertEqual(ticked.succeeded.map(\.originalPath), [notes.path], "\(ticked.skipped)")
    }

    func testOnlyXcodeFoldersNobodyCanRebuildGetANote() {
        let cases: [(path: String, hasNote: Bool)] = [
            (Self.derivedData + "my notes", true),
            (Self.derivedData + "my notes/inner", true),
            (Self.archives + "2026-01-01/Shop.xcarchive", true),
            (Self.derivedData + Self.shop, false),
            (Self.derivedData + "ModuleCache.noindex", false),
            ("Library/Developer/Xcode/DerivedData", false),
            ("Library/Caches/my notes", false),
        ]
        for testCase in cases {
            let path = home.appending(path: testCase.path).path
            XCTAssertEqual(ScanPolicy.xcodeOnlyCopyNote(forPath: path) != nil, testCase.hasNote, testCase.path)
        }
    }

    /// `login` and `session` are names of user data elsewhere; here they are only a project's name.
    func testProjectsAndArchivesNamedLikeUserDataAreOfferedAndCleaned() async throws {
        let project = try write(Self.derivedData + "LoginDemo\(Self.hash)/a").deletingLastPathComponent()
        let archive = try write(Self.archives + "2026-01-01/SessionKit.xcarchive/Info.plist").deletingLastPathComponent()

        let projects = await scan(XcodeDerivedDataRule()).findings
        let archives = await scan(XcodeArchivesRule()).findings

        XCTAssertEqual(projects.map(\.riskLevel), [.safe])
        XCTAssertEqual(archives.map(\.riskLevel), [.review])
        let result = try await makeEngine().clean(findings: projects + archives, profileName: "test")
        XCTAssertEqual(result.succeeded.map(\.originalPath), [project.path, archive.path], "\(result.skipped)")
    }

    func testARealUserStoreInsideAProjectNamedLikeUserDataKeepsIt() async throws {
        let store = try write(Self.derivedData + "LoginDemo\(Self.hash)/Build/Cookies")
        let findings = await scan(XcodeDerivedDataRule()).findings

        let result = try await makeEngine().clean(findings: findings, profileName: "test")

        guard case .holdsProtectedContent = try XCTUnwrap(result.skipped.first).error else { return XCTFail("\(result.skipped)") }
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.path))
    }

    func testOnlyWholeXcodeFoldersAreCleanableByPlace() throws {
        let inner = try write(Self.derivedData + "LoginDemo\(Self.hash)/Build/a").deletingLastPathComponent()
        let loose = try write(Self.derivedData + "Login Data")
        let archive = try write(Self.archives + "2026-01-01/History.xcarchive/Info.plist").deletingLastPathComponent()
        let cases: [(url: URL, isCleanable: Bool)] = [
            (inner.deletingLastPathComponent(), true),
            (archive, true),
            (inner, false),
            (loose, false),
            (inner.deletingLastPathComponent().deletingLastPathComponent(), false),
            (archive.deletingLastPathComponent(), false),
        ]
        for testCase in cases {
            XCTAssertEqual(ScanPolicy.isCleanableXcodeFolder(testCase.url, home: home), testCase.isCleanable, testCase.url.path)
        }
        XCTAssertFalse(ScanPolicy.isCleanableXcodeFolder(archive, home: root.appending(path: "other")))
    }

    func testFoldersTheEngineAlwaysRefusesAreSizeOnlyAndLinksAreLeftOut() async throws {
        let refused = [
            try write(Self.derivedData + "backup-2.0\(Self.hash)/a").deletingLastPathComponent(),
            try write(Self.archives + "2026-01-01/backup-2.0.xcarchive/a").deletingLastPathComponent(),
        ]
        try write("Elsewhere/a")
        try FileManager.default.createSymbolicLink(
            at: home.appending(path: Self.derivedData + "Linked\(Self.hash)"),
            withDestinationURL: home.appending(path: "Elsewhere"))

        let findings = await scan(XcodeDerivedDataRule()).findings + scan(XcodeArchivesRule()).findings

        XCTAssertEqual(findings.map(\.path), refused.map(\.path))
        XCTAssertTrue(findings.allSatisfy { $0.riskLevel == .advanced && $0.sizeBytes > 0 })
        let labelledReview = refused.map { finding($0, .review) }
        let result = try await makeEngine().clean(findings: labelledReview, profileName: "test")
        XCTAssertTrue(result.succeeded.isEmpty, "the size-only label matches what the engine does")
    }

    func testMissingLinkedAndUnreadableRoots() async throws {
        let missing = await scan(XcodeDerivedDataRule())
        XCTAssertTrue(missing.findings.isEmpty && missing.incompleteRules.isEmpty)

        let project = try write("Elsewhere/\(Self.shop)/a").deletingLastPathComponent()
        let folder = home.appending(path: "Library/Developer/Xcode/DerivedData")
        try FileManager.default.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: project.deletingLastPathComponent())
        let linked = await scan(XcodeDerivedDataRule())
        XCTAssertTrue(linked.findings.isEmpty && linked.incompleteRules.isEmpty)

        try FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        let unreadable = await scan(XcodeDerivedDataRule())
        XCTAssertEqual(unreadable.incompleteRules.map(\.message), ["Couldn't read Xcode's DerivedData folder."])
    }

    // MARK: - Xcode running

    func testActivityNamesWhatIsRunning() {
        let xcode = [RunningApp(bundleIdentifier: "com.apple.dt.Xcode", name: "Xcode")]
        let service = "/Applications/Xcode.app/Contents/SharedFrameworks/X.bundle/Contents/MacOS/"
        let cases: [(name: String, apps: [RunningApp], executables: [String]?, activity: XcodeActivity?)] = [
            ("app list", xcode, [], .appRunning),
            ("app list without a process list", xcode, nil, .appRunning),
            ("beta by path", [], ["/Applications/Xcode-beta.app/Contents/MacOS/Xcode"], .appRunning),
            ("xcodebuild", [], [Self.xcodebuild], .buildRunning),
            ("old build service", [], [service + "XCBBuildService"], .buildRunning),
            ("new build service", [], [service + "SWBBuildService"], .buildRunning),
            ("no process list", [], nil, .unknown),
            ("other programs", [], ["/usr/bin/swift", "/opt/xcodebuild-helper", "/opt/xcodes"], nil),
        ]
        for testCase in cases {
            XCTAssertEqual(XcodeActivity.current(runningApps: testCase.apps, executables: testCase.executables),
                           testCase.activity, testCase.name)
        }
        XCTAssertTrue(XcodeActivity.allCases.allSatisfy { $0.openHolder.contains("Xcode") })
    }

    func testNothingInDerivedDataGoesWhileXcodeOrABuildRuns() async throws {
        let project = try write(Self.derivedData + Self.shop + "/info.plist").deletingLastPathComponent()
        let shared = try write(Self.derivedData + "ModuleCache.noindex/a.pcm").deletingLastPathComponent()
        let inner = try write(Self.derivedData + Self.shop + "/Build/a.o")
        let findings = [project, shared, inner].map { finding($0, .safe) }
        let xcode = [RunningApp(bundleIdentifier: "com.apple.dt.Xcode", name: "Xcode")]
        let cases: [(apps: [RunningApp], executables: [[String]?], reason: String, card: String?)] = [
            (xcode, [[]], "in use by Xcode; quit Xcode first", "3 items skipped: quit Xcode first."),
            ([], [[Self.xcodebuild]], "in use by an Xcode build; let it finish first",
             "3 items skipped: let the Xcode build finish first."),
            ([], [nil], "Xcode, possibly", nil),
        ]
        for testCase in cases {
            // No file is open: the running program alone must hold the folders back.
            let result = try await makeEngine(running: testCase.apps, executables: testCase.executables)
                .clean(findings: findings, profileName: "test")

            XCTAssertTrue(result.succeeded.isEmpty, testCase.reason)
            XCTAssertEqual(result.skipped.count, 3)
            XCTAssertTrue(result.skipped.allSatisfy { $0.reason.contains(testCase.reason) }, "\(result.skipped)")
            XCTAssertEqual(RunningAppSkipSummary.message(for: result.skipped), testCase.card)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: inner.path))
    }

    func testABuildThatStartsDuringTheCheckKeepsTheFolder() async throws {
        let project = try write(Self.derivedData + Self.shop + "/info.plist").deletingLastPathComponent()

        let result = try await makeEngine(executables: [[], [Self.xcodebuild]])
            .clean(findings: [finding(project, .safe)], profileName: "test")

        XCTAssertTrue(result.succeeded.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: project.path))
    }

    func testAnOpenFileKeepsOnlyItsProject() async throws {
        let log = try write(Self.derivedData + Self.shop + "/Logs/a")
        let other = try write(Self.derivedData + "Other\(Self.hash)/a").deletingLastPathComponent()
        let snapshot = OpenFileSnapshot(lsofFieldOutput: "p9\ncShop\nn\(log.path)\n")

        let result = try await makeEngine(snapshot: snapshot)
            .clean(findings: await scan(XcodeDerivedDataRule()).findings, profileName: "test")

        XCTAssertEqual(result.succeeded.map(\.originalPath), [other.path])
        XCTAssertTrue(result.skipped.first?.reason.contains("Shop (pid 9)") == true, "\(result.skipped)")
    }

    // MARK: - Cleaning DerivedData

    func testAWholeProjectIsOneTrashItemAndComesBack() async throws {
        let file = try write(Self.derivedData + Self.shop + "/Build/Products/Shop.app/Contents/x")
        let findings = await scan(XcodeDerivedDataRule()).findings
        let engine = makeEngine()

        let result = try await engine.clean(findings: findings, profileName: "test", deletesCachesPermanently: true)

        XCTAssertEqual(result.succeeded.map(\.route), [.trash], "\(result.skipped)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        let outcome = await engine.restore(transaction: try XCTUnwrap(result.transaction))
        XCTAssertEqual(outcome.failed, [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testAPerFileRecordFromAnOlderVersionStillRestoresAndIsNotRegrowth() async throws {
        let trashed = root.appending(path: "Trash/a.o")
        try Data("x".utf8).write(to: trashed)
        let file = home.appending(path: Self.derivedData + Self.shop + "/Build/a.o")
        let item = CleanupItem(finding: finding(file, .safe), trashedPath: trashed.path, route: .trash)
        let record = CleanupTransaction(profileName: "test", isDryRun: false, items: [item])
        _ = await makeEngine().restore(transaction: record)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))

        let project = home.appending(path: Self.derivedData + Self.shop)
        let cases: [(cleaned: URL, risk: RiskLevel)] = [(file, .safe), (project, .review)]
        for testCase in cases {
            let past = CleanupTransaction(profileName: "test", isDryRun: false, items: [
                CleanupItem(finding: finding(testCase.cleaned, .safe), trashedPath: nil, route: .trash),
            ])
            let detector = RegrowthDetector(history: { [past] }, now: { Date() })
            let findings = await scan(XcodeDerivedDataRule(), regrowth: detector).findings
            XCTAssertEqual(findings.map(\.riskLevel), [testCase.risk], testCase.cleaned.lastPathComponent)
        }
    }

    func testExclusionsInsideAProjectKeepTheWholeProject() async throws {
        let kept = try write(Self.derivedData + Self.shop + "/Build/a.o")
        let hidden = try write(Self.derivedData + "Other\(Self.hash)/a").deletingLastPathComponent()
        let exclusions = ExclusionList(entries: [
            ExclusionEntry(path: kept.path, matchType: .exact), ExclusionEntry(path: hidden.path),
        ])

        let offered = await scan(XcodeDerivedDataRule(), exclusions: exclusions).findings
        XCTAssertEqual(offered.map(\.path), [])

        // Excluded after the scan.
        let project = finding(home.appending(path: Self.derivedData + Self.shop), .safe)
        let result = try await makeEngine(exclusions: exclusions).clean(findings: [project], profileName: "test")

        guard case .excludedByUser = try XCTUnwrap(result.skipped.first).error else { return XCTFail("\(result.skipped)") }
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path))
    }

    // MARK: - Recent builds

    func testARecentBuildIsHotAndAnOldOneIsNot() throws {
        let fresh = try makeProject("Fresh", logAgeDays: 0)
        let old = try makeProject("Old", logAgeDays: 40)
        let archive = try write(Self.archives + "2026-01-01/Shop.xcarchive/Info.plist").deletingLastPathComponent()

        let labels = CacheActivityLabeler.labels(
            for: [finding(fresh, .safe), finding(old, .safe), finding(archive, .review)], home: home)

        XCTAssertEqual(labels[fresh.path]?.activity, .hot, "a new build log changes Logs/Build, two levels down")
        XCTAssertEqual(labels[old.path]?.activity, .cold)
        XCTAssertNil(labels[archive.path], "an archive is never rebuilt, so it gets no cache label")
    }

    func testDerivedDataIsLabelledFirstAndCountsAsRecentWithoutAnAnswer() throws {
        let old = try makeProject("Old", logAgeDays: 40)
        let cache = try write("Library/Caches/com.acme.app/blob").deletingLastPathComponent()
        let findings = [
            ScanFinding(category: .userCaches, riskLevel: .safe, reason: "test", path: cache.path, sizeBytes: 9_999_999,
                        lastUsed: nil, confidence: 1),
            finding(old, .safe),
        ]

        let outOfTime = CacheActivityLabeler.labels(for: findings, home: home, budgetSeconds: 0)
        let cutShort = CacheActivityLabeler.labels(for: findings, home: home, maxEntries: 1)

        for labels in [outOfTime, cutShort] {
            XCTAssertEqual(labels[old.path], CacheActivityLabel(activity: .hot, newestEntryDate: nil, isComplete: false))
            XCTAssertEqual(labels[old.path]?.text(now: Date()), "Last write unknown")
        }
        XCTAssertNil(outOfTime[cache.path], "other caches stay unlabelled when time runs out")
    }

    // MARK: - Archives

    func testEachArchiveIsOneReviewItemWhateverItsFolder() async throws {
        let paths = ["2026-01-01/Shop 01-01-26, 10.00.xcarchive", "Old/2025-01-01/App.xcarchive", "Direct.xcarchive"]
            .map { Self.archives + $0 }
        for path in paths {
            try write(path + "/Info.plist")
            try write(path + "/dSYMs/Nested.xcarchive/x")
        }
        try write(Self.archives + "2026-01-01/notes.txt")
        try write(Self.archives + "a/b/c/TooDeep.xcarchive/Info.plist")

        let findings = await scan(XcodeArchivesRule()).findings

        XCTAssertEqual(Set(findings.map(\.path)), Set(paths.map { home.appending(path: $0).path }))
        XCTAssertEqual(findings.count, paths.count)
        XCTAssertTrue(findings.allSatisfy { $0.riskLevel == .review && $0.reason.contains("only copy") })
        for finding in findings {
            XCTAssertEqual(finding.sizeBytes, FileSystemUtils.directorySize(url: URL(fileURLWithPath: finding.path)))
        }
    }

    func testAnArchiveLabelledSafeIsRefusedAndAReviewedOneGoesToTheTrash() async throws {
        // A name like this is source, not a sign-in; the walk must not refuse it.
        let dwarf = try write(Self.archives + "2026-01-01/Shop.xcarchive/dSYMs/LoginKit.framework.dSYM/Contents/x")
        let archive = home.appending(path: Self.archives + "2026-01-01/Shop.xcarchive")

        let safe = try await makeEngine().clean(findings: [finding(archive, .safe)], profileName: "test")
        guard case .reviewRequired = try XCTUnwrap(safe.skipped.first).error else { return XCTFail("\(safe.skipped)") }
        XCTAssertTrue(safe.skipped[0].reason.contains("only copy"), safe.skipped[0].reason)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dwarf.path))

        let deep = try await makeEngine().deepClean(findings: [finding(archive, .review)], profileName: "test", confirmed: true)
        XCTAssertTrue(deep.succeeded.isEmpty, "a possible only copy needs its own tick")
        XCTAssertTrue(FileManager.default.fileExists(atPath: dwarf.path))

        let reviewed = try await makeEngine()
            .clean(findings: [finding(archive, .review)], profileName: "test", deletesCachesPermanently: true)
        XCTAssertEqual(reviewed.succeeded.map(\.route), [.trash], "\(reviewed.skipped)")
    }

    func testARealUserStoreInsideAnArchiveKeepsIt() throws {
        let archive = home.appending(path: Self.archives + "2026-01-01/Shop.xcarchive")
        try write(Self.archives + "2026-01-01/Shop.xcarchive/Products/Shop.app/Contents/Cookies")

        XCTAssertEqual(ScanPolicy.directorySensitiveContent(under: archive, home: home), .found)
    }

    // MARK: - Locations and rows

    func testLocationsMatchOnlyXcodesOwnFoldersInThisHome() {
        let cases: [(path: String, isDerivedData: Bool, isArchive: Bool)] = [
            ("Library/Developer/Xcode/DerivedData", true, false),
            (Self.derivedData + Self.shop + "/Build", true, false),
            ("library/developer/xcode/deriveddata/x", true, false),
            ("Library/Developer/Xcode/DerivedData-old/x", false, false),
            ("Library/Developer/Xcode", false, false),
            ("Projects/app/DerivedData/x", false, false),
            (Self.archives + "2026-01-01/Shop.xcarchive", false, true),
            (Self.archives + "2026-01-01/Shop.xcarchive/dSYMs", false, false),
            (Self.archives + "2026-01-01", false, false),
            ("Library/Developer/Xcode/Archives", false, false),
            ("Projects/Shop.xcarchive", false, false),
        ]
        for testCase in cases {
            let url = home.appending(path: testCase.path)
            XCTAssertEqual(ScanPolicy.isXcodeDerivedData(url, home: home), testCase.isDerivedData, testCase.path)
            XCTAssertEqual(ScanPolicy.isXcodeArchive(url, home: home), testCase.isArchive, testCase.path)
            XCTAssertFalse(ScanPolicy.isXcodeDerivedData(url, home: root.appending(path: "other")), testCase.path)
        }
    }

    func testEveryProjectAndArchiveGetsItsOwnRow() {
        // `sourceApp` knows owners only below the real home.
        let base = FileManager.default.homeDirectoryForCurrentUser.path + "/"
        let archive = base + Self.archives + "2026-01-01/Shop 01-01-26, 10.00.xcarchive"
        let cases: [(path: String, row: String)] = [
            (base + Self.derivedData + Self.shop, base + Self.derivedData + Self.shop),
            (base + Self.derivedData + Self.shop + "/Build/a.o", base + Self.derivedData + Self.shop),
            (base + Self.derivedData + "ModuleCache.noindex", base + Self.derivedData + "ModuleCache.noindex"),
            (base + "Library/Developer/Xcode/DerivedData", base + "Library/Developer/Xcode/DerivedData"),
            (archive, archive),
        ]
        for testCase in cases {
            XCTAssertEqual(FolderRollup.rollupFolderPath(for: testCase.path), testCase.row, testCase.path)
            XCTAssertEqual(ScanReportAnnotator.sourceApp(forPath: testCase.row), "Xcode", testCase.path)
        }
    }

    // MARK: - Helpers

    @discardableResult
    private func write(_ relative: String) throws -> URL {
        let file = home.appending(path: relative)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x42, count: 2048).write(to: file)
        return file
    }

    /// A project whose folders are all 40 days old, except `Logs/Build`, which every build writes into.
    private func makeProject(_ name: String, logAgeDays: Double) throws -> URL {
        let project = home.appending(path: Self.derivedData + name + Self.hash)
        let log = try write(Self.derivedData + name + Self.hash + "/Logs/Build/a.xcactivitylog")
        let ages = [(log, logAgeDays), (log.deletingLastPathComponent(), logAgeDays),
                    (project.appending(path: "Logs"), 40), (project, 40)]
        for (url, days) in ages {
            try FileManager.default.setAttributes(
                [.modificationDate: Date().addingTimeInterval(-days * 86_400)], ofItemAtPath: url.path)
        }
        return project
    }

    private func scan(
        _ rule: any ScanRule, exclusions: ExclusionList = .empty, regrowth: RegrowthDetector? = nil
    ) async -> ScanReport {
        await ScanRunner(
            environment: ScanEnvironment(homeDirectory: home), exclusionList: exclusions, regrowth: regrowth
        ).run(rules: [rule])
    }

    private func finding(_ url: URL, _ risk: RiskLevel) -> ScanFinding {
        ScanFinding(category: .developerBuildArtifacts, riskLevel: risk, reason: "test", path: url.path,
                    sizeBytes: 2048, lastUsed: nil, confidence: 1)
    }

    private func makeEngine(
        snapshot: OpenFileSnapshot = .nothingOpen, running: [RunningApp] = [], executables: [[String]?] = [[]],
        exclusions: ExclusionList = .empty
    ) -> CleanupEngine {
        let trash = root.appending(path: "Trash")
        return CleanupEngineFixture.make(
            store: CleanupTransactionStore(directory: root.appending(path: "store")),
            projectRootsProvider: { [] },
            exclusionsProvider: { exclusions },
            trashItem: { url in
                let destination = trash.appending(path: UUID().uuidString)
                try FileManager.default.moveItem(at: url, to: destination)
                return destination
            },
            openFiles: CountingSnapshotProvider(snapshot: snapshot),
            runningApps: FixedRunningAppsList(apps: running),
            runningExecutables: SequencedExecutables(executables),
            homeDirectory: home
        )
    }
}

/// One process list per call; the last one repeats.
private final class SequencedExecutables: RunningExecutablesProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var lists: [[String]?]

    init(_ lists: [[String]?]) {
        self.lists = lists
    }

    func runningExecutablePaths() async -> [String]? {
        lock.withLock { lists.count > 1 ? lists.removeFirst() : lists[0] }
    }
}
