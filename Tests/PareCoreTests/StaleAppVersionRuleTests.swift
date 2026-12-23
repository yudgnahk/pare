import XCTest
@testable import PareCore

// MARK: - compareVersionStrings

final class CompareVersionStringsTests: XCTestCase {
    func testAscending() {
        XCTAssertEqual(FileSystemUtils.compareVersionStrings("1.0", "2.0"), .orderedAscending)
        XCTAssertEqual(FileSystemUtils.compareVersionStrings("1.9", "2.0"), .orderedAscending)
        XCTAssertEqual(FileSystemUtils.compareVersionStrings("1.0", "1.0.1"), .orderedAscending)
        XCTAssertEqual(FileSystemUtils.compareVersionStrings("2024.3", "2025.1"), .orderedAscending)
    }

    func testDescending() {
        XCTAssertEqual(FileSystemUtils.compareVersionStrings("2.0", "1.0"), .orderedDescending)
        XCTAssertEqual(FileSystemUtils.compareVersionStrings("1.0.1", "1.0"), .orderedDescending)
        XCTAssertEqual(FileSystemUtils.compareVersionStrings("2025.1", "2024.3"), .orderedDescending)
    }

    func testEqual() {
        XCTAssertEqual(FileSystemUtils.compareVersionStrings("1.0", "1.0"), .orderedSame)
        XCTAssertEqual(FileSystemUtils.compareVersionStrings("14.2.1", "14.2.1"), .orderedSame)
        XCTAssertEqual(FileSystemUtils.compareVersionStrings("", ""), .orderedSame)
    }

    func testMissingComponentsTreatedAsZero() {
        XCTAssertEqual(FileSystemUtils.compareVersionStrings("1", "1.0"), .orderedSame)
        XCTAssertEqual(FileSystemUtils.compareVersionStrings("1.0.0", "1.0"), .orderedSame)
    }
}

// MARK: - StaleAppVersionRule

final class StaleAppVersionRuleTests: XCTestCase {
    private var root: URL!
    private var home: URL { root.appending(path: "home") }
    private var systemApps: URL { root.appending(path: "Applications") }
    private var homeApps: URL { home.appending(path: "Applications") }
    // Never the real `/Applications`: it would make the result depend on the host.
    private var environment: ScanEnvironment {
        ScanEnvironment(homeDirectory: home, systemApplicationDirectories: [systemApps], systemCommandDirectories: [])
    }

    override func setUpWithError() throws {
        root = ScanPolicy.canonicalPathURL(FileManager.default.temporaryDirectory)
            .appending(path: "pare_stale_apps_\(UUID().uuidString)")
        for folder in [systemApps, homeApps] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func scan(running: [String]? = []) async -> [ScanFinding] {
        await StaleAppVersionRule(runningExecutables: FixedRunningExecutables(paths: running), newerCopyCheck: .fixture())
            .customScan(environment: environment) ?? []
    }

    // MARK: Folders

    func testScansSystemAndHomeApplicationsOnly() {
        let rule = StaleAppVersionRule()
        XCTAssertEqual(rule.scanDirectories(environment: ScanEnvironment(homeDirectory: home)).map(\.path),
                       ["/Applications", homeApps.path])
        let isolated = ScanEnvironment(homeDirectory: home, systemApplicationDirectories: [])
        XCTAssertEqual(rule.scanDirectories(environment: isolated).map(\.path), [homeApps.path],
                       "an injected environment must not reach the real /Applications")
    }

    // MARK: Safe

    func testOlderCopiesOfTheSameAppAreSafe() async throws {
        let oldest = try AppBundleFixture.make(in: systemApps, name: "My App 1.0", version: "1.0.0")
        let middle = try AppBundleFixture.make(in: homeApps, name: "My App", version: "1.9.0")
        try AppBundleFixture.make(in: systemApps, name: "My App", version: "1.10.0")

        let findings = await scan()

        XCTAssertEqual(Set(findings.map(\.path)), [oldest.path, middle.path])
        XCTAssertTrue(findings.allSatisfy { $0.riskLevel == .safe && $0.category == .applications })
        XCTAssertEqual(
            findings.first { $0.path == oldest.path }?.reason,
            "Older version of an app already installed in a newer version (My App 1.0 1.0.0, superseded by 1.10.0)"
        )
    }

    // MARK: Report only

    func testCopiesTheEngineRefusesAreReportOnlyAndSayWhy() async throws {
        let cases: [(name: String, old: AppBundleFixture.Info, new: AppBundleFixture.Info, running: [String]?, refusal: OldAppCopyRefusal)] = [
            ("Apple app", .init(id: "com.apple.dt.Xcode", build: "1"), .init(id: "com.apple.dt.Xcode", build: "2"), [], .appleApp),
            ("versions disagree", .init(short: "3.0", build: "1"), .init(short: "2.0", build: "2"), [], .noNewerCopy),
            ("same short version", .init(short: "2.0", build: "1"), .init(short: "2.0", build: "2"), [], .noNewerCopy),
            ("no short version", .init(short: nil, build: "1"), .init(short: "2.0", build: "2"), [], .versionUnreadable),
            ("prerelease", .init(short: "1.0-beta", build: "1"), .init(short: "2.0", build: "2"), [], .versionUnreadable),
            ("newer copy has no program", .init(build: "1"), .init(build: "2", hasExecutable: false), [], .noNewerCopy),
            ("newer copy needs a later macOS", .init(build: "1"), .init(build: "2", minimumSystem: "26.0"), [], .newerCopyCannotRun),
            ("no process list", .init(build: "1"), .init(build: "2"), nil, .processListUnavailable),
            ("running", .init(build: "1"), .init(build: "2"), [systemApps.path + "/Old.app/Contents/MacOS/tool"], .running),
        ]
        for testCase in cases {
            let old = try AppBundleFixture.make(in: systemApps, name: "Old", info: testCase.old)
            let new = try AppBundleFixture.make(in: homeApps, name: "New", info: testCase.new)

            let findings = await scan(running: testCase.running)

            XCTAssertEqual(findings.map(\.path), [old.path], testCase.name)
            XCTAssertEqual(findings.first?.riskLevel, .advanced, testCase.name)
            XCTAssertTrue(findings.first?.reason.hasSuffix("kept: \(testCase.refusal.reason)") == true, testCase.name)
            try FileManager.default.removeItem(at: old)
            try FileManager.default.removeItem(at: new)
        }
    }

    // MARK: Not offered

    func testEqualOrMissingVersionsAreNotOffered() async throws {
        for build in ["2.0", "2.0.0", nil] {
            let copy = try AppBundleFixture.make(in: systemApps, name: "Copy", info: .init(short: "2.0", build: build))
            let other = try AppBundleFixture.make(in: homeApps, name: "Other", info: .init(short: "2.0", build: "2.0"))
            let findings = await scan()
            XCTAssertTrue(findings.isEmpty, "\(build ?? "nil"): \(findings.map(\.path))")
            try FileManager.default.removeItem(at: copy)
            try FileManager.default.removeItem(at: other)
        }
    }

    func testASimilarNameWithoutABundleIDIsNotOffered() async throws {
        try AppBundleFixture.make(in: systemApps, name: "Sketch", info: .init(id: nil, build: "1.0"))
        try AppBundleFixture.make(in: systemApps, name: "Sketch 2", info: .init(id: nil, build: "2.0"))
        let findings = await scan()
        XCTAssertTrue(findings.isEmpty, "\(findings.map(\.path))")
    }

    func testDifferentAppsAreNotOffered() async throws {
        try AppBundleFixture.make(in: systemApps, name: "One", info: .init(id: "com.example.one", build: "1.0"))
        try AppBundleFixture.make(in: systemApps, name: "Two", info: .init(id: "com.example.two", build: "2.0"))
        let findings = await scan()
        XCTAssertTrue(findings.isEmpty, "\(findings.map(\.path))")
    }

    func testASymlinkToAnOldCopyElsewhereIsNotOffered() async throws {
        let elsewhere = try AppBundleFixture.make(in: root.appending(path: "Archive"), name: "Old", version: "1.0")
        try FileManager.default.createSymbolicLink(at: systemApps.appending(path: "Old.app"), withDestinationURL: elsewhere)
        try AppBundleFixture.make(in: systemApps, name: "New", version: "2.0")
        let findings = await scan()
        XCTAssertTrue(findings.isEmpty, "\(findings.map(\.path))")
    }
}
