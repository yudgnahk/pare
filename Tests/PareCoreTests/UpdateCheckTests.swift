import XCTest
@testable import PareCore

final class UpdateCheckTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("UpdateCheck-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        StubURLProtocol.responses = [:]
        FeedStubProtocol.answers = [:]
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        StubURLProtocol.responses = [:]
        FeedStubProtocol.answers = [:]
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

    private func check(
        _ apps: [InstalledApp], system: String = "14.0", feedByteLimit: Int = OutdatedChecker.feedByteLimit
    ) async -> UpdateCheckReport {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FeedStubProtocol.self, StubURLProtocol.self]
        let checker = OutdatedChecker(
            session: URLSession(configuration: configuration), systemVersion: system, feedByteLimit: feedByteLimit
        )
        return await checker.checkAll(apps)
    }

    private static let newerItem = "<item><sparkle:version>432</sparkle:version></item>"

    /// One feed cut into three pieces, as a slow server sends it.
    private func pieces(of data: Data) -> [Data] {
        let third = data.count / 3
        return [data.prefix(third), data.dropFirst(third).prefix(third), data.dropFirst(2 * third)].map { Data($0) }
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

    // MARK: - Feed size and address

    func testReadingStopsOneByteAfterTheLimit() async throws {
        let counter = PullCounter()

        let data = try await CappedFeedReader.read(CountedBytes(total: 100, counter: counter), limit: 10)

        XCTAssertNil(data)
        XCTAssertEqual(counter.count, 11, "the other 89 bytes were never asked for")
    }

    func testAStreamExactlyAtTheLimitIsReadWhole() async throws {
        let counter = PullCounter()

        let data = try await CappedFeedReader.read(CountedBytes(total: 10, counter: counter), limit: 10)

        XCTAssertEqual(data?.count, 10)
        XCTAssertEqual(counter.count, 10)
    }

    func testAFeedThatPassesTheLimitWhileItArrivesCouldNotBeChecked() async throws {
        let body = feed(Self.newerItem)
        FeedStubProtocol.answers["https://stub.invalid/large.xml"] = .pieces(pieces(of: body))
        let app = try makeApp("Large", feed: "https://stub.invalid/large.xml")

        let report = await check([app], feedByteLimit: body.count - 1)

        XCTAssertTrue(report.updates.isEmpty)
        XCTAssertEqual(report.summary, "No updates found. 0 of 1 apps could be checked.")
    }

    func testAFeedExactlyAtTheLimitIsChecked() async throws {
        let body = feed(Self.newerItem)
        FeedStubProtocol.answers["https://stub.invalid/fits.xml"] = .pieces(pieces(of: body))
        let app = try makeApp("Fits", feed: "https://stub.invalid/fits.xml")

        let report = await check([app], feedByteLimit: body.count)

        XCTAssertEqual(report.updates[app.id]?.hasUpdate, true)
        XCTAssertEqual(report.summary, "1 update found. 1 of 1 apps could be checked.")
    }

    func testTheAddressAfterARedirectDecidesWhetherTheFeedIsSecure() async throws {
        let secure = try XCTUnwrap(URL(string: "https://stub.invalid/moved.xml"))
        let plain = try XCTUnwrap(URL(string: "http://stub.invalid/plain.xml"))
        FeedStubProtocol.answers["http://stub.invalid/up.xml"] = .redirect(secure)
        FeedStubProtocol.answers[secure.absoluteString] = .pieces([feed(Self.newerItem)])
        FeedStubProtocol.answers["https://stub.invalid/down.xml"] = .redirect(plain)
        FeedStubProtocol.answers[plain.absoluteString] = .pieces([feed(Self.newerItem)])
        let up = try makeApp("Up", feed: "http://stub.invalid/up.xml")
        let down = try makeApp("Down", feed: "https://stub.invalid/down.xml")

        let report = await check([up, down])

        XCTAssertEqual(report.updates[up.id]?.feedURL?.absoluteString, secure.absoluteString)
        XCTAssertEqual(report.updates[up.id]?.isFeedSecure, true)
        XCTAssertEqual(report.updates[down.id]?.feedURL?.absoluteString, plain.absoluteString)
        XCTAssertEqual(report.updates[down.id]?.isFeedSecure, false)
    }

    func testAFeedWithoutARedirectKeepsItsAddressAndTheStoreHasNone() async throws {
        StubURLProtocol.responses["https://stub.invalid/direct.xml"] = feed(Self.newerItem)
        StubURLProtocol.responses["https://itunes.apple.com/lookup"] = Data(#"""
        {"results": [{"bundleId": "com.example.store", "version": "2.0", "kind": "mac-software", "minimumOsVersion": "13.0"}]}
        """#.utf8)
        let direct = try makeApp("Direct", feed: "https://stub.invalid/direct.xml")
        let store = try makeApp("Store", isMAS: true)

        let report = await check([direct, store])

        XCTAssertEqual(report.updates[direct.id]?.feedURL?.absoluteString, "https://stub.invalid/direct.xml")
        XCTAssertEqual(report.updates[direct.id]?.isFeedSecure, true)
        XCTAssertNotNil(report.updates[store.id])
        XCTAssertNil(report.updates[store.id]?.feedURL)
        XCTAssertEqual(report.updates[store.id]?.isFeedSecure, false)
    }
}

// MARK: - Stubs

/// Answers in pieces or with a redirect; other addresses fall through to `StubURLProtocol`.
final class FeedStubProtocol: URLProtocol {
    enum Answer {
        case pieces([Data])
        case redirect(URL)
    }

    nonisolated(unsafe) static var answers: [String: Answer] = [:]

    override class func canInit(with request: URLRequest) -> Bool {
        request.url.map { answers[$0.absoluteString] != nil } ?? false
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let answer = Self.answers[url.absoluteString] else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        switch answer {
        case .redirect(let target):
            let response = HTTPURLResponse(
                url: url, statusCode: 302, httpVersion: nil, headerFields: ["Location": target.absoluteString]
            )!
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
        case .pieces(let pieces):
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            pieces.forEach { client?.urlProtocol(self, didLoad: $0) }
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}

private final class PullCounter: @unchecked Sendable {
    var count = 0
}

/// Hands out bytes one at a time and counts how many were asked for.
private struct CountedBytes: AsyncSequence {
    typealias Element = UInt8

    let total: Int
    let counter: PullCounter

    struct AsyncIterator: AsyncIteratorProtocol {
        var left: Int
        let counter: PullCounter

        mutating func next() async -> UInt8? {
            guard left > 0 else { return nil }
            left -= 1
            counter.count += 1
            return 0x20
        }
    }

    func makeAsyncIterator() -> AsyncIterator { AsyncIterator(left: total, counter: counter) }
}
