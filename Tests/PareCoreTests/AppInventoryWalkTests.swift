import XCTest
@testable import PareCore

final class AppInventoryWalkTests: XCTestCase {
    private var root: URL!
    private var applications: URL { root.appendingPathComponent("Applications") }

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppWalk-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: applications, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    @discardableResult
    private func makeBundle(_ relative: String, names: [String: String] = [:]) throws -> URL {
        let app = applications.appendingPathComponent(relative)
        let contents = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist = names.merging(["CFBundleIdentifier": "com.example.app"]) { $1 }
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        return app
    }

    private func foundNames() -> [String] {
        AppFolderWalk.appBundles(in: applications).map(\.lastPathComponent).sorted()
    }

    func testFindsAppsInSuiteFoldersButNotInsideBundles() throws {
        try makeBundle("Top.app")
        try makeBundle("Top.app/Contents/Library/Helper.app")
        try makeBundle("Suite/Paint.app")
        try makeBundle("Suite/Tools/Convert.app")
        try makeBundle("Suite/Tools/Deep/TooDeep.app")
        try makeBundle(".Hidden/Secret.app")

        XCTAssertEqual(foundNames(), ["Convert.app", "Paint.app", "Top.app"])
    }

    func testNeverFollowsALinkedFolder() throws {
        let elsewhere = root.appendingPathComponent("elsewhere")
        try FileManager.default.createDirectory(at: elsewhere.appendingPathComponent("Far.app"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: applications.appendingPathComponent("Link"), withDestinationURL: elsewhere)

        XCTAssertEqual(foundNames(), [])
    }

    func testALinkIsHiddenOnlyWhenItsTargetIsListed() throws {
        let real = try makeBundle("Suite/Connect.app")
        let link = applications.appendingPathComponent("Connect.app")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)

        XCTAssertEqual(AppFolderWalk.withoutLinksToListedApps([link.path, real.path]), [real.path])
        XCTAssertEqual(AppFolderWalk.withoutLinksToListedApps([link.path]), [link.path])
    }

    func testAnAppWithoutAVisibleNameIsCalledByItsFileName() throws {
        let blank = "\u{2800}"
        let app = try makeBundle("Readable.app", names: ["CFBundleDisplayName": blank, "CFBundleName": " \u{200B}"])
        XCTAssertEqual(AppInventory.makeApp(from: app, isSystem: false)?.name, "Readable")

        let named = try makeBundle("File.app", names: ["CFBundleDisplayName": blank, "CFBundleName": "Named"])
        XCTAssertEqual(AppInventory.makeApp(from: named, isSystem: false)?.name, "Named")
        XCTAssertTrue(AppDisplayName.isVisible("微信"))
    }
}
