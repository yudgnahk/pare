import XCTest
@testable import PareCore

final class UninstallBatchTests: XCTestCase {

    // MARK: - Fixtures

    private func makeApp(
        _ name: String, bundleID: String? = nil, folder: String = "/Applications", isSystemApp: Bool = false
    ) -> InstalledApp {
        InstalledApp(
            name: name, bundleID: bundleID ?? "com.test.\(name.lowercased())", version: "1", buildVersion: "1",
            path: "\(folder)/\(name).app", sizeBytes: 100, installDate: nil, lastUsed: nil,
            isMAS: false, isSystemApp: isSystemApp
        )
    }

    private func leftover(
        _ category: AppLeftoverCategory, name: String? = nil, selected: Bool? = nil, reportOnly: String? = nil
    ) -> AppLeftover {
        AppLeftover(
            path: "/fixture/\(name ?? category.rawValue)", sizeBytes: 10, category: category,
            isGroupContainer: category == .groupContainers, isSelectedByDefault: selected, reportOnlyReason: reportOnly
        )
    }

    private func checkedBatch(_ app: InstalledApp, _ leftovers: [AppLeftover]) -> UninstallBatch {
        let batch = UninstallBatch(apps: [app])
        return batch.receiving(leftovers, forApp: app.id, batchID: batch.id)
    }

    private func tickedPaths(_ batch: UninstallBatch) -> [[String]] {
        batch.items.map { $0.tickedLeftovers.map(\.path) }
    }

    // MARK: - Question

    /// The question and the button come from the same answer: will any app move?
    func testTheQuestionSaysWhetherAnyAppWillMove() {
        let apps = ["Foo", "Bar", "Baz"].map { makeApp($0) }
        let cases: [(states: [AppBundleState], blocked: Set<String>, ticked: Set<String>, question: String, onlyLeftovers: Bool)] = [
            ([.movable], [], [], "Uninstall Foo?", false),
            ([.gone], [], [], "Clean leftovers of Foo?", true),
            ([.movable, .gone], [], ["Bar"], "Uninstall 2 apps?", false),
            ([.needsAdministrator, .gone], [], ["Bar"], "Clean leftovers of Bar?", true),
            ([.gone, .gone, .needsAdministrator], [], ["Foo", "Bar"], "Clean leftovers of 2 apps?", true),
            ([.gone, .gone], [], ["Foo"], "Clean leftovers of Foo?", true),
            ([.gone, .gone], [], [], "Clean leftovers of 2 apps?", true),
            ([.movable, .gone], ["Foo"], ["Bar"], "Clean leftovers of Bar?", true),
            ([.needsAdministrator, .needsAdministrator], [], [], "Uninstall 2 apps?", false),
        ]
        for testCase in cases {
            let chosen = Array(apps.prefix(testCase.states.count))
            let states = Dictionary(uniqueKeysWithValues: zip(chosen.map(\.id), testCase.states))
            let start = UninstallBatch(apps: chosen) { testCase.blocked.contains($0.name) ? "Quit it first." : nil }
                .updatingBundleStates { states[$0.id] ?? .movable }
            let batch = chosen.filter { testCase.ticked.contains($0.name) }.reduce(start) {
                $0.receiving([leftover(.caches, name: $1.name)], forApp: $1.id, batchID: start.id)
            }
            XCTAssertEqual(batch.question, testCase.question)
            XCTAssertEqual(batch.cleansOnlyLeftovers, testCase.onlyLeftovers, testCase.question)
        }
    }

    // MARK: - Choices

    func testChoiceTicksEveryCategoryAsExpected() {
        let expected: [AppLeftoverCategory: (keepData: Bool, removeFoundData: Bool)] = [
            .caches: (true, true),
            .logs: (true, true),
            .savedState: (true, true),
            .httpStorage: (false, true),
            .support: (false, true),
            .containers: (false, true),
            .preferences: (false, true),
            .webkit: (false, true),
            .cookies: (false, true),
            .applicationScripts: (false, true),
            .groupContainers: (false, false),
            .launchAgents: (false, false),
            .launchDaemons: (false, false),
            .privilegedHelpers: (false, false),
            .other: (false, false),
        ]
        for category in AppLeftoverCategory.allCases {
            guard let row = expected[category] else { return XCTFail("no expectation for \(category)") }
            XCTAssertEqual(UninstallChoice.keepData.ticks(leftover(category)), row.keepData, category.rawValue)
            XCTAssertEqual(UninstallChoice.removeFoundData.ticks(leftover(category)), row.removeFoundData, category.rawValue)
        }
    }

    func testDerivedNamesNeedTheirOwnTickAndAReason() {
        let derived = leftover(.preferences, name: "com.test.foo.helper.plist", selected: false)
        let batch = checkedBatch(makeApp("Foo"), [derived]).applyingToAll(.removeFoundData)

        XCTAssertEqual(tickedPaths(batch), [[]])
        XCTAssertEqual(derived.note, "May belong to another app")
        XCTAssertEqual(leftover(.groupContainers).note, "Shared with related apps")
        XCTAssertEqual(leftover(.launchAgents, selected: false).note, "May run a helper you still use")
        XCTAssertNil(leftover(.support).note)
    }

    // MARK: - Report-only

    func testReportOnlyIsNeverTicked() {
        let app = makeApp("Foo")
        let blocked = leftover(.caches, selected: true, reportOnly: "In your exclusion list")
        let batch = checkedBatch(app, [blocked])

        for candidate in [
            batch,
            batch.applyingToAll(.removeFoundData),
            batch.settingLeftover(blocked.path, ticked: true, forApp: app.id),
        ] {
            XCTAssertEqual(tickedPaths(candidate), [[]])
            XCTAssertFalse(candidate.items[0].isCustom)
        }
        XCTAssertEqual(blocked.note, "In your exclusion list")
    }

    // MARK: - Protecting other apps

    func testTwoCopiesInOneBatchProtectEachOther() {
        let first = makeApp("Foo")
        let second = makeApp("Foo", folder: "/Users/u/Applications")
        let batch = UninstallBatch(apps: [first, second])

        // The inventory lost the first copy, but the batch still knows it.
        for installed in [[first, second], [second], []] {
            XCTAssertEqual(batch.scope(for: first, installedApps: installed).otherCopyPaths, [second.path])
            XCTAssertEqual(batch.scope(for: second, installedApps: installed).otherCopyPaths, [first.path])
        }
        let checked = [first, second].reduce(batch) { $0.receiving([], forApp: $1.id, batchID: batch.id) }
        XCTAssertEqual(checked.requests(installedApps: [first, second]).map(\.otherCopyPaths), [[second.path], [first.path]])
    }

    func testTryAgainStillProtectsAppsRemovedEarlier() throws {
        let removed = makeApp("Foo")
        let refused = makeApp("Bar", folder: "/Users/u/Applications")
        let retry = UninstallBatch(apps: [removed, refused]).retrying([refused.id])

        let removedID = try XCTUnwrap(removed.bundleID)
        guard removedID != refused.bundleID else { return XCTFail("the fixture apps need different bundle IDs") }
        XCTAssertEqual(retry.items.map(\.id), [refused.id])
        XCTAssertTrue(retry.scope(for: refused, installedApps: [refused]).otherBundleIDs.contains(removedID))
    }
}
