import XCTest
@testable import PareCore

/// Owned, shared or unsure: which system files Pare may point Finder at.
final class SystemItemAdvisorTests: XCTestCase {
    private var fixture: SystemFilesFixture!
    private let bundleID = "com.northwind.harbor"
    private let advisor = SystemItemAdvisor()

    override func setUpWithError() throws {
        fixture = try SystemFilesFixture()
    }

    override func tearDown() {
        fixture.remove()
    }

    private func harbor(helpers: [String] = []) throws -> InstalledApp {
        try fixture.makeApp("Harbor VPN", bundleID: bundleID, helpers: helpers)
    }

    private func ownership(
        of leftover: AppLeftover, app: InstalledApp, installed: [InstalledApp] = []
    ) -> SystemItemOwnership? {
        advisor.advise(leftovers: [leftover], of: app, installed: installed + [app]).first?.ownership
    }

    // MARK: - Owned

    func testExactNameWithAProgramThatExistsIsOwned() throws {
        let app = try harbor()
        let program = try fixture.makeProgram(in: app)
        let daemon = try fixture.makeDaemon("\(bundleID).plist", ["Label": bundleID, "ProgramArguments": [program, "--serve"]])

        let items = advisor.advise(leftovers: [daemon], of: app, installed: [app])

        XCTAssertEqual(items, [SystemItem(path: daemon.path, category: .launchDaemons, ownership: .owned, label: bundleID)])
    }

    func testProgramInsideTheAppIsOwnedUnderADerivedName() throws {
        let app = try harbor()
        let program = try fixture.makeProgram(in: app)
        let daemon = try fixture.makeDaemon("\(bundleID).daemon.plist", ["Label": "\(bundleID).daemon", "Program": program])

        XCTAssertEqual(ownership(of: daemon, app: app), .owned)
    }

    func testAssociatedWithOnlyThisAppIsOwned() throws {
        let app = try harbor()
        let tool = fixture.root.appendingPathComponent("tools/harbord")
        try fixture.writeFile(tool)
        let daemon = try fixture.makeDaemon("\(bundleID).daemon.plist", [
            "Label": "\(bundleID).daemon", "Program": tool.path, "AssociatedBundleIdentifiers": [bundleID],
        ])

        XCTAssertEqual(ownership(of: daemon, app: app), .owned)
    }

    func testDeclaredHelperAndItsPlistAreOwned() throws {
        let helperName = "\(bundleID).helper"
        let app = try harbor(helpers: [helperName])
        let helper = try fixture.makeHelper(helperName)
        let daemon = try fixture.makeDaemon("\(helperName).plist", ["Label": helperName, "Program": helper.path])

        let items = advisor.advise(leftovers: [helper, daemon], of: app, installed: [app])

        XCTAssertEqual(items.map(\.ownership), [.owned, .owned])
        XCTAssertEqual(items.map(\.label), [helperName, helperName])
    }

    // MARK: - Shared wins

    func testAssociatedWithAnotherInstalledAppIsSharedEvenUnderTheExactName() throws {
        let app = try harbor()
        let other = try fixture.makeApp("Lumen Notes", bundleID: "com.northwind.lumen")
        let program = try fixture.makeProgram(in: app)
        let daemon = try fixture.makeDaemon("\(bundleID).plist", [
            "Label": bundleID, "Program": program, "AssociatedBundleIdentifiers": [bundleID, "com.northwind.lumen"],
        ])

        XCTAssertEqual(ownership(of: daemon, app: app, installed: [other]), .shared(with: "Lumen Notes"))
    }

    func testProgramInsideAnotherInstalledAppIsShared() throws {
        let app = try harbor()
        let other = try fixture.makeApp("Lumen Notes", bundleID: "com.northwind.lumen")
        let program = try fixture.makeProgram(in: other)
        let daemon = try fixture.makeDaemon("\(bundleID).plist", ["Label": bundleID, "Program": program])

        XCTAssertEqual(ownership(of: daemon, app: app, installed: [other]), .shared(with: "Lumen Notes"))
    }

    func testHelperDeclaredByAnotherInstalledAppIsShared() throws {
        let helperName = "\(bundleID).helper"
        let app = try harbor(helpers: [helperName])
        let other = try fixture.makeApp("Lumen Notes", bundleID: "com.northwind.lumen", helpers: [helperName])
        let helper = try fixture.makeHelper(helperName)
        let daemon = try fixture.makeDaemon("\(helperName).plist", ["Label": helperName, "Program": helper.path])

        XCTAssertEqual(ownership(of: helper, app: app, installed: [other]), .shared(with: "Lumen Notes"))
        XCTAssertEqual(ownership(of: daemon, app: app, installed: [other]), .shared(with: "Lumen Notes"))
    }

    func testAnotherCopyOfTheAppSharesEveryFile() throws {
        let app = try harbor()
        let copy = try fixture.makeApp("Harbor VPN", bundleID: bundleID, folder: "Old")
        let program = try fixture.makeProgram(in: app)
        let daemon = try fixture.makeDaemon("\(bundleID).plist", ["Label": bundleID, "Program": program])

        XCTAssertEqual(ownership(of: daemon, app: app, installed: [copy]), .shared(with: "Harbor VPN"))
    }

    // MARK: - Unsure

    func testDerivedNameAloneIsUnsure() throws {
        let app = try harbor()
        let tool = fixture.root.appendingPathComponent("tools/updater")
        try fixture.writeFile(tool)
        let daemon = try fixture.makeDaemon("\(bundleID).updater.plist", ["Label": "\(bundleID).updater", "Program": tool.path])
        let helper = try fixture.makeHelper("\(bundleID).updater")

        XCTAssertEqual(ownership(of: daemon, app: app), .unsure)
        XCTAssertEqual(ownership(of: helper, app: app), .unsure)
    }

    func testAPlistThatCantBeReadIsUnsure() throws {
        let app = try harbor()
        let url = fixture.library.appendingPathComponent("LaunchDaemons/\(bundleID).plist")
        try fixture.writeFile(url)

        let items = advisor.advise(leftovers: [fixture.systemLeftover(url, .launchDaemons)], of: app, installed: [app])

        XCTAssertEqual(items.map(\.ownership), [.unsure])
        XCTAssertEqual(items.map(\.label), [nil])
    }

    func testALinkIsUnsureEvenWhenItsTargetWouldBeOwned() throws {
        let app = try harbor()
        let program = try fixture.makeProgram(in: app)
        let real = fixture.root.appendingPathComponent("elsewhere/\(bundleID).plist")
        try fixture.writePlist(["Label": bundleID, "Program": program], to: real)
        let link = fixture.library.appendingPathComponent("LaunchDaemons/\(bundleID).plist")
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)

        XCTAssertEqual(ownership(of: fixture.systemLeftover(link, .launchDaemons), app: app), .unsure)
    }

    func testAMissingProgramIsUnsure() throws {
        let app = try harbor()
        let missing = app.path + "/Contents/MacOS/daemon"
        let daemon = try fixture.makeDaemon("\(bundleID).plist", ["Label": bundleID, "Program": missing])
        let noProgram = try fixture.makeDaemon("\(bundleID).other.plist", ["Label": "\(bundleID).other"])

        XCTAssertEqual(ownership(of: daemon, app: app), .unsure)
        XCTAssertEqual(ownership(of: noProgram, app: app), .unsure)
    }

    func testAProgramBehindALinkInsideTheAppIsUnsure() throws {
        let app = try harbor()
        let outside = fixture.root.appendingPathComponent("outside")
        try fixture.writeFile(outside.appendingPathComponent("daemon"))
        let linkedFolder = URL(fileURLWithPath: app.path).appendingPathComponent("Contents/Linked")
        try FileManager.default.createSymbolicLink(at: linkedFolder, withDestinationURL: outside)
        let program = linkedFolder.appendingPathComponent("daemon").path
        let daemon = try fixture.makeDaemon("\(bundleID).plist", ["Label": bundleID, "Program": program])

        XCTAssertEqual(ownership(of: daemon, app: app), .unsure)
    }

    func testAssociatedWithAnAppThatIsNotInstalledIsUnsure() throws {
        let app = try harbor()
        let program = try fixture.makeProgram(in: app)
        let daemon = try fixture.makeDaemon("\(bundleID).plist", [
            "Label": bundleID, "Program": program, "AssociatedBundleIdentifiers": [bundleID, "com.northwind.gone"],
        ])
        let malformed = try fixture.makeDaemon("\(bundleID).odd.plist", [
            "Label": "\(bundleID).odd", "Program": program, "AssociatedBundleIdentifiers": 7,
        ])

        XCTAssertEqual(ownership(of: daemon, app: app), .unsure)
        XCTAssertEqual(ownership(of: malformed, app: app), .unsure)
    }

    func testALabelThatIsNotOneWordIsUnsure() throws {
        let app = try harbor()
        let program = try fixture.makeProgram(in: app)
        let daemon = try fixture.makeDaemon("\(bundleID).plist", ["Label": "system/other label", "Program": program])

        let items = advisor.advise(leftovers: [daemon], of: app, installed: [app])

        XCTAssertEqual(items.map(\.ownership), [.unsure])
        XCTAssertEqual(items.map(\.label), [nil])
    }

    func testOnlySystemFilesAreAdvised() throws {
        let app = try harbor()
        let cache = AppLeftover(path: fixture.root.appendingPathComponent("Caches/\(bundleID)").path, sizeBytes: 1, category: .caches)
        let excluded = AppLeftover(
            path: fixture.root.appendingPathComponent("Support/\(bundleID)").path, sizeBytes: 1, category: .support,
            reportOnlyReason: AppUninstaller.excludedReason
        )

        XCTAssertEqual(advisor.advise(leftovers: [cache, excluded], of: app, installed: [app]), [])
    }
}
