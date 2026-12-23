import XCTest
@testable import PareCore

/// `CleanupEngine` proves again, at cleanup time, that an installed app is an old copy before it goes to the Trash.
final class OldAppCopyCleanupTests: XCTestCase {
    private var root: URL!
    private var apps: URL { root.appending(path: "Applications") }
    private var homeApps: URL { root.appending(path: "home/Applications") }

    override func setUpWithError() throws {
        root = ScanPolicy.canonicalPathURL(FileManager.default.temporaryDirectory)
            .appending(path: "pare_old_apps_\(UUID().uuidString)")
        for folder in [apps, homeApps, root.appending(path: "Trash")] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Trash route

    func testAnOldCopyGoesToTheTrashEvenWhenCachesAreDeletedForGood() async throws {
        let old = try AppBundleFixture.make(in: homeApps, name: "Old", version: "1.0")
        let new = try AppBundleFixture.make(in: apps, name: "New", version: "2.0")

        for category in [ScanCategory.applications, .developerPackageCaches] {
            let dryRun = try await engine().clean(
                findings: [finding(old, category: category)], profileName: "test", dryRun: true, deletesCachesPermanently: true
            )
            XCTAssertEqual(dryRun.succeeded.map(\.route), [.trash], category.rawValue)
        }
        let result = try await engine()
            .quickClean(findings: [finding(old)], profileName: "test", deletesCachesPermanently: true)

        XCTAssertEqual(result.succeeded.map(\.route), [.trash], "\(result.skipped.map(\.reason))")
        let trashed = try XCTUnwrap(result.succeeded.first?.trashedPath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: trashed + "/Contents/Info.plist"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: new.path))
    }

    func testAnOldVersionFolderGoesToTheTrashEvenWhenCachesAreDeletedForGood() async throws {
        let home = root.appending(path: "home")
        let versions = home.appending(path: ".tool/versions")
        // Version folders count only below a home that holds `Library`.
        try FileManager.default.createDirectory(at: home.appending(path: "Library"), withIntermediateDirectories: true)
        for version in ["1.0.0", "1.1.0", "1.2.0"] {
            let program = versions.appending(path: "\(version)/tool")
            try FileManager.default.createDirectory(at: program.deletingLastPathComponent(), withIntermediateDirectories: true)
            try MachOFixture.header(fileType: 2).write(to: program)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        }
        let findings = await VersionSiblingsRule(runningExecutables: FixedRunningExecutables(paths: []))
            .customScan(environment: ScanEnvironment(homeDirectory: home, systemApplicationDirectories: [],
                                                     systemCommandDirectories: [])) ?? []

        let result = try await engine().quickClean(findings: findings, profileName: "test", deletesCachesPermanently: true)

        XCTAssertEqual(result.succeeded.map(\.originalPath), [versions.appending(path: "1.0.0").path])
        XCTAssertEqual(result.succeeded.map(\.route), [.trash], "\(result.skipped.map(\.reason))")
    }

    func testTheNewestCopyIsRefusedOnceItIsTheOnlyOneLeft() async throws {
        let old = try AppBundleFixture.make(in: apps, name: "Old", version: "1.0")
        let new = try AppBundleFixture.make(in: apps, name: "New", version: "2.0")

        let result = try await engine().clean(findings: [finding(old), finding(new)], profileName: "test")

        XCTAssertEqual(result.succeeded.map(\.originalPath), [old.path])
        assertKept(result, .noNewerCopy, "newest copy")
        XCTAssertTrue(FileManager.default.fileExists(atPath: new.path))
    }

    // MARK: - Refusals

    func testEveryFailedProofRefuses() async throws {
        let translocated = "/private/var/folders/x/T/AppTranslocation/ABC/d/Old.app/Contents/MacOS/tool"
        let cases: [(name: String, old: AppBundleFixture.Info, new: AppBundleFixture.Info?, running: [String]?, refusal: OldAppCopyRefusal)] = [
            ("no other copy", .init(build: "1.0"), nil, [], .noNewerCopy),
            ("another app", .init(build: "1.0"), .init(id: "com.example.other", build: "2.0"), [], .noNewerCopy),
            ("equal version", .init(build: "2.0"), .init(build: "2.0.0"), [], .noNewerCopy),
            ("older copy only", .init(build: "2.0"), .init(build: "1.0"), [], .noNewerCopy),
            ("versions disagree", .init(short: "3.0", build: "1"), .init(short: "2.0", build: "2"), [], .noNewerCopy),
            ("same short version", .init(short: "2.0", build: "1"), .init(short: "2.0", build: "2"), [], .noNewerCopy),
            ("missing build number", .init(short: "1.0", build: nil), .init(build: "2.0"), [], .versionUnreadable),
            ("missing short version", .init(short: nil, build: "1"), .init(build: "2.0"), [], .versionUnreadable),
            ("git hash as build", .init(short: "1.0", build: "5b62581"), .init(build: "2.0"), [], .versionUnreadable),
            ("newer version unreadable", .init(build: "1.0"), .init(short: "2.0", build: "2,0"), [], .noNewerCopy),
            ("newer copy has no program", .init(build: "1.0"), .init(build: "2.0", hasExecutable: false), [], .noNewerCopy),
            ("no bundle ID", .init(id: nil, build: "1.0"), .init(id: nil, build: "2.0"), [], .noBundleID),
            ("blank bundle ID", .init(id: " ", build: "1.0"), .init(id: " ", build: "2.0"), [], .noBundleID),
            ("Apple app", .init(id: "com.apple.dt.Xcode", build: "1.0"), .init(id: "com.apple.dt.Xcode", build: "2.0"), [], .appleApp),
            ("no process list", .init(build: "1.0"), .init(build: "2.0"), nil, .processListUnavailable),
            ("running", .init(build: "1.0"), .init(build: "2.0"), [apps.path + "/Old.app/Contents/MacOS/tool"], .running),
            ("running translocated", .init(build: "1.0"), .init(build: "2.0"), [translocated], .running),
        ]
        for testCase in cases {
            let old = try AppBundleFixture.make(in: apps, name: "Old", info: testCase.old)
            let new = try testCase.new.map { try AppBundleFixture.make(in: homeApps, name: "New", info: $0) }

            for risk in [RiskLevel.safe, .review] {
                let result = try await engine(running: testCase.running)
                    .clean(findings: [finding(old, risk: risk)], profileName: "test")
                XCTAssertTrue(result.succeeded.isEmpty, testCase.name)
                assertKept(result, testCase.refusal, testCase.name)
            }
            XCTAssertTrue(FileManager.default.fileExists(atPath: old.path), testCase.name)
            try FileManager.default.removeItem(at: old)
            if let new { try FileManager.default.removeItem(at: new) }
        }
    }

    func testARunningNewerCopyDoesNotKeepTheOldOne() async throws {
        let old = try AppBundleFixture.make(in: apps, name: "Old", version: "1.0")
        let new = try AppBundleFixture.make(in: apps, name: "New", version: "2.0")
        let result = try await engine(running: [new.path + "/Contents/MacOS/tool"])
            .clean(findings: [finding(old)], profileName: "test")
        XCTAssertEqual(result.succeeded.map(\.originalPath), [old.path], "\(result.skipped.map(\.reason))")
    }

    func testSymlinksNeverCountAsACopy() async throws {
        let archive = root.appending(path: "Archive")
        let hiddenOld = try AppBundleFixture.make(in: archive, name: "Old", version: "1.0")
        let hiddenNew = try AppBundleFixture.make(in: archive, name: "New", version: "3.0")
        let link = apps.appending(path: "Old.app")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: hiddenOld)
        let real = try AppBundleFixture.make(in: apps, name: "Real", version: "2.0")
        try FileManager.default.createSymbolicLink(at: apps.appending(path: "New.app"), withDestinationURL: hiddenNew)

        let result = try await engine().clean(findings: [finding(link), finding(real)], profileName: "test")

        XCTAssertTrue(result.succeeded.isEmpty)
        XCTAssertEqual(result.skipped.map { keptReason($0) },
                       [OldAppCopyRefusal.notAnInstalledApp.reason, OldAppCopyRefusal.noNewerCopy.reason])
        XCTAssertTrue(FileManager.default.fileExists(atPath: hiddenOld.path))
    }

    func testCopiesOutsideTheApplicationFoldersAreRefused() async throws {
        try AppBundleFixture.make(in: apps, name: "New", version: "2.0")
        for folder in ["Applications/Utilities", "home/Projects/dist-app"] {
            let old = try AppBundleFixture.make(in: root.appending(path: folder), name: "Old", version: "1.0")
            let result = try await engine().clean(findings: [finding(old)], profileName: "test")
            XCTAssertTrue(result.succeeded.isEmpty, folder)
            XCTAssertTrue(FileManager.default.fileExists(atPath: old.path), folder)
        }
    }

    func testAMissingCopyIsReportedAsNotFound() async throws {
        let result = try await engine().clean(findings: [finding(apps.appending(path: "Gone.app"))], profileName: "test")
        guard case .some(.fileNotFound) = result.skipped.first?.error else {
            return XCTFail("expected .fileNotFound, got \(result.skipped.map(\.reason))")
        }
    }

    // MARK: - The newer copy must run here

    func testANewerCopyThatMayNotRunHereKeepsTheOldOne() async throws {
        let intel: (UInt32, UInt32) = (0x0100_0007, 3)
        let arm: (UInt32, UInt32) = (0x0100_000C, 0)
        let cases: [(name: String, minimum: String?, cpu: (UInt32, UInt32), check: NewerAppCopyCheck, refusal: OldAppCopyRefusal?)] = [
            ("same macOS", "15.1", arm, .fixture(), nil),
            ("later macOS", "15.2", arm, .fixture(), .newerCopyCannotRun),
            ("no minimum macOS", nil, arm, .fixture(), .newerCopyCannotRun),
            ("unreadable minimum macOS", "15.x", arm, .fixture(), .newerCopyCannotRun),
            ("Intel without Rosetta", "13.0", intel, .fixture(), .newerCopyCannotRun),
            ("Intel with Rosetta", "13.0", intel, .fixture(hasRosetta: true), nil),
            ("Intel on Intel", "13.0", intel, .fixture(cpu: .intel), nil),
            ("Apple silicon on Intel", "13.0", arm, .fixture(cpu: .intel), .newerCopyCannotRun),
            ("arm64e", "13.0", (0x0100_000C, 0x8000_0002), .fixture(), .newerCopyCannotRun),
            ("unknown CPU", "13.0", arm, .fixture(cpu: nil), .newerCopyCannotRun),
            ("signature broken or unknown", "13.0", arm, .fixture(isSignatureIntact: { _ in false }), .newerCopyNotIntact),
        ]
        for testCase in cases {
            let old = try AppBundleFixture.make(in: apps, name: "Old", version: "1.0")
            var info = AppBundleFixture.Info(build: "2.0", minimumSystem: testCase.minimum)
            info.cpu = testCase.cpu
            let new = try AppBundleFixture.make(in: homeApps, name: "New", info: info)

            let result = try await engine(check: testCase.check).clean(findings: [finding(old)], profileName: "test")

            if let refusal = testCase.refusal {
                assertKept(result, refusal, testCase.name)
                try FileManager.default.removeItem(at: old)
            } else {
                XCTAssertEqual(result.succeeded.map(\.originalPath), [old.path], "\(testCase.name): \(result.skipped.map(\.reason))")
            }
            try FileManager.default.removeItem(at: new)
        }
    }

    func testANewerCopyThatWasNeverApprovedKeepsTheOldOne() async throws {
        let cases: [(quarantine: String, refusal: OldAppCopyRefusal?)] = [
            ("0081;65800000;Safari;ID", .newerCopyCannotRun),
            ("not a flag", .newerCopyCannotRun),
            ("01c1;65800000;Safari;ID", nil),
        ]
        for testCase in cases {
            let old = try AppBundleFixture.make(in: apps, name: "Old", version: "1.0")
            let new = try AppBundleFixture.make(in: homeApps, name: "New", version: "2.0")
            let value = Array(testCase.quarantine.utf8)
            XCTAssertEqual(setxattr(new.path, "com.apple.quarantine", value, value.count, 0, 0), 0)

            let result = try await engine().clean(findings: [finding(old)], profileName: "test")

            if let refusal = testCase.refusal {
                assertKept(result, refusal, testCase.quarantine)
                try FileManager.default.removeItem(at: old)
            } else {
                XCTAssertEqual(result.succeeded.map(\.originalPath), [old.path], "\(result.skipped.map(\.reason))")
            }
            try FileManager.default.removeItem(at: new)
        }
    }

    func testANewerBetaKeepsTheStableCopy() async throws {
        for name in ["Tool Beta", "Tool-rc2", "Tool Nightly"] {
            let stable = try AppBundleFixture.make(in: apps, name: "Tool", version: "1.0")
            let preview = try AppBundleFixture.make(in: apps, name: name, version: "2.0")

            let result = try await engine().clean(findings: [finding(stable)], profileName: "test")

            assertKept(result, .newerCopyIsPreview, name)
            try FileManager.default.removeItem(at: stable)
            try FileManager.default.removeItem(at: preview)
        }
    }

    func testTheSignatureCheckRefusesBrokenBundlesAndTimeouts() async throws {
        let app = try AppBundleFixture.make(in: apps, name: "Unsigned", version: "1.0")
        let unsigned = await AppSignatureCheck().isIntact(app)
        XCTAssertFalse(unsigned, "no valid signature")
        let system = await AppSignatureCheck().isIntact(URL(fileURLWithPath: "/System/Applications/Calculator.app"))
        XCTAssertTrue(system, "control: an intact app")

        let slow = root.appending(path: "slow")
        try Data("#!/bin/sh\nsleep 5\n".utf8).write(to: slow)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: slow.path)
        let timedOut = await AppSignatureCheck(runner: ToolCommandRunner(timeoutSeconds: 0.2), executable: slow).isIntact(app)
        XCTAssertFalse(timedOut)
    }

    func testAUniversalProgramNamesEverySlice() throws {
        let file = root.appending(path: "tool")
        try MachOFixture.universal(slice: MachOFixture.header(fileType: 2)).write(to: file)
        XCTAssertEqual(MachOArchitectures.executableSlices(atPath: file.path), [.init(cpuType: 0x0100_000C, cpuSubtype: 0)])
        try MachOFixture.universal(slice: MachOFixture.header(fileType: 6)).write(to: file)
        XCTAssertEqual(MachOArchitectures.executableSlices(atPath: file.path), [], "a library is not a program")
    }

    func testACommandLinkIntoTheOldCopyKeepsIt() async throws {
        let old = try AppBundleFixture.make(in: apps, name: "Old", version: "1.0")
        try AppBundleFixture.make(in: apps, name: "New", version: "2.0")
        let bin = root.appending(path: "home/bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: bin.appending(path: "tool"), withDestinationURL: old.appending(path: "Contents/MacOS/tool"))

        let result = try await engine().clean(findings: [finding(old)], profileName: "test")

        assertKept(result, .linkedCommand, "linked command")
    }

    // MARK: - Contents of the bundle

    func testAppFilesNamedLikeSignInsDoNotKeepAProvenOldCopy() async throws {
        let old = try AppBundleFixture.make(in: apps, name: "Old", version: "1.0")
        for file in ["login.html", "session.js", "Helper.app/Contents/Resources/history.js", "cookies/index.js"] {
            try add(file, to: old)
        }

        let alone = try await engine().clean(findings: [finding(old)], profileName: "test")
        assertKept(alone, .noNewerCopy, "no newer copy")
        XCTAssertTrue(FileManager.default.fileExists(atPath: old.path))

        try AppBundleFixture.make(in: apps, name: "New", version: "2.0")
        let result = try await engine().clean(findings: [finding(old)], profileName: "test", deletesCachesPermanently: true)
        XCTAssertEqual(result.succeeded.map(\.originalPath), [old.path], "\(result.skipped.map(\.reason))")
        XCTAssertEqual(result.succeeded.map(\.route), [.trash])
    }

    func testProtectedContentKeepsAProvenOldCopy() async throws {
        try AppBundleFixture.make(in: apps, name: "New", version: "2.0")
        let stores = [
            "Cookies", "Data/login.keychain-db", "Helper.app/Contents/Login Data", "vm/dev.utm/config.plist",
            "go/cache/download/x", "home/.ssh/id_ed25519",
        ]
        for store in stores {
            let old = try AppBundleFixture.make(in: apps, name: "Old", version: "1.0")
            try add(store, to: old)
            let result = try await engine().clean(findings: [finding(old)], profileName: "test")
            guard case .some(.holdsProtectedContent) = result.skipped.first?.error else {
                return XCTFail("\(store): expected .holdsProtectedContent, got \(result.skipped.map(\.reason))")
            }
            XCTAssertTrue(FileManager.default.fileExists(atPath: old.path), store)
            try FileManager.default.removeItem(at: old)
        }
    }

    func testAnUnreadableFolderKeepsAProvenOldCopy() async throws {
        let old = try AppBundleFixture.make(in: apps, name: "Old", version: "1.0")
        try AppBundleFixture.make(in: apps, name: "New", version: "2.0")
        try add("locked/x", to: old)
        let locked = old.appending(path: "Contents/Resources/locked").path
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked) }

        let result = try await engine().clean(findings: [finding(old)], profileName: "test")

        guard case .some(.contentsUnreadable) = result.skipped.first?.error else {
            return XCTFail("expected .contentsUnreadable, got \(result.skipped.map(\.reason))")
        }
    }

    // MARK: - Gates shared with every finding

    func testAnOpenFileOrNoOpenFileListKeepsTheCopy() async throws {
        let old = try AppBundleFixture.make(in: apps, name: "Old", version: "1.0")
        try AppBundleFixture.make(in: apps, name: "New", version: "2.0")
        let open = OpenFileSnapshot(lsofFieldOutput: "p42\nctool\nn\(old.path)/Contents/Info.plist\n")

        for snapshot in [open, nil] {
            let result = try await engine(openFiles: snapshot).clean(findings: [finding(old)], profileName: "test")
            guard case .some(.inUse) = result.skipped.first?.error else {
                return XCTFail("expected .inUse, got \(result.skipped.map(\.reason))")
            }
            XCTAssertTrue(FileManager.default.fileExists(atPath: old.path))
        }
    }

    func testAUserExclusionKeepsTheCopy() async throws {
        let old = try AppBundleFixture.make(in: apps, name: "Old", version: "1.0")
        try AppBundleFixture.make(in: apps, name: "New", version: "2.0")
        let exclusions = ExclusionList(entries: [ExclusionEntry(path: old.path)])

        let result = try await engine(exclusions: exclusions).clean(findings: [finding(old)], profileName: "test")

        guard case .some(.excludedByUser) = result.skipped.first?.error else {
            return XCTFail("expected .excludedByUser, got \(result.skipped.map(\.reason))")
        }
    }

    func testANeverCleanLocationIsRefused() async throws {
        let old = try AppBundleFixture.make(in: apps, name: "Old", version: "1.0")
        try AppBundleFixture.make(in: apps, name: "New", version: "2.0")
        for (roots, expected) in [([old], OldAppCopyRefusal.notAnInstalledApp), ([], nil)] {
            let refusal = await ScanPolicy.oldAppCopyRefusal(
                old, applicationDirectories: [apps], runningExecutables: [], customRoots: roots, newerCopyCheck: .fixture(),
                commandLinks: CommandLinkSources(home: root.appending(path: "home"), systemCommandDirectories: [])
            )
            XCTAssertEqual(refusal, expected)
        }
    }

    // MARK: - Helpers

    private func add(_ file: String, to app: URL) throws {
        let target = app.appending(path: "Contents/Resources/\(file)")
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: target)
    }

    private func keptReason(_ item: CleanupSkippedItem) -> String? {
        guard case .versionKept(_, let reason) = item.error else { return nil }
        return reason
    }

    private func assertKept(_ result: CleanupResult, _ refusal: OldAppCopyRefusal, _ message: String) {
        XCTAssertEqual(result.skipped.map { keptReason($0) }, [refusal.reason], "\(message): \(result.skipped.map(\.reason))")
    }

    private func finding(_ url: URL, risk: RiskLevel = .safe, category: ScanCategory = .applications) -> ScanFinding {
        ScanFinding(category: category, riskLevel: risk, reason: "old copy", path: url.path,
                    sizeBytes: 4096, lastUsed: nil, confidence: 1.0)
    }

    private func engine(
        running: [String]? = [],
        openFiles: OpenFileSnapshot? = .nothingOpen,
        exclusions: ExclusionList = .empty,
        check: NewerAppCopyCheck = .fixture()
    ) -> CleanupEngine {
        let trash = root.appending(path: "Trash")
        return CleanupEngineFixture.make(
            store: CleanupTransactionStore(directory: root.appending(path: "store")),
            projectRootsProvider: { [] },
            exclusionsProvider: { exclusions },
            // Fixture bundles are seconds old; only cache categories have an age gate.
            now: { Date().addingTimeInterval(30 * 24 * 60 * 60) },
            trashItem: { url in
                let destination = trash.appending(path: UUID().uuidString)
                try FileManager.default.moveItem(at: url, to: destination)
                return destination
            },
            openFiles: CountingSnapshotProvider(snapshot: openFiles),
            runningExecutables: FixedRunningExecutables(paths: running),
            homeDirectory: root.appending(path: "home"),
            applicationDirectories: [apps, homeApps],
            newerCopyCheck: check
        )
    }
}
