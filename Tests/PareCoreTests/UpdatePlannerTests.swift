import XCTest
@testable import PareCore

/// Canned apps and Homebrew answers only; nothing here reads the disk or runs brew.
final class UpdatePlannerTests: XCTestCase {
    private static let paintPath = "/Applications/Paint.app"

    // MARK: - Fixtures

    private func app(
        _ name: String = "Paint", path: String = UpdatePlannerTests.paintPath, managed: Bool = true,
        update: UpdateInfo? = UpdatePlannerTests.feedUpdate
    ) -> InstalledApp {
        InstalledApp(
            name: name, bundleID: "com.example.\(name.lowercased())", version: "1.0", buildVersion: "100", path: path,
            sizeBytes: 0, installDate: nil, lastUsed: nil, isMAS: update?.channel == .mas, isSystemApp: false,
            isHomebrewManaged: managed, updateInfo: update
        )
    }

    private static let feedUpdate = UpdateInfo(
        bundleID: "com.example.paint", installedVersion: "100", availableVersion: "120", displayVersion: "1.2", channel: .sparkle
    )

    private static let storeUpdate = UpdateInfo(
        bundleID: "com.example.paint", installedVersion: "1.0", availableVersion: "1.2", channel: .mas,
        updateURL: URL(string: "macappstore://apps.apple.com/app/id7")
    )

    private static let noUpdate = UpdateInfo(
        bundleID: "com.example.paint", installedVersion: "100", availableVersion: "100", channel: .sparkle
    )

    private func cask(_ token: String = "paint", paths: [String] = [UpdatePlannerTests.paintPath], autoUpdates: Bool = false) -> BrewCask {
        BrewCask(token: token, version: "1.0", autoUpdates: autoUpdates, installedAppNames: [], installDate: nil, installedAppPaths: paths)
    }

    private func outdated(
        _ name: String = "paint", pinned: Bool = false, isAutoUpdate: Bool = false, isFormula: Bool = false
    ) -> BrewOutdatedPackage {
        BrewOutdatedPackage(
            name: name, installedVersions: ["1.0"], currentVersion: "1.1", pinned: pinned, isAutoUpdate: isAutoUpdate,
            isFormula: isFormula
        )
    }

    private func planner(
        casks: [BrewCask]? = nil, outdated: [BrewOutdatedPackage] = [], listDay: String? = nil
    ) -> UpdatePlanner {
        UpdatePlanner(homebrew: .read(BrewState(formulae: [], casks: casks ?? [cask()], outdated: outdated), listDay: listDay))
    }

    private func onlyItem(_ plan: UpdatePlan, file: StaticString = #filePath, line: UInt = #line) throws -> UpdatePlanItem {
        XCTAssertEqual(plan.items.count, 1, file: file, line: line)
        return try XCTUnwrap(plan.items.first, file: file, line: line)
    }

    // MARK: - Routes

    func testAnAppHomebrewInstalledIsUpgradedByHomebrew() throws {
        let plan = planner(outdated: [outdated()]).plan(apps: [app()])

        let item = try onlyItem(plan)
        XCTAssertEqual(item.id, Self.paintPath)
        XCTAssertEqual(item.name, "Paint")
        XCTAssertEqual(item.route.package?.name, "paint")
        XCTAssertNil(item.route.reason)
        XCTAssertTrue(item.isRunByPare)
        XCTAssertEqual(item.packageKind, .cask)
        XCTAssertEqual(item.target, BrewTarget(token: "paint", isFormula: false))
        XCTAssertEqual([item.installedVersion, item.newVersion], ["1.0", "1.1"], "Homebrew's versions, not the feed's")
        XCTAssertEqual(plan.brewSteps(for: [item.id]).map(\.command), [["upgrade", "--cask", "paint"]])
        XCTAssertEqual(plan.appPaths(for: [item.id]), ["paint": Self.paintPath])
    }

    func testAStoreAppGoesToTheAppStore() throws {
        let item = try onlyItem(planner().plan(apps: [app(managed: false, update: Self.storeUpdate)]))

        guard case .appStore(let page) = item.route else { return XCTFail("expected the App Store") }
        XCTAssertEqual(page?.absoluteString, "macappstore://apps.apple.com/app/id7")
        XCTAssertEqual(item.route.reason, "From the App Store.")
        XCTAssertFalse(item.isRunByPare)
        XCTAssertNil(item.target)
        XCTAssertEqual([item.installedVersion, item.newVersion], ["1.0", "1.2"])
    }

    func testAnAppWithItsOwnFeedKeepsItsOwnUpdater() throws {
        let plan = planner().plan(apps: [app(managed: false)])

        let item = try onlyItem(plan)
        XCTAssertEqual(item.route.refusal, .ownUpdaterIsSafer)
        XCTAssertEqual(item.route.reason, "Its own updater is safer here.")
        XCTAssertEqual([item.installedVersion, item.newVersion], ["1.0", "1.2"])
        XCTAssertTrue(plan.brewSteps(for: [item.id]).isEmpty)
        XCTAssertTrue(plan.appPaths(for: [item.id]).isEmpty)
        XCTAssertEqual(plan.handoffItems.map(\.id), [item.id])
    }

    func testAnAppWithoutANewerVersionGetsNoRow() {
        let homebrews: [(String, UpdatePlanner.Homebrew)] = [
            ("absent", .absent), ("unreadable", .unreadable),
            ("read", .read(BrewState(formulae: [], casks: [cask()], outdated: []), listDay: nil)),
        ]
        for (name, homebrew) in homebrews {
            for update in [nil, Self.noUpdate] {
                let plan = UpdatePlanner(homebrew: homebrew).plan(apps: [app(update: update), app(managed: false, update: update)])
                XCTAssertTrue(plan.items.isEmpty, "\(name), \(update == nil ? "never checked" : "up to date")")
            }
        }
    }

    // MARK: - What Homebrew can't do now

    func testHomebrewRefusalsKeepTheirSentences() throws {
        let cases: [(String, UpdatePlanner, UpdateRefusal.Reason, String)] = [
            ("unreadable", UpdatePlanner(homebrew: .unreadable), .homebrewUnreadable, "Pare couldn't ask Homebrew about this app."),
            ("no newer version", planner(), .homebrewHasNoNewerVersion, "Homebrew has no newer version of Paint yet."),
            (
                "no newer version, dated list", planner(listDay: "Dec 24, 2026 at 9:41 AM"), .homebrewHasNoNewerVersion,
                "Homebrew has no newer version of Paint yet. Its list is from Dec 24, 2026 at 9:41 AM."
            ),
            (
                "pinned", planner(outdated: [outdated(pinned: true)]), .pinnedInHomebrew,
                "Paint is pinned in Homebrew, so it stays as it is."
            ),
        ]
        for (name, planner, reason, text) in cases {
            let plan = planner.plan(apps: [app()])
            let item = try onlyItem(plan)
            XCTAssertEqual(item.route.refusal, UpdateRefusal(reason: reason, text: text), name)
            XCTAssertFalse(item.isRunByPare, name)
            XCTAssertTrue(plan.brewSteps(for: [item.id]).isEmpty, name)
            XCTAssertEqual([item.installedVersion, item.newVersion], ["1.0", "1.2"], name)
        }
    }

    func testAPinnedAppIsExplainedEvenWhenOnlyHomebrewKnowsTheNewVersion() throws {
        let item = try onlyItem(planner(outdated: [outdated(pinned: true)]).plan(apps: [app(update: nil)]))

        XCTAssertEqual(item.route.refusal?.reason, .pinnedInHomebrew)
        XCTAssertEqual([item.installedVersion, item.newVersion], ["1.0", "1.1"])
    }

    func testWithoutHomebrewAnAppKeepsItsOwnRoute() throws {
        let item = try onlyItem(UpdatePlanner(homebrew: .absent).plan(apps: [app()]))

        XCTAssertEqual(item.route.refusal, .ownUpdaterIsSafer)
    }

    // MARK: - Which cask is the app's

    func testOnlyACaskThatReallyInstalledTheAppUpgradesIt() throws {
        let other = "/Applications/Studio/Paint.app"
        let cases: [(String, InstalledApp, BrewCask, Bool)] = [
            ("same path in another case", app(path: "/applications/paint.app"), cask(), true),
            ("the cask names another path", app(), cask(paths: [other]), false),
            ("no path, same name, top of Applications", app(), cask(paths: []), true),
            ("no path, same name, in a subfolder", app(path: other), cask(paths: []), false),
            ("no path, another name", app(), cask("paintbrush", paths: []), false),
            ("not marked as Homebrew's", app(managed: false), cask(), false),
        ]
        let packages = ["paint": [outdated("paint")], "paintbrush": [outdated("paintbrush")]]
        for (name, app, cask, isHomebrews) in cases {
            let item = try onlyItem(planner(casks: [cask], outdated: packages[cask.token] ?? []).plan(apps: [app]))
            XCTAssertEqual(item.isRunByPare, isHomebrews, name)
            if !isHomebrews { XCTAssertEqual(item.route.refusal, .ownUpdaterIsSafer, name) }
        }
    }

    func testAnExactPathWinsOverACaskWithTheSameName() throws {
        let casks = [cask("paint", paths: []), cask("paint-pro")]

        let both = planner(casks: casks, outdated: [outdated("paint"), outdated("paint-pro")])

        let item = try onlyItem(both.plan(apps: [app()]))

        XCTAssertEqual(item.route.package?.name, "paint-pro")
    }

    func testAFormulaWithTheCasksNameIsNotTheApp() throws {
        let item = try onlyItem(planner(outdated: [outdated(isFormula: true)]).plan(apps: [app()]))

        XCTAssertEqual(item.route.refusal?.reason, .homebrewHasNoNewerVersion)
    }

    // MARK: - Casks that update themselves

    func testASelfUpdatingCaskNeedsTheAppsOwnWordForANewVersion() throws {
        let stale = planner(casks: [cask(autoUpdates: true)], outdated: [outdated(isAutoUpdate: true)])

        XCTAssertTrue(stale.plan(apps: [app(update: nil)]).items.isEmpty, "Homebrew's list alone may be stale")
        let item = try onlyItem(stale.plan(apps: [app()]))
        XCTAssertTrue(item.isRunByPare)
        XCTAssertTrue(item.updatesItself)
    }

    func testHomebrewsWordIsEnoughForACaskThatDoesNotUpdateItself() throws {
        let item = try onlyItem(planner(outdated: [outdated()]).plan(apps: [app(update: nil)]))

        XCTAssertEqual(item.route.package?.name, "paint")
        XCTAssertFalse(item.updatesItself)
    }

    // MARK: - Homebrew's own list

    func testHomebrewsListBecomesTheSameRows() {
        let packages = [
            outdated("wget", isFormula: true), outdated("paint"), outdated("held", pinned: true, isFormula: true),
            outdated("tidepool", isAutoUpdate: true),
        ]
        let casks = [cask(), cask("tidepool", paths: [], autoUpdates: true)]

        let apps = [app(), app("Tidepool", path: "/Applications/Tidepool.app")]

        let plan = planner(casks: casks, outdated: packages).plan(packages: packages, apps: apps)

        XCTAssertEqual(plan.items.map(\.id), ["formula:wget", "cask:paint", "cask:tidepool"], "the pinned one is left out")
        XCTAssertEqual(plan.items.map(\.name), ["wget", "paint", "tidepool"])
        XCTAssertEqual(plan.items.map(\.packageKind), [.formula, .cask, .cask])
        XCTAssertEqual(plan.items.map(\.updatesItself), [false, false, true])
        XCTAssertEqual(plan.items.map(\.installedVersion), ["1.0", "1.0", "1.0"])
        XCTAssertEqual(plan.items.map(\.newVersion), ["1.1", "1.1", "1.1"])
        XCTAssertEqual(plan.items.map { $0.app?.path }, [nil, Self.paintPath, nil], "an app is shown only at a path its cask names")
        XCTAssertEqual(plan.homebrewItems.count, 3)
        XCTAssertTrue(plan.handoffItems.isEmpty)
    }

    func testCommandsComeFromBrewBulkPlanning() {
        let packages = [outdated("wget", isFormula: true), outdated("jq", isFormula: true), outdated("paint")]
        let plan = planner(outdated: packages).plan(packages: packages)

        let all = Set(plan.items.map(\.id))
        XCTAssertEqual(plan.brewSteps(for: all), BrewBulkPlanning.upgradeSteps(for: packages))
        XCTAssertEqual(plan.brewSteps(for: all).map(\.command), [["upgrade", "--formula", "wget", "jq"], ["upgrade", "--cask", "paint"]])
        XCTAssertEqual(plan.brewSteps(for: ["formula:wget"]), [BrewBulkPlanning.upgradeStep(for: packages[0])])
        XCTAssertEqual(plan.brewSteps(for: ["formula:wget"]).map(\.command), [["upgrade", "wget"]])
        XCTAssertTrue(plan.brewSteps(for: []).isEmpty)
        XCTAssertTrue(plan.brewSteps(for: ["cask:unknown"]).isEmpty)
    }

    func testTwoAppsOfOneCaskAreNamedOnce() {
        let second = "/Applications/Paint Helper.app"
        let apps = [app(), app("Paint Helper", path: second)]

        let plan = planner(casks: [cask(paths: [Self.paintPath, second])], outdated: [outdated()]).plan(apps: apps)

        XCTAssertEqual(plan.items.map(\.id), [Self.paintPath, second])
        XCTAssertEqual(plan.brewSteps(for: [Self.paintPath, second]).map(\.command), [["upgrade", "--cask", "paint"]])
        XCTAssertEqual(plan.appPaths(for: [Self.paintPath, second]), ["paint": Self.paintPath])
    }
}
