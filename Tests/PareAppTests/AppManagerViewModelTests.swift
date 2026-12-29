import Combine
import XCTest
import PareCore
@testable import PareApp

@MainActor
final class AppManagerViewModelTests: XCTestCase {

    // MARK: - Fixtures

    private func makeApp(
        name: String,
        bundleID: String? = nil,
        sizeBytes: Int64 = 0,
        installDate: Date? = nil,
        lastUsed: Date? = nil,
        isSystemApp: Bool = false,
        updateInfo: UpdateInfo? = nil
    ) -> InstalledApp {
        InstalledApp(
            name: name,
            bundleID: bundleID ?? "com.test.\(name.lowercased())",
            version: "1.0",
            buildVersion: "100",
            path: "/Applications/\(name).app",
            sizeBytes: sizeBytes,
            installDate: installDate,
            lastUsed: lastUsed,
            isMAS: false,
            isSystemApp: isSystemApp,
            updateInfo: updateInfo
        )
    }

    private func makeUpdate(bundleID: String, installed: String = "1.0", available: String = "2.0") -> UpdateInfo {
        UpdateInfo(
            bundleID: bundleID,
            installedVersion: installed,
            availableVersion: available,
            channel: .sparkle
        )
    }

    // MARK: - LoadState equality

    func testLoadStateEquality() {
        XCTAssertEqual(LoadState.idle, .idle)
        XCTAssertEqual(LoadState.loading, .loading)
        XCTAssertEqual(LoadState.loaded, .loaded)
        XCTAssertEqual(LoadState.error("x"), .error("x"))
        XCTAssertNotEqual(LoadState.error("x"), .error("y"))
        XCTAssertNotEqual(LoadState.idle, .loading)
        XCTAssertNotEqual(LoadState.loaded, .error("x"))
    }

    // MARK: - Filtering

    func testSystemAppsStayHiddenUntilAskedFor() {
        let vm = AppManagerViewModel()
        vm.apps = [
            makeApp(name: "Finder", isSystemApp: true),
            makeApp(name: "UserApp"),
        ]

        XCTAssertEqual(vm.filteredApps.map(\.name), ["UserApp"])
        vm.showSystemApps = true
        XCTAssertEqual(vm.filteredApps.count, 2)
    }

    func testFilteredAppsShowsOnlyOutdatedWhenToggled() {
        let vm = AppManagerViewModel()
        let outdated = makeApp(name: "OldApp", bundleID: "com.test.old",
                               updateInfo: makeUpdate(bundleID: "com.test.old"))
        let current = makeApp(name: "FreshApp", bundleID: "com.test.fresh",
                              updateInfo: makeUpdate(bundleID: "com.test.fresh", installed: "2.0", available: "2.0"))
        vm.apps = [outdated, current, makeApp(name: "NoInfo")]

        vm.showOnlyOutdated = true
        XCTAssertEqual(vm.filteredApps.map(\.name), ["OldApp"])
    }

    func testFilteredAppsSearchMatchesNameAndBundleID() {
        let vm = AppManagerViewModel()
        vm.apps = [
            makeApp(name: "Alpha", bundleID: "com.vendor.alpha"),
            makeApp(name: "Beta", bundleID: "com.vendor.beta"),
        ]

        vm.searchText = "alph"
        XCTAssertEqual(vm.filteredApps.map(\.name), ["Alpha"])

        vm.searchText = "vendor.beta"
        XCTAssertEqual(vm.filteredApps.map(\.name), ["Beta"])

        vm.searchText = "zzz"
        XCTAssertTrue(vm.filteredApps.isEmpty)
    }

    // MARK: - Sorting

    func testDefaultSortIsSizeDescending() {
        let vm = AppManagerViewModel()
        vm.apps = [
            makeApp(name: "Small", sizeBytes: 10),
            makeApp(name: "Big", sizeBytes: 1_000),
            makeApp(name: "Medium", sizeBytes: 100),
        ]

        XCTAssertEqual(vm.sortField, .size)
        XCTAssertFalse(vm.sortAscending)
        XCTAssertEqual(vm.filteredApps.map(\.name), ["Big", "Medium", "Small"])
    }

    func testToggleSortFlipsDirectionOnSameFieldAndResetsOnNewField() {
        let vm = AppManagerViewModel()
        vm.apps = [
            makeApp(name: "Small", sizeBytes: 10),
            makeApp(name: "Big", sizeBytes: 1_000),
        ]

        vm.toggleSort(.size)
        XCTAssertTrue(vm.sortAscending)
        XCTAssertEqual(vm.filteredApps.map(\.name), ["Small", "Big"])

        // Switching to name resets to ascending for name.
        vm.toggleSort(.name)
        XCTAssertEqual(vm.sortField, .name)
        XCTAssertTrue(vm.sortAscending)
        XCTAssertEqual(vm.filteredApps.map(\.name), ["Big", "Small"])
    }

    // MARK: - Aggregates

    func testAggregateCounters() {
        let vm = AppManagerViewModel()
        vm.apps = [
            makeApp(name: "A", bundleID: "com.t.a", sizeBytes: 100,
                    updateInfo: makeUpdate(bundleID: "com.t.a")),
            makeApp(name: "B", bundleID: "com.t.b", sizeBytes: 200),
            makeApp(name: "Sys", bundleID: "com.apple.sys", sizeBytes: 300, isSystemApp: true),
        ]

        XCTAssertEqual(vm.totalSizeBytes, 300, "The total covers the listed apps")
        vm.showSystemApps = true
        XCTAssertEqual(vm.totalSizeBytes, 600)
        XCTAssertEqual(vm.outdatedCount, 1)
    }

    // MARK: - Uninstall flow

    /// Returns one cache leftover named after the app; `Slow` waits until `gate` is signalled.
    private func makeFinder(gate: DispatchSemaphore) -> AppManagerViewModel.LeftoverFinder {
        { app, _, _ in
            if app.name == "Slow" { gate.wait() }
            return [AppLeftover(path: "/tmp/pare-test/\(app.name)", sizeBytes: 1, category: .caches)]
        }
    }

    private func makeUninstallModel(
        apps names: [String], gate: DispatchSemaphore
    ) -> AppManagerViewModel {
        let vm = AppManagerViewModel(leftoverFinder: makeFinder(gate: gate))
        vm.apps = names.map { makeApp(name: $0) }
        return vm
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertTrue(condition())
    }

    func testUninstallWaitsForEveryLeftoverCheck() async throws {
        let gate = DispatchSemaphore(value: 0)
        let vm = makeUninstallModel(apps: ["Fast", "Slow"], gate: gate)
        vm.apps.forEach { vm.setApp($0, selected: true) }

        var status: TaskStatus?
        let watch = vm.taskStatus.sink { status = $0 }
        defer { watch.cancel() }

        vm.requestUninstallSelected()
        XCTAssertEqual(status?.phase, .review)
        try await waitUntil { vm.uninstallBatch?.items.first?.isChecked == true }
        XCTAssertFalse(vm.canConfirmUninstall)
        vm.confirmUninstall()
        XCTAssertEqual(vm.uninstallState, .confirming, "Uninstall must not start before every app is checked")

        gate.signal()
        try await waitUntil { vm.canConfirmUninstall }
        XCTAssertEqual(
            vm.uninstallBatch?.items.map { $0.tickedLeftovers.map(\.path) },
            [["/tmp/pare-test/Fast"], ["/tmp/pare-test/Slow"]]
        )
    }

    func testStaleLeftoversNeverReachTheNextReview() async throws {
        let gate = DispatchSemaphore(value: 0)
        let vm = makeUninstallModel(apps: ["Slow", "Fast"], gate: gate)

        vm.requestUninstall(for: vm.apps[0])
        vm.requestUninstall(for: vm.apps[1])
        try await waitUntil { vm.canConfirmUninstall }
        gate.signal()
        try await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertEqual(vm.uninstallBatch?.items.map(\.app.name), ["Fast"])
        XCTAssertEqual(vm.uninstallBatch?.items.first?.leftovers?.map(\.path), ["/tmp/pare-test/Fast"])
    }

    func testCancelDropsAPendingLeftoverCheck() async throws {
        let gate = DispatchSemaphore(value: 0)
        let vm = makeUninstallModel(apps: ["Slow"], gate: gate)

        vm.requestUninstall(for: vm.apps[0])
        var status: TaskStatus?
        let watch = vm.taskStatus.sink { status = $0 }
        defer { watch.cancel() }
        XCTAssertEqual(status?.phase, .review)
        vm.leaveTask()
        gate.signal()
        try await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertNil(vm.uninstallBatch)
        XCTAssertNil(status)
        XCTAssertEqual(vm.uninstallState, .idle)
    }

    func testAJobInsideTheAppIsNamedWhenTheAppCannotQuit() {
        func problem(_ names: [String]) -> String? { AppManagerViewModel.quitProblem(.usedByOthers(names), app: "Paint") }
        XCTAssertEqual(problem(["python3"]), "python3 is using Paint. Quit python3 first.")
        XCTAssertEqual(problem(["clang", "python3"]), "clang, python3 are using Paint. Quit them first.")
        XCTAssertEqual(problem(["Paint"]), "Paint was started by another program. Quit it first.")
    }

    // MARK: - Feedback

    func testDismissUpdateFeedbackClearsMessage() {
        let vm = AppManagerViewModel()
        vm.updateFeedback = "Updated something"
        vm.dismissUpdateFeedback()
        XCTAssertNil(vm.updateFeedback)
    }

    func testCancelLoadReturnsToIdle() {
        let vm = AppManagerViewModel()
        vm.loadState = .loading
        vm.cancelLoad()
        XCTAssertEqual(vm.loadState, .idle)
    }
}
