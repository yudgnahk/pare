import XCTest
@testable import PareCore

final class FullDiskAccessGuideTests: XCTestCase {
    private func version(_ major: Int, _ minor: Int, _ patch: Int = 0) -> OperatingSystemVersion {
        OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: patch)
    }

    func testFlowPerMacOSVersion() {
        let cases: [(version: OperatingSystemVersion, expected: FullDiskAccessGuide.Flow)] = [
            (version(13, 0), .listed),
            (version(26, 4, 1), .listed),
            (version(27, 0), .listed),
            (version(27, 2), .listed),
            (version(27, 2, 9), .listed),
            (version(27, 3), .addManually),
            (version(27, 3, 1), .addManually),
            (version(27, 4), .addManually),
            (version(28, 0), .addManually),
        ]
        for item in cases {
            let name = "\(item.version.majorVersion).\(item.version.minorVersion).\(item.version.patchVersion)"
            XCTAssertEqual(FullDiskAccessGuide.flow(for: item.version), item.expected, name)
        }
    }

    func testManualFlowHasFiveSteps() {
        let steps = FullDiskAccessGuide.steps(appFolder: .applications)
        XCTAssertEqual(steps, [
            "Open Privacy & Security, then Full Disk Access.",
            "Click +, then choose Pare in Applications.",
            "Click Bypass System Protections, not Choose Folders. Click OK for each of the three warnings.",
            "Click Turn On Full Disk Access, enter your password, click Modify Settings.",
            "Click Quit Now, then open Pare again.",
        ])
    }

    func testStepTwoNamesTheFolderOfTheApp() {
        XCTAssertEqual(
            FullDiskAccessGuide.steps(appFolder: .folder("~/Downloads"))[1],
            "Click +, then choose Pare (in ~/Downloads)."
        )
        XCTAssertEqual(FullDiskAccessGuide.steps(appFolder: .unknown)[1], "Click +, then choose Pare.")
    }

    func testOnlyStepTwoDependsOnTheFolder() {
        let inApplications = FullDiskAccessGuide.steps(appFolder: .applications)
        let elsewhere = FullDiskAccessGuide.steps(appFolder: .folder("/Volumes/Tools"))
        XCTAssertEqual(elsewhere.count, inApplications.count)
        for index in inApplications.indices where index != 1 {
            XCTAssertEqual(elsewhere[index], inApplications[index])
        }
    }

    func testStepIsReadWithItsPlaceInTheList() {
        let steps = FullDiskAccessGuide.steps(appFolder: .applications)
        XCTAssertEqual(
            FullDiskAccessGuide.accessibilityLabel(step: 0, of: steps),
            "Step 1 of 5: Open Privacy & Security, then Full Disk Access."
        )
        XCTAssertEqual(
            FullDiskAccessGuide.accessibilityLabel(step: 4, of: steps),
            "Step 5 of 5: Click Quit Now, then open Pare again."
        )
    }

    func testButtonTitleSaysWhereTheLinkLands() {
        XCTAssertEqual(FullDiskAccessGuide.openButtonTitle(for: .listed), "Open Full Disk Access")
        XCTAssertEqual(FullDiskAccessGuide.openButtonTitle(for: .addManually), "Open Privacy & Security")
    }

    func testReasonSaysWhatAScanMissesNotThatItMissesMost() {
        XCTAssertEqual(
            FullDiskAccessGuide.reason,
            "Scans work without it, but miss some browser data, backups and other apps' files."
        )
        XCTAssertEqual(FullDiskAccessGuide.chooseFoldersNote, "Choose Folders gives Pare only the folders you pick.")
    }

    func testGuideLinePerFlow() {
        XCTAssertEqual(FullDiskAccessGuide.guideLine(for: .listed), "Turn on Pare in the list, then reopen it.")
        XCTAssertEqual(FullDiskAccessGuide.guideLine(for: .addManually), "macOS 27.3 needs five steps.")
    }

    func testListLinkComesFirstInBothFlows() {
        let modernList = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles"
        let legacyList = "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
        XCTAssertEqual(
            FullDiskAccessGuide.settingsURLs(for: .listed).map(\.absoluteString),
            [modernList, legacyList]
        )
        XCTAssertEqual(
            FullDiskAccessGuide.settingsURLs(for: .addManually).map(\.absoluteString),
            [modernList, "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension", legacyList]
        )
    }

    func testLocationOfTheApp() {
        let home = URL(fileURLWithPath: "/Users/you")
        let applications = [URL(fileURLWithPath: "/Applications")]
        let cases: [(path: String, expected: FullDiskAccessGuide.AppLocation)] = [
            ("/Applications/Pare.app", .applications),
            ("/Users/you/Downloads/Pare.app", .folder("~/Downloads")),
            ("/Users/you/Applications/Pare.app", .folder("~/Applications")),
            ("/Users/you/Pare.app", .folder("~")),
            ("/Users/yours/Pare.app", .folder("/Users/yours")),
            ("/Volumes/Tools/Pare.app", .folder("/Volumes/Tools")),
            ("/Applications/Utilities/Pare.app", .folder("/Applications/Utilities")),
            ("/private/var/folders/ab/T/AppTranslocation/1F2E/d/Pare.app", .unknown),
        ]
        for item in cases {
            XCTAssertEqual(
                FullDiskAccessGuide.location(
                    ofApp: URL(fileURLWithPath: item.path), applicationFolders: applications, home: home
                ),
                item.expected,
                item.path
            )
        }
    }
}
