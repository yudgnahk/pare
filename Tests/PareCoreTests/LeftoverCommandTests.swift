import XCTest
@testable import PareCore

/// Links in temporary command folders; nothing is run and no real command folder is read.
final class LeftoverCommandTests: XCTestCase {
    private var root: URL!
    private var home: URL { root.appending(path: "home") }
    private var bin: URL { root.appending(path: "usr/local/bin") }
    private var applications: URL { root.appending(path: "Applications") }

    override func setUpWithError() throws {
        root = ScanPolicy.canonicalPathURL(FileManager.default.temporaryDirectory)
            .appending(path: "pare_leftover_\(UUID().uuidString)")
        for folder in [home, bin, applications] { try makeFolder(folder) }
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func makeFolder(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    private func link(_ name: String, in folder: URL? = nil, to target: String) throws {
        let path = (folder ?? bin).appending(path: name).path
        try FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: target)
    }

    private func find(onStartupDisk: Bool = true) -> [LeftoverCommand] {
        let environment = ScanEnvironment(
            homeDirectory: home, tempDirectory: root, systemApplicationDirectories: [applications],
            systemCommandDirectories: [bin, root.appending(path: "missing/bin")]
        )
        return LeftoverCommandFinder(environment: environment, isOnStartupDisk: { _ in onStartupDisk }).find()
    }

    func testACommandOfAMissingAppIsListed() throws {
        let target = applications.path + "/Lantern.app/Contents/bin/lantern"
        try link("lantern", to: target)

        XCTAssertEqual(find(), [
            LeftoverCommand(name: "lantern", appName: "Lantern", linkPath: bin.path + "/lantern", target: target),
        ])
    }

    func testEveryCommandFolderIsReadOnce() throws {
        let localBin = home.appending(path: ".local/bin")
        try makeFolder(localBin)
        try link("bin", in: home, to: localBin.path)
        try link("one", in: localBin, to: "../../../Applications/One.app/Contents/one")
        try link("two", to: applications.path + "/Two.app/Contents/two")

        XCTAssertEqual(find().map(\.name), ["one", "two"])
        XCTAssertEqual(find().first?.target, applications.path + "/One.app/Contents/one")
    }

    func testAnAppThatIsThereIsNotListed() throws {
        try makeFolder(applications.appending(path: "Lantern.app/Contents"))
        try link("broken-inside", to: applications.path + "/Lantern.app/Contents/bin/lantern")
        try link("moved", to: root.path + "/Old/Lantern.app/Contents/bin/lantern")

        XCTAssertEqual(find(), [])
    }

    func testOtherBrokenLinksAreNotListed() throws {
        try link("no-app", to: root.path + "/tools/lantern")
        try link("the-app-itself", to: applications.path + "/Lantern.app")
        try link("loop", to: bin.path + "/loop")
        try Data().write(to: bin.appending(path: "plain-file"))

        XCTAssertEqual(find(), [])
    }

    func testATargetThatMayOnlyBeUnpluggedIsNotListed() throws {
        try link("on-a-stick", to: "/Volumes/pare-missing-\(UUID().uuidString)/Lantern.app/Contents/lantern")
        XCTAssertEqual(find(), [])

        try link("other-disk", to: applications.path + "/Lantern.app/Contents/lantern")
        XCTAssertEqual(find(onStartupDisk: false), [])
    }

    func testHomebrewLinksAreNotListed() throws {
        let caskroom = root.appending(path: "homebrew/Caskroom/lantern/1.0")
        try makeFolder(caskroom)
        try link("direct", to: caskroom.path + "/Lantern.app/Contents/lantern")
        try link("cellar", to: "../../../homebrew/Cellar/lantern/1.0/Lantern.app/Contents/lantern")
        // Homebrew's record of a moved app is a link too.
        try link("Moved.app", in: caskroom, to: applications.path + "/Moved.app")
        try link("through", to: caskroom.path + "/Moved.app/Contents/moved")

        XCTAssertEqual(find(), [])
    }

    func testAChainIsFollowedToItsEnd() throws {
        let versions = root.appending(path: "versions")
        try makeFolder(versions)
        let target = applications.path + "/Lantern.app/Contents/lantern"
        try link("current", in: versions, to: target)
        try link("lantern", to: "../../../versions/current")

        XCTAssertEqual(find().map(\.target), [target])
        XCTAssertEqual(find().map(\.linkPath), [bin.path + "/lantern"])
    }

    func testAPathWalkEndsAtTheNearestFolderThatExists() throws {
        let walk = PathWalk.follow(applications.path + "/./Lantern.app/../Other.app/x")
        XCTAssertEqual(walk.end, .unknown, "Nobody knows what `..` leads to below a missing folder")
        XCTAssertEqual(PathWalk.follow(bin.path + "/../bin").end, .exists(bin.path))
        XCTAssertEqual(PathWalk.follow("relative/path").end, .unknown)

        let names = applications.path.split(separator: "/").map(String.init)
        XCTAssertEqual(PathWalk.follow(applications.path + "/A.app/x").end, .missing(parent: names, rest: ["A.app", "x"]))
    }

    func testAFolderThatIsGoneIsOnNoDisk() {
        XCTAssertTrue(LeftoverCommandFinder.isOnStartupDisk("/"))
        XCTAssertFalse(LeftoverCommandFinder.isOnStartupDisk(root.path + "/missing"))
    }
}
