import XCTest
@testable import PareCore

final class UpdateCheckTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("UpdateCheck-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        StubURLProtocol.responses = [:]
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        StubURLProtocol.responses = [:]
    }

    // MARK: - Fixtures

    private func feed(_ items: String) -> Data {
        Data("""
        <?xml version="1.0" encoding="utf-8"?>
        <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
          <channel><title>Tool</title><link>https://stub.invalid/feed</link>\(items)</channel>
        </rss>
        """.utf8)
    }

    private func newest(_ items: String, system: String = "14.0") -> AppcastItem? {
        AppcastParser.newest(in: AppcastParser.items(in: feed(items)), system: system)
    }

    private func makeApp(
        _ name: String, version: String = "1.0", build: String = "100", isMAS: Bool = false, feed: String? = nil,
        bundleID: String? = nil, folder: String = "Applications"
    ) throws -> InstalledApp {
        let url = root.appendingPathComponent("\(folder)/\(name).app")
        let contents = url.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist = feed.map { ["SUFeedURL": $0] } ?? [:]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        return InstalledApp(
            name: name, bundleID: bundleID ?? "com.example.\(name.lowercased())", version: version, buildVersion: build,
            path: url.path, sizeBytes: 0, installDate: nil, lastUsed: nil, isMAS: isMAS, isSystemApp: false
        )
    }

    private func check(_ apps: [InstalledApp], system: String = "14.0") async -> UpdateCheckReport {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return await OutdatedChecker(session: URLSession(configuration: configuration), systemVersion: system).checkAll(apps)
    }

    // MARK: - Feeds

    func testReadsVersionsFromElementsAndAttributes() {
        let elements = newest("""
        <item><sparkle:version>432</sparkle:version><sparkle:shortVersionString><![CDATA[1.4]]></sparkle:shortVersionString>
        <enclosure url="https://stub.invalid/Tool.zip"/></item>
        """)
        let attributes = newest("""
        <item><enclosure url="https://stub.invalid/Tool.zip" sparkle:version="432" sparkle:shortVersionString="1.4"/></item>
        """)
        XCTAssertEqual(elements?.build, "432")
        XCTAssertEqual(elements?.shortVersion, "1.4")
        XCTAssertEqual(elements?.downloadURL?.absoluteString, "https://stub.invalid/Tool.zip")
        XCTAssertEqual(elements, attributes)
    }

    func testSkipsBetasOtherSystemsAndItemsThatNeedANewerMacOS() {
        let items = """
        <item><sparkle:version>500</sparkle:version><sparkle:channel>beta</sparkle:channel></item>
        <item><sparkle:version>400</sparkle:version><sparkle:minimumSystemVersion>15.0</sparkle:minimumSystemVersion></item>
        <item><enclosure url="https://stub.invalid/Tool.exe" sparkle:version="350" sparkle:os="windows"/></item>
        <item><sparkle:version>340</sparkle:version><sparkle:maximumSystemVersion>13.9</sparkle:maximumSystemVersion></item>
        <item><sparkle:version>300</sparkle:version><sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion></item>
        """
        XCTAssertEqual(newest(items, system: "14.0")?.build, "300")
        XCTAssertEqual(newest(items, system: "15.1.0")?.build, "400")
    }

    func testDeltaEnclosuresNeverReplaceTheFullDownload() {
        let item = newest("""
        <item><enclosure url="https://stub.invalid/Tool.zip" sparkle:version="20"/><sparkle:deltas>
        <enclosure url="https://stub.invalid/Tool19-20.delta" sparkle:version="99" sparkle:deltaFrom="19"/></sparkle:deltas></item>
        """)
        XCTAssertEqual(item?.build, "20")
        XCTAssertEqual(item?.downloadURL?.lastPathComponent, "Tool.zip")
    }

    func testOnlyWebAddressesAreKept() {
        let item = newest(#"<item><enclosure url="file:///Applications/Tool.app" sparkle:version="2"/></item>"#)
        XCTAssertEqual(item?.build, "2")
        XCTAssertNil(item?.downloadURL)
    }

    func testVersionOrder() {
        let newerThan: [(String, String)] = [
            ("1.10", "1.9"), ("1.5", "1.5b3"), ("1.5b3", "1.4"), ("1.5b3", "1.5b2"), ("2.0.1", "2.0"), ("432", "366"),
        ]
        for (newer, older) in newerThan {
            XCTAssertTrue(AppVersionOrder.isNewer(newer, than: older), "\(newer) > \(older)")
            XCTAssertFalse(AppVersionOrder.isNewer(older, than: newer), "\(older) < \(newer)")
        }
        XCTAssertEqual(AppVersionOrder.compare("1.0", "1.0.0"), .orderedSame)
    }

    // MARK: - Whole check

    func testBuildIsComparedWithBuildAndVersionWithVersion() async throws {
        StubURLProtocol.responses["https://stub.invalid/build.xml"] = feed("""
        <item><sparkle:version>432</sparkle:version><sparkle:shortVersionString>1.4</sparkle:shortVersionString></item>
        """)
        StubURLProtocol.responses["https://stub.invalid/short.xml"] = feed("""
        <item><sparkle:shortVersionString>1.4</sparkle:shortVersionString></item>
        """)
        let old = try makeApp("Old", version: "1.3", build: "366", feed: "https://stub.invalid/build.xml")
        // A build number far above any version must not hide or invent an update.
        let current = try makeApp("Current", version: "1.4", build: "9", feed: "https://stub.invalid/short.xml")

        let report = await check([old, current])

        XCTAssertEqual(report.updates[old.id]?.hasUpdate, true)
        XCTAssertEqual(report.updates[old.id]?.displayVersion, "1.4")
        XCTAssertEqual(report.updates[current.id]?.hasUpdate, false)
        XCTAssertEqual(report.summary, "1 update found. 2 of 2 apps could be checked.")
    }

    func testSummaryCountsAppsWithoutAFeedAndWithABrokenOne() async throws {
        StubURLProtocol.responses["https://stub.invalid/beta.xml"] = feed("""
        <item><sparkle:version>500</sparkle:version><sparkle:channel>beta</sparkle:channel></item>
        """)
        StubURLProtocol.responses["https://stub.invalid/broken.xml"] = Data("<html>Not found</html>".utf8)
        let apps = [
            try makeApp("Beta", feed: "https://stub.invalid/beta.xml"),
            try makeApp("Broken", feed: "https://stub.invalid/broken.xml"),
            try makeApp("Silent"),
        ]

        let report = await check(apps)

        XCTAssertTrue(report.updates.isEmpty)
        XCTAssertEqual(report.summary, "No updates found. 1 of 3 apps could be checked.")
    }

    /// Only the first answer is for the Mac app and a macOS this Mac runs.
    func testOnlyStoreAnswersForThisMacCount() async throws {
        StubURLProtocol.responses["https://itunes.apple.com/lookup"] = Data(#"""
        {"results": [
            {"bundleId": "com.example.mac", "version": "2.0", "kind": "mac-software", "minimumOsVersion": "13.0"},
            {"bundleId": "com.example.phone", "version": "26.1", "kind": "software", "minimumOsVersion": "13.0"},
            {"bundleId": "com.example.newer", "version": "2.0", "kind": "mac-software", "minimumOsVersion": "15.0"},
            {"bundleId": "com.example.silent", "version": "2.0", "kind": "mac-software"}
        ]}
        """#.utf8)
        let apps = try ["Mac", "Phone", "Newer", "Silent"].map { try makeApp($0, isMAS: true) }

        let report = await check(apps, system: "14.0")

        XCTAssertEqual(report.updates.keys.sorted(), [apps[0].id])
        XCTAssertEqual(report.summary, "1 update found. 1 of 4 apps could be checked.")
    }

    func testTwoStoreCopiesWithOneBundleIDAreBothChecked() async throws {
        StubURLProtocol.responses["https://itunes.apple.com/lookup"] = Data(
            #"""
            {"results": [{"bundleId": "com.example.paint", "version": "2.0", "trackId": 7, "kind": "mac-software", "minimumOsVersion": "14.0"}]}
            """#.utf8
        )
        let old = try makeApp("Paint", version: "1.0", isMAS: true, bundleID: "com.example.paint")
        let current = try makeApp("Paint", version: "2.0", isMAS: true, bundleID: "com.example.paint", folder: "Other")

        let report = await check([old, current])

        XCTAssertEqual(report.updates[old.id]?.hasUpdate, true)
        XCTAssertEqual(report.updates[current.id]?.hasUpdate, false)
        XCTAssertEqual(report.checkedCount, 2)
    }
}
