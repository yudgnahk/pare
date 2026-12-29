import XCTest
@testable import PareCore

/// Unread places are named for the user; system temp folders are counted and never named.
final class UnreadablePlacesTests: XCTestCase {

    private let home = URL(fileURLWithPath: "/Users/tester")
    private let systemTemp = "/private/var/folders/zz/abc/T/com.apple.example/TemporaryItems"

    private func places(_ relative: [String], extra: [String] = []) -> UnreadablePlaces {
        UnreadablePlaces(paths: relative.map { home.path + "/" + $0 } + extra, home: home)
    }

    // MARK: - The warning text

    func testOnePlace() {
        let one = places(["Library/Application Support/Google/Chrome/Default"])

        XCTAssertEqual(one.names, ["Chrome"])
        XCTAssertEqual(one.warning(accessGranted: false), "Couldn't read Chrome without Full Disk Access.")
    }

    func testTwoPlaces() {
        let two = places(["Desktop", "Library/Application Support/Google/Chrome/Default"])

        XCTAssertEqual(two.warning(accessGranted: false), "Couldn't read Chrome and Desktop without Full Disk Access.")
    }

    func testThreePlacesAreAllNamed() {
        let three = places(["Downloads", "Desktop", "Library/Application Support/Google/Chrome/Default"])

        XCTAssertEqual(
            three.warning(accessGranted: false), "Couldn't read Chrome, Desktop and Downloads without Full Disk Access."
        )
    }

    func testFivePlacesNameThreeAndCountTheRest() {
        let five = places([
            ".Trash", "Library/Application Support/MobileSync/Backup", "Downloads", "Desktop",
            "Library/Application Support/Google/Chrome/Default",
        ])

        XCTAssertEqual(five.names, ["Chrome", "Desktop", "Downloads", "device backups", "the Trash"])
        XCTAssertEqual(
            five.warning(accessGranted: false),
            "Couldn't read Chrome, Desktop, Downloads and 2 more without Full Disk Access."
        )
    }

    func testSystemTempFoldersAloneRaiseNoWarning() {
        let onlyTemp = places([], extra: [systemTemp, "/var/folders/zz/abc/T/com.apple.other/TemporaryItems"])

        XCTAssertEqual(onlyTemp.names, [])
        XCTAssertEqual(onlyTemp.systemTemporaryCount, 2)
        XCTAssertNil(onlyTemp.sentence)
        XCTAssertNil(onlyTemp.warning(accessGranted: false))
        XCTAssertNil(onlyTemp.warning(accessGranted: true))
    }

    func testSystemTempFoldersDoNotCountAsMore() {
        let mixed = places(["Desktop"], extra: [systemTemp])

        XCTAssertEqual(mixed.systemTemporaryCount, 1)
        XCTAssertEqual(mixed.warning(accessGranted: false), "Couldn't read Desktop without Full Disk Access.")
    }

    func testWithAccessOnTheWarningDoesNotAskForIt() {
        let three = places(["Downloads", "Desktop", "Library/Application Support/Google/Chrome/Default"])

        XCTAssertEqual(three.warning(accessGranted: true), "Couldn't read Chrome, Desktop and Downloads.")
        XCTAssertEqual(three.sentence, "Couldn't read Chrome, Desktop and Downloads.")
    }

    func testNothingUnreadable() {
        XCTAssertEqual(places([]), UnreadablePlaces.none)
        XCTAssertNil(UnreadablePlaces.none.warning(accessGranted: false))
    }

    // MARK: - Naming and grouping

    func testOneNamePerBrowserNotPerProfile() {
        let chrome = places([
            "Library/Application Support/Google/Chrome/Default",
            "Library/Application Support/Google/Chrome/Profile 1",
            "Library/Caches/Google/Chrome/Default",
        ])

        XCTAssertEqual(chrome.names, ["Chrome"])
    }

    func testBrowsersComeFirstInCatalogOrder() {
        let mixed = places([
            "Documents", "Library/Application Support/Microsoft Edge", "Library/Caches/com.apple.Safari",
            "Library/Safari",
        ])

        XCTAssertEqual(mixed.names, ["Safari", "Microsoft Edge", "Documents"])
    }

    func testFolderNamesMatchWholeComponents() {
        let beta = places(["Library/Application Support/BraveSoftware/Brave-Browser-Beta/Default"])
        let lookalike = places(["Desktop-old", "Projects/Desktop"])

        XCTAssertEqual(beta.names, ["Brave Beta"])
        XCTAssertEqual(lookalike.names, ["~/Desktop-old", "~/Projects"])
    }

    func testDockerHasItsOwnNameAndOtherContainersShareOne() {
        let containers = places([
            "Library/Group Containers/group.com.docker", "Library/Containers/com.example.notes/Data",
            "Library/Group Containers/group.com.example.notes",
        ])

        XCTAssertEqual(containers.names, ["Docker", "other apps' files"])
    }

    func testUnknownPlacesKeepAShortPath() {
        let unknown = places(
            ["Library/Application Support/Acme/Data/deep", "Library/Application Support/Acme/Other"],
            extra: ["/Volumes/Backup/Archive"]
        )

        XCTAssertEqual(unknown.names, ["/Volumes/Backup/Archive", "~/Library/Application Support/Acme"])
    }
}
