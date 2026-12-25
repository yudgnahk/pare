import XCTest
@testable import PareCore

/// The vendor's uninstaller is offered only when exactly one candidate is certain.
final class VendorUninstallerFinderTests: XCTestCase {
    private var fixture: SystemFilesFixture!
    private let bundleID = "com.northwind.harbor"

    override func setUpWithError() throws {
        fixture = try SystemFilesFixture()
    }

    override func tearDown() {
        fixture.remove()
    }

    private var finder: VendorUninstallerFinder {
        VendorUninstallerFinder(applicationFolders: [fixture.applications])
    }

    /// A bundle with an Info.plist at `url`.
    private func makeBundle(_ url: URL, bundleID: String? = nil) throws {
        var info: [String: Any] = ["CFBundleName": url.deletingPathExtension().lastPathComponent]
        if let bundleID { info["CFBundleIdentifier"] = bundleID }
        try fixture.writePlist(info, to: url.appendingPathComponent("Contents/Info.plist"))
    }

    private func inside(_ app: InstalledApp, _ relative: String) -> URL {
        URL(fileURLWithPath: app.path).appendingPathComponent(relative)
    }

    // MARK: - Inside the bundle

    func testFindsTheUninstallerInsideTheBundle() throws {
        let app = try fixture.makeApp("Harbor VPN", bundleID: bundleID)
        let uninstaller = inside(app, "Contents/Resources/Harbor VPN Uninstaller.app")
        try makeBundle(uninstaller)

        let found = finder.find(for: app)

        XCTAssertEqual(found?.url.path, uninstaller.path)
        XCTAssertEqual(found?.name, "Harbor VPN Uninstaller")
    }

    func testFindsItThreeLevelsDownButNotFour() throws {
        let app = try fixture.makeApp("Harbor VPN", bundleID: bundleID)
        let deep = try fixture.makeApp("Deep Harbor", bundleID: "com.northwind.deep")
        try makeBundle(inside(app, "Contents/Library/Tools/Extras/Uninstall Harbor.app"))
        try makeBundle(inside(deep, "Contents/Library/Tools/Extras/More/Uninstall Harbor.app"))

        XCTAssertEqual(finder.find(for: app)?.name, "Uninstall Harbor")
        XCTAssertNil(finder.find(for: deep))
    }

    func testOnlyAWholeWordMatches() throws {
        let app = try fixture.makeApp("Harbor VPN", bundleID: bundleID)
        try makeBundle(inside(app, "Contents/Resources/Reinstaller.app"))
        try makeBundle(inside(app, "Contents/Resources/Uninstallable Themes.app"))
        try makeBundle(inside(app, "Contents/Resources/HarborUninstaller.app"))

        XCTAssertNil(finder.find(for: app))
        XCTAssertTrue(VendorUninstallerFinder.isCandidateName("Uninstall Harbor.app"))
        XCTAssertTrue(VendorUninstallerFinder.isCandidateName("harbor-uninstaller.APP"))
        XCTAssertFalse(VendorUninstallerFinder.isCandidateName("Uninstaller"))
    }

    func testNeverAPackageAScriptOrABareFolder() throws {
        let app = try fixture.makeApp("Harbor VPN", bundleID: bundleID)
        try fixture.writeFile(inside(app, "Contents/Resources/Uninstall.pkg"))
        try fixture.writeFile(inside(app, "Contents/Resources/uninstall.sh"))
        try fixture.writeFile(inside(app, "Contents/Resources/Uninstall Harbor.command"))
        // Named like an app, but a plain file and a folder without an Info.plist.
        try fixture.writeFile(inside(app, "Contents/Helpers/Uninstaller.app"))
        try fixture.writeFile(inside(app, "Contents/SharedSupport/Uninstall.app/Contents/MacOS/run"))

        XCTAssertNil(finder.find(for: app))
    }

    func testNeverALink() throws {
        let app = try fixture.makeApp("Harbor VPN", bundleID: bundleID)
        let real = fixture.root.appendingPathComponent("elsewhere/Harbor Uninstaller.app")
        try makeBundle(real, bundleID: "com.northwind.uninstaller")
        let resources = inside(app, "Contents/Resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: resources.appendingPathComponent("Harbor Uninstaller.app"), withDestinationURL: real)
        // A linked folder is not searched either.
        try FileManager.default.createSymbolicLink(
            at: inside(app, "Contents/SharedSupport"), withDestinationURL: real.deletingLastPathComponent()
        )

        XCTAssertNil(finder.find(for: app))
    }

    func testTwoCandidatesGiveNone() throws {
        let app = try fixture.makeApp("Harbor VPN", bundleID: bundleID)
        try makeBundle(inside(app, "Contents/Resources/Uninstall Harbor.app"))
        try makeBundle(inside(app, "Contents/Helpers/Uninstall Harbor Tools.app"))

        XCTAssertNil(finder.find(for: app))
    }

    func testASearchCutOffAtTheEntryCapGivesNone() throws {
        let app = try fixture.makeApp("Harbor VPN", bundleID: bundleID)
        for index in 0...VendorUninstallerFinder.maxEntries {
            try fixture.writeFile(inside(app, "Contents/Resources/asset-\(index).dat"))
        }
        // Sorted after the assets, so the budget is spent before the search reaches it.
        try makeBundle(inside(app, "Contents/Resources/zz Uninstaller.app"))

        XCTAssertNil(finder.find(for: app))
    }

    // MARK: - Beside the app

    func testFindsTheVendorsUninstallerInTheSuiteFolder() throws {
        let app = try fixture.makeApp("Harbor VPN", bundleID: bundleID, folder: "Northwind")
        let uninstaller = fixture.applications.appendingPathComponent("Northwind/Uninstall Harbor.app")
        try makeBundle(uninstaller, bundleID: "com.northwind.uninstaller")

        XCTAssertEqual(finder.find(for: app)?.url.path, uninstaller.path)
    }

    func testTheVendorsUninstallerForAnotherProductOrTheWholeSuiteIsNotOffered() throws {
        let app = try fixture.makeApp("Harbor VPN", bundleID: bundleID, folder: "Northwind")
        try makeBundle(fixture.applications.appendingPathComponent("Northwind/Uninstall Northwind.app"), bundleID: "com.northwind.uninstaller")
        XCTAssertNil(finder.find(for: app))

        try makeBundle(fixture.applications.appendingPathComponent("Utilities/Beacon Uninstaller.app"), bundleID: "com.northwind.beacon")
        XCTAssertNil(finder.find(for: app))
    }

    func testFindsTheVendorsUninstallerInUtilities() throws {
        let app = try fixture.makeApp("Harbor VPN", bundleID: bundleID)
        let uninstaller = fixture.applications.appendingPathComponent("Utilities/Harbor Uninstaller.app")
        try makeBundle(uninstaller, bundleID: "com.northwind.harbor.uninstaller")

        XCTAssertEqual(finder.find(for: app)?.url.path, uninstaller.path)
    }

    func testAnotherVendorsUninstallerBesideTheAppIsNotOffered() throws {
        let app = try fixture.makeApp("Harbor VPN", bundleID: bundleID, folder: "Northwind")
        try makeBundle(fixture.applications.appendingPathComponent("Northwind/Uninstall Tools.app"), bundleID: "com.contoso.uninstaller")
        try makeBundle(fixture.applications.appendingPathComponent("Utilities/Contoso Uninstaller.app"), bundleID: "com.contoso.tools.uninstaller")
        try makeBundle(fixture.applications.appendingPathComponent("Utilities/Uninstaller.app"))

        XCTAssertNil(finder.find(for: app))
    }

    func testTheApplicationsFolderItselfIsNotASuiteFolder() throws {
        let app = try fixture.makeApp("Harbor VPN", bundleID: bundleID)
        try makeBundle(fixture.applications.appendingPathComponent("Northwind Uninstaller.app"), bundleID: "com.northwind.uninstaller")

        XCTAssertNil(finder.find(for: app))
    }

    func testAGenericOrShortBundleIDNeverMatchesBesideTheApp() throws {
        let generic = try fixture.makeApp("Sample", bundleID: "com.example.sample", folder: "Samples")
        let short = try fixture.makeApp("Harbor", bundleID: "harbor", folder: "Short")
        let none = try fixture.makeApp("Nameless", bundleID: nil, folder: "None")
        try makeBundle(fixture.applications.appendingPathComponent("Samples/Uninstaller.app"), bundleID: "com.example.uninstaller")
        try makeBundle(fixture.applications.appendingPathComponent("Short/Uninstaller.app"), bundleID: "harbor")
        try makeBundle(fixture.applications.appendingPathComponent("None/Uninstaller.app"))

        XCTAssertNil(finder.find(for: generic))
        XCTAssertNil(finder.find(for: short))
        XCTAssertNil(finder.find(for: none))
        XCTAssertNil(VendorUninstallerFinder.vendorPrefix("com.apple.Safari"))
        XCTAssertNil(VendorUninstallerFinder.vendorPrefix("com.northwind"))
        XCTAssertEqual(VendorUninstallerFinder.vendorPrefix("Com.Northwind.Harbor"), "com.northwind")
    }

    func testAnAppThatIsGoneStillFindsTheOneInUtilities() throws {
        let app = try fixture.makeApp("Harbor VPN", bundleID: bundleID)
        try makeBundle(inside(app, "Contents/Resources/Uninstall Harbor.app"))
        let uninstaller = fixture.applications.appendingPathComponent("Utilities/Harbor Uninstaller.app")
        try makeBundle(uninstaller, bundleID: "com.northwind.harbor.uninstaller")
        XCTAssertEqual(finder.find(for: app)?.name, "Uninstall Harbor")

        try FileManager.default.removeItem(atPath: app.path)

        XCTAssertEqual(finder.find(for: app)?.url.path, uninstaller.path)
    }
}
