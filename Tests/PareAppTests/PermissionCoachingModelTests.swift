import XCTest
import PareCore
@testable import PareApp

@MainActor
final class PermissionCoachingModelTests: XCTestCase {
    /// What the injected probe and opener return and record.
    private final class Scripted {
        var status: FullDiskAccessStatus = .denied
        var accepted: Set<String> = []
        var asked: [String] = []
    }

    private var suiteName: String!
    private var defaults: UserDefaults!
    private var scripted: Scripted!

    override func setUp() async throws {
        suiteName = "PermissionCoachingModelTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        scripted = Scripted()
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        scripted = nil
    }

    private func makeModel(
        major: Int = 27, minor: Int = 3, appPath: String = "/Applications/Pare.app"
    ) -> PermissionCoachingModel {
        let scripted = scripted!
        return PermissionCoachingModel(
            defaults: defaults,
            osVersion: OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: 0),
            appURL: URL(fileURLWithPath: appPath),
            probe: { scripted.status },
            open: { url in
                scripted.asked.append(url.absoluteString)
                return scripted.accepted.contains(url.absoluteString)
            }
        )
    }

    func testFlowFollowsTheMacOSVersion() {
        XCTAssertEqual(makeModel(major: 27, minor: 2).flow, .listed)
        XCTAssertEqual(makeModel(major: 27, minor: 3).flow, .addManually)
    }

    func testAppLocationComesFromTheBundlePath() {
        XCTAssertEqual(makeModel().appLocation, .applications)
        XCTAssertEqual(makeModel(appPath: "/Volumes/Tools/Pare.app").appLocation, .folder("/Volumes/Tools"))
    }

    func testStepsStartClosed() {
        let model = makeModel()
        model.refresh()
        XCTAssertFalse(model.stepsOpen)
        XCTAssertTrue(model.showBanner)
    }

    func testOpenStepsSurviveANewModel() {
        let first = makeModel()
        first.refresh()
        first.setStepsOpen(true)
        XCTAssertTrue(first.stepsOpen)

        let relaunched = makeModel()
        XCTAssertFalse(relaunched.stepsOpen, "nothing is read before the first refresh")
        relaunched.refresh()
        XCTAssertTrue(relaunched.stepsOpen)
        XCTAssertTrue(relaunched.showBanner)
    }

    func testClosedStepsSurviveANewModel() {
        let first = makeModel()
        first.setStepsOpen(true)
        first.setStepsOpen(false)

        let relaunched = makeModel()
        relaunched.refresh()
        XCTAssertFalse(relaunched.stepsOpen)
    }

    func testGrantedAccessClearsOpenSteps() {
        let first = makeModel()
        first.setStepsOpen(true)

        scripted.status = .granted
        let relaunched = makeModel()
        relaunched.refresh()
        XCTAssertFalse(relaunched.stepsOpen)
        XCTAssertFalse(relaunched.showBanner)
        XCTAssertNil(defaults.object(forKey: PermissionCoachingModel.stepsOpenKey))

        scripted.status = .denied
        relaunched.refresh()
        XCTAssertFalse(relaunched.stepsOpen, "a later loss of access starts with the short card")
    }

    func testStepsShowOnlyInTheManualFlow() {
        let manual = makeModel(major: 27, minor: 3)
        manual.setStepsOpen(true)
        XCTAssertTrue(manual.showsSteps)

        let listed = makeModel(major: 27, minor: 2)
        listed.refresh()
        XCTAssertTrue(listed.stepsOpen)
        XCTAssertFalse(listed.showsSteps)
    }

    func testNotNowHidesTheCardUntilSettingsIsOpened() {
        let model = makeModel()
        model.refresh()
        model.dismissBanner()
        XCTAssertFalse(model.showBanner)

        let relaunched = makeModel()
        relaunched.refresh()
        XCTAssertFalse(relaunched.showBanner)

        relaunched.openSystemSettings()
        relaunched.refresh()
        XCTAssertTrue(relaunched.showBanner)
    }

    func testNotNowClosesTheSteps() {
        let model = makeModel()
        model.setStepsOpen(true)
        model.dismissBanner()
        XCTAssertFalse(model.stepsOpen)

        let relaunched = makeModel()
        relaunched.refresh()
        XCTAssertFalse(relaunched.stepsOpen)
    }

    func testGrantedAccessClearsNotNow() {
        let model = makeModel()
        model.refresh()
        model.dismissBanner()

        scripted.status = .granted
        model.refresh()
        scripted.status = .denied
        model.refresh()
        XCTAssertTrue(model.showBanner)
    }

    func testUnknownStatusShowsNoBanner() {
        scripted.status = .unknown
        let model = makeModel()
        model.refresh()
        XCTAssertFalse(model.showBanner)
    }

    func testOpenSettingsStopsAtTheFirstLinkMacOSAccepts() {
        let urls = FullDiskAccessGuide.settingsURLs(for: .addManually).map(\.absoluteString)
        scripted.accepted = [urls[1], urls[2]]
        makeModel().openSystemSettings()
        XCTAssertEqual(scripted.asked, [urls[0], urls[1]])
    }

    func testOpenSettingsUsesTheLinksOfItsFlow() {
        makeModel(major: 26, minor: 4).openSystemSettings()
        XCTAssertEqual(scripted.asked, FullDiskAccessGuide.settingsURLs(for: .listed).map(\.absoluteString))
    }
}
