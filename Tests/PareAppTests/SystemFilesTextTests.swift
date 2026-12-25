import XCTest
import PareCore
@testable import PareApp

/// The words of the system files guide in each state.
final class SystemFilesTextTests: XCTestCase {
    private let daemon = SystemItem(
        path: "/Library/LaunchDaemons/com.northwind.harbor.plist", category: .launchDaemons, ownership: .owned, label: "com.northwind.harbor"
    )
    private let helper = SystemItem(
        path: "/Library/PrivilegedHelperTools/com.northwind.harbor.helper", category: .privilegedHelpers, ownership: .owned, label: nil
    )
    private let shared = SystemItem(
        path: "/Library/LaunchDaemons/com.northwind.updater.plist", category: .launchDaemons, ownership: .shared(with: "Lumen Notes"),
        label: nil
    )
    private let unsure = SystemItem(
        path: "/Library/LaunchAgents/com.northwind.harbor.menu.plist", category: .launchAgents, ownership: .unsure, label: nil
    )
    private let uninstaller = VendorUninstaller(url: URL(fileURLWithPath: "/Applications/Utilities/Harbor Uninstaller.app"))

    func testStepsCloseUpWhenOneDoesNotApply() {
        let all = SystemFilesGuide(items: [daemon, shared], running: [daemon.path], uninstaller: uninstaller)
        let noUninstaller = SystemFilesGuide(items: [daemon, shared])
        let nothingOwned = SystemFilesGuide(items: [shared, unsure], running: [shared.path])

        XCTAssertEqual(SystemFilesText.steps(of: all).map(\.action), [.openUninstaller, .showInFinder, nil])
        XCTAssertEqual(SystemFilesText.steps(of: all).first?.text, "Run Harbor Uninstaller. It removes these itself.")
        XCTAssertEqual(SystemFilesText.steps(of: noUninstaller), [
            SystemFilesText.Step(text: SystemFilesText.finderStep, action: .showInFinder),
        ])
        XCTAssertEqual(SystemFilesText.steps(of: nothingOwned), [], "No Finder step and no restart for files that are not this app's")
    }

    func testRestartIsSaidOnlyWhileSomethingRuns() {
        let gone: Set<String> = [daemon.path, helper.path]
        let stillRunning = SystemFilesGuide(items: [daemon, helper], gone: gone, running: [daemon.path])
        let quiet = SystemFilesGuide(items: [daemon, helper], gone: gone)

        XCTAssertEqual(SystemFilesText.steps(of: stillRunning), [SystemFilesText.Step(text: SystemFilesText.restartStep)])
        XCTAssertEqual(SystemFilesText.steps(of: quiet), [])
        XCTAssertFalse(SystemFilesText.offersLoginItems(quiet))
    }

    func testTheHeadingSaysRemovedOnlyWhenEveryOwnedFileIsGone() {
        let some = SystemFilesGuide(items: [daemon, helper, unsure], gone: [daemon.path])
        let all = SystemFilesGuide(items: [daemon, helper, unsure], gone: [daemon.path, helper.path])
        let nothingOwned = SystemFilesGuide(items: [shared, unsure], gone: [shared.path, unsure.path])

        XCTAssertEqual(SystemFilesText.heading(of: some).title, SystemFilesText.title)
        XCTAssertEqual(SystemFilesText.heading(of: some).detail, SystemFilesText.finderCan)
        XCTAssertEqual(SystemFilesText.heading(of: all).title, SystemFilesText.removedTitle)
        XCTAssertEqual(SystemFilesText.heading(of: nothingOwned).title, SystemFilesText.title)
        XCTAssertEqual(SystemFilesText.heading(of: nothingOwned).detail, SystemFilesText.cantMove)
    }

    func testEveryRowThatIsNotOwnedSaysWhy() {
        let guide = SystemFilesGuide(items: [daemon, helper, shared, unsure], gone: [helper.path], running: [daemon.path, shared.path])

        XCTAssertEqual(SystemFilesText.status(of: daemon, in: guide, appName: "Harbor VPN")?.text, SystemFilesText.running)
        XCTAssertEqual(SystemFilesText.status(of: helper, in: guide, appName: "Harbor VPN")?.text, SystemFilesText.gone)
        XCTAssertEqual(SystemFilesText.status(of: shared, in: guide, appName: "Harbor VPN")?.text, "Also used by Lumen Notes. Leave it.")
        XCTAssertEqual(SystemFilesText.status(of: unsure, in: guide, appName: "Harbor VPN")?.text, SystemFilesText.unsure)
        XCTAssertNil(SystemFilesText.status(of: helper, in: SystemFilesGuide(items: [helper]), appName: "Harbor VPN"))
        XCTAssertEqual(
            SystemFilesText.shared(with: "Harbor VPN", appName: "Harbor VPN"), "Also used by another copy of Harbor VPN. Leave it."
        )
    }

    func testTheReviewLineKeepsTheWarningWithAndWithoutAnUninstaller() {
        XCTAssertEqual(
            SystemFilesText.reviewLine(uninstaller: nil),
            "Has system files Pare can't move. If it came with an uninstaller, run that first."
        )
        XCTAssertEqual(
            SystemFilesText.reviewLine(uninstaller: uninstaller), "Has system files Pare can't move. Run Harbor Uninstaller first."
        )
    }

    func testKindsAreSaidInWords() {
        XCTAssertEqual(SystemFilesText.kind(.launchDaemons), "Starts with the Mac")
        XCTAssertEqual(SystemFilesText.kind(.launchAgents), "Starts when you log in")
        XCTAssertEqual(SystemFilesText.kind(.privilegedHelpers), "Helper with administrator rights")
    }
}
