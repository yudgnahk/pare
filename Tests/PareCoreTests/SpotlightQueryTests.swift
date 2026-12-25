import XCTest
@testable import PareCore

/// One Spotlight runner: it always answers exactly once, and says when the list was cut short.
final class SpotlightQueryTests: XCTestCase {
    private static let nothing: @Sendable () -> NSPredicate = {
        NSPredicate(format: "%K == %@", NSMetadataItemFSNameKey, "pare-no-such-file-\(UUID().uuidString)")
    }

    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "Spotlight-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// Whichever of the observer and the timeout comes second must do nothing: a second resume would crash.
    @MainActor
    func testOnlyTheFirstFinishCompletes() {
        for first in [false, true] {
            let query = SpotlightQuery()
            var answers: [Bool] = []
            query.start(matching: Self.nothing(), scope: NSMetadataQueryUserHomeScope, timeoutSeconds: 60) {
                answers.append($0.timedOut)
            }

            query.finish(timedOut: first)
            query.finish(timedOut: !first)

            XCTAssertEqual(answers, [first])
        }
    }

    func testAnswersWhenTheTimeoutAndTheResultRace() async {
        for _ in 0..<5 {
            let result = await SpotlightQuery.run(matching: Self.nothing, scope: NSMetadataQueryUserHomeScope, timeoutSeconds: 0)
            XCTAssertEqual(result.urls, [])
        }
    }

    /// App inventory drops a cut-short list; project discovery keeps it and says so (`ProjectRootDiscoveryRefreshTests`).
    func testInventoryDropsAListThatTimedOut() throws {
        let app = root.appending(path: "Elsewhere.app")
        try FileManager.default.createDirectory(at: app.appending(path: "Contents"), withIntermediateDirectories: true)
        let plist = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": "com.example.elsewhere", "CFBundleName": "Elsewhere"], format: .xml, options: 0
        )
        try plist.write(to: app.appending(path: "Contents/Info.plist"))
        let standard = URL(fileURLWithPath: "/System/Applications/Calculator.app")

        let complete = AppInventory.apps(fromSpotlight: SpotlightSearchResult(urls: [app, standard], timedOut: false))
        let cutShort = AppInventory.apps(fromSpotlight: SpotlightSearchResult(urls: [app, standard], timedOut: true))

        XCTAssertEqual(complete.map(\.bundleID), ["com.example.elsewhere"], "the standard folders are scanned on their own")
        XCTAssertEqual(cutShort.count, 0)
    }
}
