import XCTest
@testable import PareCore

/// A known folder macOS refuses to list reaches `ScanReport.unreadableLocations`; an absent one says nothing.
final class KnownFolderAccessTests: XCTestCase {

    private static let chromeDefault = "Library/Application Support/Google/Chrome/Default"

    private var home: URL!

    override func setUpWithError() throws {
        home = URL(fileURLWithPath: "/private/tmp/KnownFolderAccess-\(UUID().uuidString)/home")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home.deletingLastPathComponent())
    }

    // MARK: - The probe

    func testProbeTellsDeniedFromAbsentAndOtherErrors() {
        let folder = home.appending(path: "Library")
        let cocoaDenied = NSError(
            domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError,
            userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))]
        )
        let cases: [(name: String, error: NSError?, expected: KnownFolderAccess)] = [
            ("listed", nil, .readable(["a"])),
            ("EPERM", NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM)), .denied),
            ("EACCES", NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES)), .denied),
            ("Cocoa no permission", cocoaDenied, .denied),
            ("ENOENT", NSError(domain: NSPOSIXErrorDomain, code: Int(ENOENT)), .absent),
            ("EIO", NSError(domain: NSPOSIXErrorDomain, code: Int(EIO)), .failed),
        ]
        for testCase in cases {
            let error = testCase.error
            let access = KnownFolderAccess.probe(folder) { _ in
                if let error { throw error }
                return ["a"]
            }
            XCTAssertEqual(access, testCase.expected, testCase.name)
        }
    }

    func testRealListerSaysAbsentForAMissingFolder() {
        let access = KnownFolderAccess.probe(home.appending(path: "Missing"), list: KnownFolderAccess.fileSystemLister)

        XCTAssertEqual(access, .absent)
    }

    // MARK: - Browser profiles in Application Support

    func testDeniedChromeProfileReachesTheReport() async throws {
        try write("\(Self.chromeDefault)/GPUCache/data_0")
        let profile = home.appending(path: Self.chromeDefault)

        let denied = await scan([BrowserExtendedArtifactsRule(list: lister(denying: [profile]))])
        let plain = await scan([BrowserExtendedArtifactsRule()])

        XCTAssertEqual(denied.unreadableLocations, [profile.path])
        XCTAssertTrue(plain.unreadableLocations.isEmpty)
        XCTAssertTrue(denied.ruleFailures.isEmpty)
        XCTAssertTrue(denied.incompleteRules.isEmpty)
    }

    func testReportingADeniedProfileDoesNotChangeTheFindings() async throws {
        try write("\(Self.chromeDefault)/GPUCache/data_0")
        let profile = home.appending(path: Self.chromeDefault)

        let denied = await scan([BrowserExtendedArtifactsRule(list: lister(denying: [profile]))])
        let plain = await scan([BrowserExtendedArtifactsRule()])

        XCTAssertFalse(plain.findings.isEmpty)
        XCTAssertEqual(denied.findings.map(\.path), plain.findings.map(\.path))
        XCTAssertEqual(denied.findings.map(\.riskLevel), plain.findings.map(\.riskLevel))
        XCTAssertEqual(denied.findings.map(\.sizeBytes), plain.findings.map(\.sizeBytes))
    }

    func testBothBrowserDataRulesReportADeniedProfileOnce() async throws {
        try write("\(Self.chromeDefault)/GPUCache/data_0")
        let profile = home.appending(path: Self.chromeDefault)
        let list = lister(denying: [profile])

        let report = await scan([BrowserExtendedArtifactsRule(list: list), BrowserReviewDataRule(list: list)])

        XCTAssertEqual(report.unreadableLocations, [profile.path])
    }

    func testDeniedDataRootThatLooksMissingIsReported() async {
        // macOS hides a protected folder from `fileExists`, so nothing is created here.
        let edge = home.appending(path: "Library/Application Support/Microsoft Edge")

        let report = await scan([BrowserReviewDataRule(list: lister(denying: [edge]))])

        XCTAssertEqual(report.unreadableLocations, [edge.path])
        XCTAssertTrue(report.findings.isEmpty)
    }

    func testAbsentBrowsersSayNothing() async {
        let report = await scan([BrowserExtendedArtifactsRule(), BrowserReviewDataRule(), BrowserCachesRule()])

        XCTAssertTrue(report.unreadableLocations.isEmpty)
        XCTAssertTrue(report.incompleteRules.isEmpty)
    }

    func testAnotherReadErrorOnAProfileIsNotReportedAsDenied() async throws {
        try write("\(Self.chromeDefault)/GPUCache/data_0")
        let profile = home.appending(path: Self.chromeDefault)

        let report = await scan([BrowserExtendedArtifactsRule(list: lister(failing: [profile], code: EIO))])

        XCTAssertTrue(report.unreadableLocations.isEmpty)
    }

    // MARK: - Browser disk caches

    func testDeniedCacheProfileIsUnreadableNotIncomplete() async throws {
        try write("Library/Caches/Google/Chrome/Default/Cache/f_000001")
        let profile = home.appending(path: "Library/Caches/Google/Chrome/Default")

        let report = await scan([BrowserCachesRule(list: lister(denying: [profile]))])

        XCTAssertEqual(report.unreadableLocations, [profile.path])
        XCTAssertTrue(report.incompleteRules.isEmpty)
    }

    func testAnotherReadErrorOnACacheProfileStaysIncomplete() async throws {
        try write("Library/Caches/Google/Chrome/Default/Cache/f_000001")
        let profile = home.appending(path: "Library/Caches/Google/Chrome/Default")

        let report = await scan([BrowserCachesRule(list: lister(failing: [profile], code: EIO))])

        XCTAssertTrue(report.unreadableLocations.isEmpty)
        XCTAssertEqual(report.incompleteRules.map(\.message), ["Couldn't read the cache folders of Chrome."])
    }

    func testDeniedCacheRootThatLooksMissingIsReported() async {
        let safari = home.appending(path: "Library/Caches/com.apple.Safari")

        let report = await scan([BrowserCachesRule(list: lister(denying: [safari]))])

        XCTAssertEqual(report.unreadableLocations, [safari.path])
        XCTAssertTrue(report.incompleteRules.isEmpty)
    }

    // MARK: - Device backups and Docker

    func testDeniedDeviceBackupsReachTheReport() async {
        let backups = home.appending(path: "Library/Application Support/MobileSync/Backup")

        let denied = await scan([MobileSyncBackupsRule(list: lister(denying: [backups]))])
        let absent = await scan([MobileSyncBackupsRule()])

        XCTAssertEqual(denied.unreadableLocations, [backups.path])
        XCTAssertTrue(absent.unreadableLocations.isEmpty)
    }

    func testDeniedDockerContainerReachesTheReport() async {
        let group = home.appending(path: "Library/Group Containers/group.com.docker")

        let denied = await scan([DockerStorageRule(list: lister(denying: [group]))])
        let absent = await scan([DockerStorageRule()])

        XCTAssertEqual(denied.unreadableLocations, [group.path])
        XCTAssertTrue(absent.unreadableLocations.isEmpty)
    }

    // MARK: - Helpers

    private func lister(denying folders: [URL]) -> KnownFolderAccess.Lister {
        lister(failing: folders, code: EPERM)
    }

    /// The real folder listing, except that `folders` fail with `code`.
    private func lister(failing folders: [URL], code: Int32) -> KnownFolderAccess.Lister {
        let paths = Set(folders.map(\.path))
        return { url in
            if paths.contains(url.path) { throw NSError(domain: NSPOSIXErrorDomain, code: Int(code)) }
            return try FileManager.default.contentsOfDirectory(atPath: url.path)
        }
    }

    private func write(_ relative: String) throws {
        let file = home.appending(path: relative)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x42, count: 2048).write(to: file)
    }

    private func scan(_ rules: [any ScanRule]) async -> ScanReport {
        await ScanRunner(environment: ScanEnvironment(homeDirectory: home)).run(rules: rules)
    }
}
