import XCTest
@testable import PareCore

final class UninstallGroupsTests: XCTestCase {

    // MARK: - Fixtures

    private let app = InstalledApp(
        name: "Tidepool", bundleID: "com.test.tidepool", version: "1", buildVersion: "1",
        path: "/Applications/Tidepool.app", sizeBytes: 100, installDate: nil, lastUsed: nil,
        isMAS: false, isSystemApp: false
    )

    private func leftover(
        _ category: AppLeftoverCategory, name: String? = nil, selected: Bool? = nil, reportOnly: String? = nil,
        matchReason: String? = nil
    ) -> AppLeftover {
        AppLeftover(
            path: "/fixture/\(name ?? category.rawValue)", sizeBytes: 10, category: category,
            isGroupContainer: category == .groupContainers, isSelectedByDefault: selected,
            reportOnlyReason: reportOnly, matchReason: matchReason
        )
    }

    private func batch(
        _ leftovers: [AppLeftover], state: AppBundleState = .movable, blocked: String? = nil
    ) -> UninstallBatch {
        let empty = UninstallBatch(apps: [app]) { _ in blocked }.updatingBundleStates { _ in state }
        return empty.receiving(leftovers, forApp: app.id, batchID: empty.id)
    }

    private func groups(_ batch: UninstallBatch) -> [UninstallGroup] {
        UninstallGroups.groups(for: batch.items[0])
    }

    private func group(_ kind: UninstallGroupKind, in batch: UninstallBatch) -> UninstallGroup? {
        groups(batch).first { $0.kind == kind }
    }

    /// Everything the engine would be told, and what the Review would show as the choice.
    private func signature(_ batch: UninstallBatch) -> [String] {
        let requests = batch.requests(installedApps: [app])
        return batch.items.map { "\($0.choiceTitle)|\($0.isCustom)|\($0.totalBytes)" }
            + requests.map { "ticked:" + $0.leftovers.map(\.path).joined(separator: ",") }
            + requests.map { "unticked:" + $0.unticked.map(\.path).joined(separator: ",") }
    }

    /// One of everything: each tickable group has two members, so "mixed" can happen.
    private var everything: [AppLeftover] {
        [
            leftover(.caches), leftover(.logs), leftover(.savedState),
            leftover(.support), leftover(.preferences), leftover(.cookies),
            leftover(.launchAgents, selected: false), leftover(.launchAgents, name: "agent-2", selected: false),
            leftover(.groupContainers), leftover(.groupContainers, name: "group-2"),
            leftover(.preferences, name: "derived.plist", selected: false),
            leftover(.support, name: "by-name", selected: false, matchReason: AppUninstaller.nameMatchReason),
            leftover(.launchDaemons, reportOnly: AppUninstaller.systemLaunchItemReason),
            leftover(.privilegedHelpers, reportOnly: AppUninstaller.systemLaunchItemReason),
            leftover(.containers, reportOnly: AppUninstaller.vmDataReason),
            leftover(.caches, name: "excluded", reportOnly: AppUninstaller.excludedReason),
        ]
    }

    private let tickableKinds: [UninstallGroupKind] = [.disposable, .userData, .backgroundHelper, .shared, .uncertain]

    // MARK: - One group each

    func testEveryCategoryLandsInExactlyOneGroup() {
        let expected: [AppLeftoverCategory: UninstallGroupKind] = [
            .caches: .disposable, .logs: .disposable, .savedState: .disposable,
            .support: .userData, .containers: .userData, .preferences: .userData, .webkit: .userData,
            .httpStorage: .userData, .cookies: .userData, .applicationScripts: .userData,
            .groupContainers: .shared, .launchAgents: .backgroundHelper,
            .launchDaemons: .uncertain, .privilegedHelpers: .uncertain, .other: .uncertain,
        ]
        for category in AppLeftoverCategory.allCases {
            guard let kind = expected[category] else { return XCTFail("no expectation for \(category)") }
            XCTAssertEqual(UninstallGroups.kind(of: leftover(category)), kind, category.rawValue)
        }
    }

    func testEveryLeftoverIsListedOnceWhateverItsFlags() {
        let reasons: [String?] = [nil, AppUninstaller.systemLaunchItemReason, AppUninstaller.excludedReason]
        var all: [AppLeftover] = []
        for category in AppLeftoverCategory.allCases {
            for (index, reason) in reasons.enumerated() {
                for selected in [true, false] {
                    all.append(leftover(category, name: "\(category.rawValue)-\(index)-\(selected)", selected: selected, reportOnly: reason))
                }
            }
        }
        let listed = groups(batch(all)).flatMap { group in group.members.map { (group.kind, $0) } }

        XCTAssertEqual(listed.map { $0.1.path }.sorted(), all.map(\.path).sorted())
        for (kind, member) in listed {
            XCTAssertEqual(UninstallGroups.kind(of: member), kind, member.path)
        }
    }

    func testAnUnsureMatchNeverJoinsAGroupTheChoiceTicks() {
        for category in AppLeftoverCategory.allCases {
            let kind = UninstallGroups.kind(of: leftover(category, selected: false))
            XCTAssertEqual(kind.section, .yourChoice, category.rawValue)
        }
    }

    // MARK: - Report-only

    func testAReportOnlyPathIsNeverInATickableGroup() {
        let reasons = [
            AppUninstaller.systemLaunchItemReason, AppUninstaller.excludedReason, AppUninstaller.vmDataReason,
            AppUninstaller.neverCleanReason, AppUninstaller.vmUncheckedReason, AppUninstaller.adminReason,
            AppUninstaller.knownDataReason("Tidepool"), "Shared with the copy of Tidepool at /Applications/Old/Tidepool.app",
        ]
        for category in AppLeftoverCategory.allCases {
            for reason in reasons {
                let kind = UninstallGroups.kind(of: leftover(category, reportOnly: reason))
                XCTAssertFalse(kind.isTickable, "\(category.rawValue), \(reason)")
                XCTAssertEqual(kind.section, .stays, "\(category.rawValue), \(reason)")
            }
        }
        for group in groups(batch(everything)) where group.members.contains(where: \.isReportOnly) {
            XCTAssertNil(group.tick, group.id)
            XCTAssertTrue(group.members.allSatisfy(\.isReportOnly), group.id)
        }
    }

    func testStaysHasOneGroupPerReasonAndSystemFilesItsOwn() {
        let stays = groups(batch(everything)).filter { $0.kind.section == .stays }

        XCTAssertEqual(stays.map(\.kind), [
            .systemFiles, .stays(reason: AppUninstaller.vmDataReason), .stays(reason: AppUninstaller.excludedReason),
        ])
        XCTAssertEqual(stays.map(\.members.count), [2, 1, 1])
        XCTAssertEqual(stays[0].notes, [AppUninstaller.systemLaunchItemReason])
        XCTAssertEqual(stays[2].kind.title, "In your exclusion list")
    }

    func testTickingAGroupThatStaysChangesNothing() {
        let start = batch(everything)
        for kind in groups(start).map(\.kind) where !kind.isTickable {
            XCTAssertEqual(signature(start.settingGroup(kind, ticked: true, forApp: app.id)), signature(start), "\(kind)")
        }
    }

    // MARK: - Ticks

    func testWhatStartsUntickedStaysUntickedUnderBothChoices() {
        for choice in UninstallChoice.allCases {
            let chosen = batch(everything).applyingToAll(choice)
            XCTAssertEqual(group(.backgroundHelper, in: chosen)?.tick, .off, choice.rawValue)
            XCTAssertEqual(group(.shared, in: chosen)?.tick, .off, choice.rawValue)
            XCTAssertEqual(group(.uncertain, in: chosen)?.tick, .off, choice.rawValue)
            XCTAssertEqual(group(.disposable, in: chosen)?.tick, .on, choice.rawValue)
            XCTAssertEqual(group(.userData, in: chosen)?.tick, choice == .keepData ? .off : .on, choice.rawValue)
            XCTAssertEqual(group(.app, in: chosen)?.tick, .on, choice.rawValue)
        }
    }

    func testAGroupTickIsOnOffOrMixed() {
        let start = batch(everything)
        let one = start.settingLeftover("/fixture/Application Support", ticked: true, forApp: app.id)
        let all = one.settingGroup(.userData, ticked: true, forApp: app.id)
        let none = all.settingGroup(.userData, ticked: false, forApp: app.id)

        XCTAssertEqual(group(.userData, in: start)?.tick, .off)
        XCTAssertEqual(group(.userData, in: one)?.tick, .mixed)
        XCTAssertEqual(group(.userData, in: all)?.tick, .on)
        XCTAssertEqual(group(.userData, in: none)?.tick, .off)
    }

    func testTickingAGroupIsTickingEachOfItsPaths() {
        let base = batch(everything)
        let starts: [(name: String, batch: UninstallBatch)] = [
            ("default", base),
            ("remove found data", base.applyingToAll(.removeFoundData)),
            ("custom", base.settingLeftover("/fixture/Logs", ticked: false, forApp: app.id)
                .settingLeftover("/fixture/agent-2", ticked: true, forApp: app.id)),
        ]
        for start in starts {
            for kind in tickableKinds {
                for ticked in [true, false] {
                    let members = group(kind, in: start.batch)?.members ?? []
                    XCTAssertFalse(members.isEmpty, "\(kind)")
                    let byPath = members.reduce(start.batch) { $0.settingLeftover($1.path, ticked: ticked, forApp: app.id) }
                    let byGroup = start.batch.settingGroup(kind, ticked: ticked, forApp: app.id)
                    XCTAssertEqual(signature(byGroup), signature(byPath), "\(start.name), \(kind), \(ticked)")
                }
            }
        }
    }

    func testAGroupTickNeverTouchesAnotherGroup() {
        let starts = [batch(everything), batch(everything).applyingToAll(.removeFoundData)]
        for start in starts {
            for kind in tickableKinds {
                for ticked in [true, false] {
                    let changed = start.settingGroup(kind, ticked: ticked, forApp: app.id)
                    let own = Set(group(kind, in: start)?.members.map(\.path) ?? [])
                    let before = Set(start.items[0].tickedLeftovers.map(\.path))
                    let after = Set(changed.items[0].tickedLeftovers.map(\.path))

                    XCTAssertEqual(after.subtracting(own), before.subtracting(own), "\(kind), \(ticked)")
                    XCTAssertEqual(after.intersection(own), ticked ? own : [], "\(kind), \(ticked)")
                }
            }
        }
    }

    func testAGroupTickKeepsTheCustomRule() {
        let start = batch(everything)
        let ticked = start.settingGroup(.userData, ticked: true, forApp: app.id)
        let back = ticked.settingGroup(.userData, ticked: false, forApp: app.id)
        let helper = start.settingGroup(.backgroundHelper, ticked: true, forApp: app.id)

        XCTAssertEqual(ticked.items[0].choiceTitle, "Custom")
        XCTAssertEqual(back.items[0].choiceTitle, "Keep data")
        XCTAssertFalse(back.items[0].isCustom)
        XCTAssertEqual(helper.items[0].choiceTitle, "Custom")
        XCTAssertEqual(helper.setting(.keepData, forApp: app.id).items[0].tickedLeftovers.map(\.path).sorted(),
                       start.items[0].tickedLeftovers.map(\.path).sorted())
    }

    func testAGroupTickForAnotherAppChangesNothing() {
        let start = batch(everything)
        XCTAssertEqual(signature(start.settingGroup(.userData, ticked: true, forApp: "/Applications/Other.app")), signature(start))
    }

    // MARK: - The app

    func testTheAppIsListedOnlyWhenItWillMove() {
        XCTAssertEqual(groups(batch([])).map(\.kind), [.app])
        XCTAssertEqual(groups(batch([])).first?.sizeBytes, 100)
        XCTAssertNil(group(.app, in: batch([leftover(.caches)], state: .gone)))
        XCTAssertNil(group(.app, in: batch([leftover(.caches)], state: .needsAdministrator)))
        XCTAssertNil(group(.app, in: batch([leftover(.caches)], blocked: "Only a link.")))
        XCTAssertTrue(groups(batch([], state: .gone)).isEmpty)
    }

    func testAClosedRowCountsWhatWouldMove() {
        XCTAssertEqual(batch(everything).items[0].summary, "App + 3 items")
        XCTAssertEqual(batch([]).items[0].summary, "App only")
        XCTAssertEqual(batch([leftover(.caches)]).items[0].summary, "App + 1 item")
        XCTAssertEqual(batch([leftover(.caches), leftover(.logs)], state: .gone).items[0].summary, "2 items")
    }

    func testNoGroupsBeforeTheLeftoverCheckEnds() {
        let unchecked = UninstallBatch(apps: [app])
        XCTAssertEqual(UninstallGroups.groups(for: unchecked.items[0]).map(\.kind), [.app])
    }

    func testGroupsComeInReadingOrderWithTheirSizes() {
        let listed = groups(batch(everything))

        XCTAssertEqual(listed.map(\.kind.section), [.trash, .trash, .trash, .yourChoice, .yourChoice, .yourChoice, .stays, .stays, .stays])
        XCTAssertEqual(listed.prefix(6).map(\.kind), [.app, .disposable, .userData, .backgroundHelper, .shared, .uncertain])
        XCTAssertEqual(listed.map(\.sizeBytes), [100, 30, 30, 20, 20, 20, 20, 10, 10])
    }

    // MARK: - Notes on the group row

    func testAGroupSaysWhatItsMembersWarnAbout() {
        let start = batch(everything)

        XCTAssertEqual(group(.disposable, in: start)?.notes, [])
        XCTAssertEqual(group(.userData, in: start)?.notes, ["Kept by “Keep data”. Can hold sign-ins."])
        XCTAssertEqual(group(.backgroundHelper, in: start)?.notes, ["May run a helper you still use"])
        // The title of the group already says it.
        XCTAssertEqual(group(.shared, in: start)?.notes, [])
        XCTAssertEqual(group(.uncertain, in: start)?.notes, ["May belong to another app", "Matched by app name only"])
    }

    func testEveryMemberNoteIsOnItsGroupRowOrIsItsTitle() {
        for group in groups(batch(everything)) {
            for note in group.members.compactMap(\.note) {
                XCTAssertTrue(group.notes.contains(note) || group.kind.title == note, "\(group.id): \(note)")
            }
        }
    }

    func testSettingsSayThatTheChoiceKeepsThemOnlyWhileItDoes() {
        let start = batch(everything)
        let removing = start.applyingToAll(.removeFoundData)
        let custom = start.settingLeftover("/fixture/Application Support", ticked: true, forApp: app.id)

        XCTAssertEqual(group(.userData, in: removing)?.notes, ["Can hold sign-ins."])
        XCTAssertEqual(group(.userData, in: custom)?.notes, ["Can hold sign-ins."])
    }

    func testAnotherCopyIsNamedAndItsDataStays() {
        let reason = "Shared with the copy of Tidepool at /Applications/Old/Tidepool.app"
        let shared = batch([leftover(.caches, reportOnly: reason), leftover(.support, reportOnly: reason)])

        XCTAssertEqual(shared.items[0].otherCopyPath, "/Applications/Old/Tidepool.app")
        XCTAssertEqual(groups(shared).map(\.kind), [.app, .stays(reason: reason)])
        XCTAssertEqual(groups(shared).last?.kind.title, reason)
        XCTAssertNil(batch(everything).items[0].otherCopyPath)
        XCTAssertEqual(AppUninstaller.sharedCopyReason(appName: "Tidepool", otherCopyPaths: ["/Applications/Old/Tidepool.app"]), reason)
    }

    // MARK: - Result

    func testKeptLeftoversAreGroupedLikeTheReview() {
        let leftovers = everything
        let kept = [
            AppUninstallSkip(path: "/fixture/Application Support", reason: "Kept by your choice"),
            AppUninstallSkip(path: "/fixture/Caches", reason: "In use by Tidepool Helper"),
            AppUninstallSkip(path: "/fixture/Preferences", reason: "Kept by your choice"),
            AppUninstallSkip(path: "/fixture/Launch Daemons", reason: AppUninstaller.systemLaunchItemReason),
            AppUninstallSkip(path: "/Applications/Suite", reason: AppUninstaller.emptyFolderReason),
        ]
        let grouped = UninstallGroups.keptGroups(kept, leftovers: leftovers)

        XCTAssertEqual(grouped.map(\.title), ["Caches, logs, window state", "Settings and data", "System files", "Other"])
        XCTAssertEqual(grouped.map(\.kept.count), [1, 2, 1, 1])
        XCTAssertEqual(grouped[1].reasons, ["Kept by your choice"])
        XCTAssertEqual(grouped[1].kept.map(\.path), ["/fixture/Application Support", "/fixture/Preferences"])
        XCTAssertEqual(grouped.flatMap(\.kept), [kept[1], kept[0], kept[2], kept[3], kept[4]])
        XCTAssertTrue(UninstallGroups.keptGroups([], leftovers: leftovers).isEmpty)
    }
}
