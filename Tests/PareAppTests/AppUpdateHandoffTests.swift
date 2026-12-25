import AppKit
import XCTest
import PareCore
@testable import PareApp

/// Updates asked for in Apps: who gets which row, what each button opens, and the two tasks that share the page.
@MainActor
final class AppUpdateHandoffTests: XCTestCase {

    // MARK: - Fixtures

    private static let folder = "/nonexistent/pare-fixture/Applications"
    private static let storePage = URL(string: "macappstore://apps.apple.com/app/id1000000001")

    /// What the injected tools were asked to do, and what they answer.
    private final class Calls {
        var openedApps: [String] = []
        var openedStore: [String] = []
        var existing: Set<String> = []
        var versions: [String: BundleVersion] = [:]
        var versionReads: [String] = []
        var appOpens = true
    }

    private struct NoOpenApps: RunningAppsProviding {
        func runningApps() -> [RunningApp] { [] }
    }

    private let calls = Calls()

    private func path(_ name: String) -> String { "\(Self.folder)/\(name).app" }

    /// An app whose feed names build 200, or whose store page names version 2.0.
    private func app(_ name: String, channel: UpdateChannel = .sparkle, brew: Bool = false) -> InstalledApp {
        let id = "com.example.\(name.lowercased())"
        let isStore = channel == .mas
        return InstalledApp(
            name: name, bundleID: id, version: "1.0", buildVersion: "100", path: path(name), sizeBytes: 1,
            installDate: nil, lastUsed: nil, isMAS: isStore, isSystemApp: false, isHomebrewManaged: brew,
            updateInfo: UpdateInfo(
                bundleID: id, installedVersion: isStore ? "1.0" : "100", availableVersion: isStore ? "2.0" : "200",
                displayVersion: "2.0", channel: channel,
                updateURL: isStore ? Self.storePage : URL(string: "https://example.com/\(name).zip")
            )
        )
    }

    /// One app per route: own updater, pinned, the store, nothing newer in Homebrew, a cask that updates itself, a plain cask.
    private var everyRoute: [InstalledApp] {
        [
            app("Brasswork"), app("Fennel", brew: true), app("Harbor", channel: .mas), app("Lumen", brew: true),
            app("Quill", brew: true), app("Tidepool", brew: true),
        ]
    }

    private func cask(_ name: String, auto: Bool = false) -> BrewCask {
        BrewCask(
            token: name.lowercased(), version: "1.0", autoUpdates: auto, installedAppNames: ["\(name).app"], installDate: nil,
            installedAppPaths: [path(name)]
        )
    }

    private func outdated(_ token: String, pinned: Bool = false, auto: Bool = false) -> BrewOutdatedPackage {
        BrewOutdatedPackage(
            name: token, installedVersions: ["1.0"], currentVersion: "2.0", pinned: pinned, isAutoUpdate: auto, isFormula: false
        )
    }

    private var state: BrewState {
        BrewState(
            formulae: [], casks: [cask("Fennel"), cask("Lumen"), cask("Quill", auto: true), cask("Tidepool")],
            outdated: [outdated("fennel", pinned: true), outdated("quill", auto: true), outdated("tidepool")]
        )
    }

    private func makeModels(
        brew: ScriptedBrew = ScriptedBrew { _ in ScriptedBrew.ok("") }
    ) -> (homebrew: HomebrewManagerViewModel, updates: UpdateTaskModel, brew: ScriptedBrew) {
        let homebrew = HomebrewManagerViewModel(
            runner: brew.runner, activity: HomebrewActivity(),
            updater: BrewCatalogUpdater(runner: brew.runner, cacheDirectory: URL(fileURLWithPath: "/nonexistent/pare-fixture/Homebrew")),
            runningApps: NoOpenApps()
        )
        // Done must not read the real /Applications for the Adopt list.
        homebrew.loadState = .error("not loaded in tests")
        let calls = self.calls
        let tools = UpdateHandoffTools(
            openApp: { url in
                calls.openedApps.append(url.path)
                return calls.appOpens
            },
            openStore: { url in
                calls.openedStore.append(url.absoluteString)
                return true
            },
            appExists: { calls.existing.contains($0) },
            version: { path in
                calls.versionReads.append(path)
                return calls.versions[path]
            }
        )
        return (homebrew, UpdateTaskModel(homebrew: homebrew, tools: tools), brew)
    }

    /// Opens the Review the way Apps does, on a canned answer from Homebrew.
    private func open(_ apps: [InstalledApp], all: Bool, in homebrew: HomebrewManagerViewModel) {
        let plan = UpdatePlanner(homebrew: .read(state, listDay: "24 Dec")).plan(apps: apps)
        XCTAssertTrue(homebrew.openUpdates(plan, state: state, tickingSelfUpdating: !all))
    }

    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<250 where !condition() { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertTrue(condition(), file: file, line: line)
    }

    // MARK: - Rows

    func testUpdateAllGivesEachRouteItsRow() throws {
        let (homebrew, updates, brew) = makeModels()

        open(everyRoute, all: true, in: homebrew)

        let review = try XCTUnwrap(updates.review)
        let text = UpdateReviewText(review)
        XCTAssertEqual(review.destination, .apps)
        XCTAssertEqual(text.homebrewTitle, "Homebrew upgrades")
        XCTAssertEqual(text.rows.map(\.name), ["Tidepool"])
        XCTAssertEqual(text.rows.map(\.isTicked), [true])
        XCTAssertEqual(text.selfUpdating.map(\.name), ["Quill"])
        XCTAssertEqual(text.selfUpdating.map(\.isTicked), [false], "A cask that updates itself starts unticked in Update All")
        XCTAssertEqual(text.selfUpdatingNote, "Not included")
        XCTAssertEqual(text.commandLines, ["brew upgrade --cask tidepool"])
        XCTAssertEqual(text.title, "Update 5 apps", "What is ticked and what the user finishes")
        XCTAssertEqual(text.facts, "1 with Homebrew · 4 for you to finish")
        XCTAssertEqual(text.primaryTitle, "Update 1")
        XCTAssertEqual(text.runningTitle, "Updating Tidepool")
        XCTAssertEqual(text.warnings, ["Homebrew may quit open apps. Save your work first."])
        XCTAssertFalse(text.runsNothing)

        let rows = updates.handoffRows
        XCTAssertEqual(rows.map(\.name), ["Brasswork", "Fennel", "Harbor", "Lumen"])
        XCTAssertEqual(rows.map(\.reason), [
            "It has its own updater.", "Fennel is pinned in Homebrew, so it stays as it is.", "From the App Store.",
            "Homebrew has no newer version of Lumen yet. Its list is from 24 Dec.",
        ])
        XCTAssertEqual(rows.map(\.button), ["Open Brasswork", nil, "Open App Store", "Open Lumen"], "Pinned has no button")
        XCTAssertEqual(rows.map(\.installed), ["1.0", "1.0", "1.0", "1.0"])
        XCTAssertEqual(rows.map(\.new), ["2.0", "2.0", "2.0", "2.0"])
        XCTAssertEqual(rows.map(\.isUpdated), [false, false, false, false])
        XCTAssertTrue(brew.commands.isEmpty, "A Review runs nothing")

        updates.toggle(path("Quill"))
        XCTAssertEqual(Set(updates.review?.steps.flatMap(\.targets).map(\.token) ?? []), ["quill", "tidepool"])
        XCTAssertEqual(updates.review?.steps.count, 1, "Many apps are one command, as Upgrade All")
        updates.toggle(path("Harbor"))
        XCTAssertEqual(updates.review?.ticked, [path("Quill"), path("Tidepool")], "A row the user finishes has no tick")
    }

    func testOneRowTicksTheAppTheUserAskedFor() throws {
        let (homebrew, updates, _) = makeModels()

        open([app("Quill", brew: true)], all: false, in: homebrew)

        let text = UpdateReviewText(try XCTUnwrap(updates.review))
        XCTAssertEqual(text.selfUpdating.map(\.isTicked), [true])
        XCTAssertNil(text.selfUpdatingNote)
        XCTAssertEqual(text.title, "Update Quill")
        XCTAssertEqual(text.facts, "1 with Homebrew")
        XCTAssertEqual(text.commandLines, ["brew upgrade --cask quill"])
        XCTAssertTrue(updates.handoffRows.isEmpty)
        XCTAssertEqual(UpdateTaskText.reviewFooter(text, waitingFor: nil, confirm: {}).primary?.title, "Update 1")
        XCTAssertEqual(updates.shownStatus?.label, "Update Quill")
    }

    func testAPlanOfHandOversHasNoPrimary() throws {
        let (homebrew, updates, brew) = makeModels()

        open([app("Fennel", brew: true), app("Harbor", channel: .mas)], all: true, in: homebrew)

        let text = UpdateReviewText(try XCTUnwrap(updates.review))
        XCTAssertTrue(text.runsNothing)
        XCTAssertFalse(text.isEmpty)
        XCTAssertNil(text.homebrewTitle)
        XCTAssertEqual(text.title, "Update 2 apps")
        XCTAssertEqual(text.facts, "2 for you to finish")
        XCTAssertTrue(text.commandLines.isEmpty)
        XCTAssertTrue(text.warnings.isEmpty)
        let footer = UpdateTaskText.reviewFooter(text, waitingFor: nil, confirm: {})
        XCTAssertNil(footer.primary, "Only the frame's way out")
        XCTAssertEqual(footer.leaveTitle, "Done", "Nothing is asked, so there is nothing to cancel")
        XCTAssertEqual(updates.shownStatus?.phase, .review)

        updates.confirm()
        XCTAssertNotNil(updates.review, "Nothing to run, nothing starts")
        XCTAssertNil(homebrew.taskRun)

        updates.openHandoff(path("Fennel"))
        XCTAssertTrue(calls.openedApps.isEmpty, "A pinned app is opened by nothing")
        XCTAssertNil(updates.handoffRows[0].said)
        XCTAssertTrue(brew.commands.isEmpty)
    }

    func testOneHandOverIsNamedInTheTitle() throws {
        let (homebrew, updates, _) = makeModels()
        open([app("Harbor", channel: .mas)], all: false, in: homebrew)
        XCTAssertEqual(UpdateReviewText(try XCTUnwrap(updates.review)).title, "Update Harbor")
    }

    // MARK: - The buttons

    func testOpenLaunchesTheListedBundleAndSaysSo() async throws {
        let (homebrew, updates, _) = makeModels()
        open([app("Brasswork"), app("Harbor", channel: .mas)], all: true, in: homebrew)
        let brasswork = path("Brasswork")

        updates.openHandoff(brasswork)
        XCTAssertEqual(calls.openedApps, [], "A bundle that is gone is not opened")
        XCTAssertEqual(updates.handoffRows[0].said, "Pare can't find Brasswork any more.")

        calls.existing = [brasswork]
        updates.openHandoff(brasswork)
        try await waitUntil { updates.handoffRows[0].said == "Opened Brasswork. Choose Check for Updates in its menu." }
        XCTAssertEqual(calls.openedApps, [brasswork], "The exact path from the list")

        calls.appOpens = false
        updates.openHandoff(brasswork)
        try await waitUntil { updates.handoffRows[0].said == "Brasswork did not open." }

        updates.openHandoff(path("Harbor"))
        XCTAssertEqual(calls.openedStore, ["macappstore://apps.apple.com/app/id1000000001"])
        XCTAssertEqual(updates.handoffRows[1].said, "Opened the App Store. Update Harbor there.")
        XCTAssertEqual(calls.openedApps.count, 2, "The store row never launches the app")

        updates.openHandoff("unknown")
        XCTAssertEqual(calls.openedStore.count, 1)
    }

    func testOnlyAStoreAddressIsOpened() {
        XCTAssertEqual(UpdateHandoffText.storePage(Self.storePage), Self.storePage)
        XCTAssertEqual(UpdateHandoffText.storePage(nil)?.absoluteString, "macappstore://showUpdatesPage")
        let download = URL(string: "https://example.com/Harbor.dmg")
        XCTAssertEqual(UpdateHandoffText.storePage(download)?.absoluteString, "macappstore://showUpdatesPage")
        for name in UpdateHandoffText.symbols + ["arrow.up.circle", "arrow.up.circle.fill"] {
            XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil), "\(name) is not an SF Symbol")
        }
    }

    // MARK: - Versions read again

    func testARowIsUpdatedOnlyWhenItsBundleHoldsTheNewVersion() {
        let (homebrew, updates, _) = makeModels()
        open([app("Brasswork"), app("Harbor", channel: .mas), app("Lumen", brew: true), app("Tidepool", brew: true)], all: true, in: homebrew)
        let (brasswork, harbor, lumen) = (path("Brasswork"), path("Harbor"), path("Lumen"))

        calls.versions = [
            brasswork: BundleVersion(short: "2.0", build: "150"), harbor: BundleVersion(short: "1.0", build: "100"),
        ]
        updates.recheckHandoffs()
        XCTAssertEqual(updates.handoffRows.map(\.isUpdated), [false, false, false], "A feed that names a build is compared by build")
        XCTAssertEqual(calls.versionReads, [brasswork, harbor, lumen], "Only the rows the user finishes are read")

        calls.versions = [
            brasswork: BundleVersion(short: "2.0", build: "200"), harbor: BundleVersion(short: "2.1", build: "7"),
        ]
        updates.recheckHandoffs()
        XCTAssertEqual(updates.handoffRows.map(\.isUpdated), [true, true, false], "The new version or a higher one")
        XCTAssertEqual(updates.handoffRows.map(\.button), [nil, nil, "Open Lumen"])

        calls.versionReads = []
        updates.recheckHandoffs()
        XCTAssertEqual(calls.versionReads, [lumen], "A finished row is not read again")
    }

    func testHandOversStayThroughTheRunAndLeaveWithTheTask() throws {
        let (homebrew, updates, _) = makeModels()
        open([app("Harbor", channel: .mas), app("Tidepool", brew: true)], all: true, in: homebrew)
        let review = try XCTUnwrap(updates.review)
        updates.leaveTask()
        XCTAssertTrue(updates.handoffRows.isEmpty)

        // A finished run as the engine leaves it, with the Review it came from.
        let target = BrewTarget(token: "tidepool", isFormula: false)
        let run = BrewTaskRun(kind: .upgrade, runningTitle: "Updating Tidepool", targets: [target], destination: .apps)
        homebrew.applySnapshotOperation(.succeeded, log: [], run: run)
        updates.applySnapshotHandoffs(UpdateHandoffState(), confirmed: review)

        XCTAssertEqual(updates.shownStatus?.phase, .result)
        XCTAssertEqual(updates.shownStatus?.destination, .apps)
        XCTAssertEqual(updates.handoffRows.map(\.name), ["Harbor"], "Still to do")
        XCTAssertEqual(updates.handoffRows.map(\.button), ["Open App Store"])
        updates.openHandoff(path("Harbor"))
        XCTAssertEqual(calls.openedStore.count, 1, "The button works in the Result too")

        var closed: [AppDestination] = []
        updates.onClosed = { closed.append($0) }
        updates.leaveTask()
        XCTAssertEqual(closed, [.apps], "Apps reads its list again")
        XCTAssertTrue(updates.handoffRows.isEmpty)
        XCTAssertEqual(updates.handoff, UpdateHandoffState())
    }

    // MARK: - From the Apps list

    func testUpdateAllAsksHomebrewOnce() async throws {
        let info = """
        {"formulae": [], "casks": [
          {"token": "tidepool", "version": "2.0", "installed": "1.0", "auto_updates": false,
           "artifacts": [{"app": ["Tidepool.app"], "target": "\(path("Tidepool"))"}]},
          {"token": "quill", "version": "2.0", "installed": "1.0", "auto_updates": true,
           "artifacts": [{"app": ["Quill.app"], "target": "\(path("Quill"))"}]}]}
        """
        let brew = ScriptedBrew { arguments in
            switch arguments.first {
            case "info": return ScriptedBrew.ok(info)
            case "outdated": return ScriptedBrew.outdated(casks: ["tidepool", "quill"])
            default: return ScriptedBrew.ok("")
            }
        }
        let (homebrew, updates, _) = makeModels(brew: brew)
        let model = UninstallTestKit.model(apps: ["Paint"])
        model.homebrew = homebrew
        model.apps = model.apps + [app("Tidepool", brew: true), app("Quill", brew: true), app("Harbor", channel: .mas)]

        model.updateAll()
        XCTAssertTrue(model.isAskingForAllUpdates, "The button shows that it works")
        XCTAssertEqual(model.updatingAppIDs, [path("Tidepool"), path("Quill"), path("Harbor")])
        model.updateAll()
        model.updateApp(model.apps[1])
        try await waitUntil { updates.review != nil }

        XCTAssertEqual(brew.commands.filter { $0.first == "outdated" }.count, 1, "Homebrew is read once, and a second click does nothing")
        XCTAssertFalse(model.isAskingForAllUpdates)
        XCTAssertTrue(model.updatingAppIDs.isEmpty)
        let review = try XCTUnwrap(updates.review)
        XCTAssertEqual(review.destination, .apps)
        XCTAssertEqual(review.plan.items.map(\.name), ["Harbor", "Quill", "Tidepool"], "Only apps with an update, by name")
        XCTAssertEqual(review.tickedItems.map(\.name), ["Tidepool"])
        XCTAssertEqual(review.steps.map(\.command), [["upgrade", "--cask", "tidepool"]])
        XCTAssertEqual(brew.commands.filter { $0.first == "upgrade" }, [])
        XCTAssertNil(model.updateFeedback)
    }

    func testHomebrewIsNotAskedWhenNoAppIsItsOwn() async throws {
        let (homebrew, updates, brew) = makeModels()
        let model = UninstallTestKit.model(apps: [])
        model.homebrew = homebrew
        model.apps = [app("Harbor", channel: .mas), app("Brasswork")]

        model.updateApp(model.apps[0])
        try await waitUntil { updates.review != nil }

        XCTAssertTrue(brew.commands.isEmpty)
        XCTAssertEqual(updates.handoffRows.map(\.button), ["Open App Store"])
        XCTAssertTrue(calls.openedStore.isEmpty, "No page opens by itself")
        XCTAssertTrue(calls.openedApps.isEmpty)
    }

    func testAHomebrewThatCannotBeReadIsSaidOnTheRow() async throws {
        let (homebrew, updates, brew) = makeModels(brew: ScriptedBrew { _ in ScriptedBrew.ok("not json") })
        let model = UninstallTestKit.model(apps: [])
        model.homebrew = homebrew
        model.apps = [app("Tidepool", brew: true)]

        model.updateApp(model.apps[0])
        try await waitUntil { updates.review != nil }

        XCTAssertEqual(updates.handoffRows.map(\.reason), ["Pare couldn't ask Homebrew about this app."])
        XCTAssertEqual(updates.handoffRows.map(\.button), ["Open Tidepool"])
        XCTAssertEqual(brew.commands.filter { $0.first == "upgrade" }, [])
    }

    func testTheListIsReadAgainOnlyWhenABundleChanged() {
        let model = UninstallTestKit.model(apps: ["Paint"])
        model.apps = model.apps + [app("Harbor", channel: .mas), app("Brasswork")]
        let harbor = path("Harbor")
        let listed = BundleVersion(short: "1.0", build: "100")

        model.bundleVersion = { _ in listed }
        XCTAssertFalse(model.updatedBundlesChanged)
        var read: [String] = []
        model.bundleVersion = { path in
            read.append(path)
            return path == harbor ? BundleVersion(short: "2.0", build: "200") : listed
        }
        XCTAssertTrue(model.updatedBundlesChanged)
        XCTAssertFalse(read.contains("/Applications/Paint.app"), "Only apps with an update are read")
        model.bundleVersion = { _ in nil }
        XCTAssertTrue(model.updatedBundlesChanged, "A bundle that is gone is a change")
    }

    // MARK: - One screen over Apps

    func testAnUpdateOverAppsRefusesTheUninstall() async throws {
        let (homebrew, updates, _) = makeModels()
        let model = UninstallTestKit.model(apps: ["Paint"])
        model.homebrew = homebrew
        model.updateTaskOnPage = { [weak updates] in updates?.shownStatus.flatMap { $0.destination == .apps ? $0 : nil } }
        var said: [String] = []
        model.onRefusedRequest = { said.append($0) }
        let harbor = app("Harbor", channel: .mas)
        model.apps = model.apps + [harbor]

        model.updateApp(harbor)
        try await waitUntil { updates.review != nil }
        model.requestUninstall(for: model.apps[0])
        model.setApp(model.apps[0], selected: true)
        model.requestUninstallSelected()
        XCTAssertNil(model.uninstallBatch, "Review")
        XCTAssertEqual(said, Array(repeating: "Finish “Update Harbor” first.", count: 2))
        updates.leaveTask()

        let target = BrewTarget(token: "tidepool", isFormula: false)
        let run = BrewTaskRun(kind: .upgrade, runningTitle: "Updating Tidepool", targets: [target], destination: .apps)
        homebrew.applySnapshotOperation(.running(label: "Upgrade Packages…"), log: [], run: run)
        let running = try XCTUnwrap(updates.shownStatus?.label)
        model.requestUninstall(for: model.apps[0])
        XCTAssertNil(model.uninstallBatch, "Progress")
        XCTAssertEqual(said.last, "Finish “\(running)” first.")

        homebrew.applySnapshotOperation(.succeeded, log: [], run: run)
        let result = try XCTUnwrap(updates.shownStatus?.label)
        model.requestUninstall(for: model.apps[0])
        XCTAssertNil(model.uninstallBatch, "An unread Result")
        XCTAssertEqual(said.last, "Close “\(result)” first.")

        // The same run over Homebrew's tab leaves Apps free.
        homebrew.applySnapshotOperation(.succeeded, log: [], run: BrewTaskRun(kind: .upgrade, runningTitle: "Upgrading wget", targets: [target]))
        model.requestUninstall(for: model.apps[0])
        XCTAssertNotNil(model.uninstallBatch)
        XCTAssertEqual(said.count, 4)
    }

    func testAnUninstallOverAppsRefusesTheUpdate() async throws {
        let (homebrew, updates, brew) = makeModels()
        let uninstaller = RecordingUninstaller(held: true)
        let model = UninstallTestKit.model(apps: ["Paint"], uninstaller: uninstaller)
        model.homebrew = homebrew
        var said: [String] = []
        model.onRefusedRequest = { said.append($0) }
        let harbor = app("Harbor", channel: .mas)
        model.apps = model.apps + [harbor]

        func refused(_ first: String, _ phase: TaskPhase, line: UInt = #line) throws {
            let shown = try XCTUnwrap(model.shownUninstall, line: line)
            XCTAssertEqual(shown.phase, phase, line: line)
            model.updateApp(harbor)
            model.updateAll()
            XCTAssertEqual(Array(said.suffix(2)), Array(repeating: "\(first) “\(shown.label)” first.", count: 2), line: line)
            XCTAssertTrue(model.updatingAppIDs.isEmpty, "Homebrew is not even asked", line: line)
        }

        model.setApp(model.apps[0], selected: true)
        model.requestUninstallSelected()
        try await waitUntil { model.canConfirmUninstall }
        try refused("Finish", .review)

        model.confirmUninstall()
        try refused("Finish", .progress)

        uninstaller.release()
        try await waitUntil { model.uninstallState == .finished }
        try refused("Close", .result)

        XCTAssertNil(updates.review, "Never a Review that waits unseen")
        XCTAssertTrue(brew.commands.isEmpty)
        model.closeUninstall()
        model.updateApp(harbor)
        try await waitUntil { updates.review != nil }
        XCTAssertEqual(said.count, 6)
    }
}
