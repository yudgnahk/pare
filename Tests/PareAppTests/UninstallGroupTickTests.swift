import XCTest
import PareCore
@testable import PareApp

/// Two apps' worth of leftovers with every group of the Review.
enum UninstallGroupFixture {
    /// File names by group; two per tickable group, so a group can be half ticked.
    static let files: [(kind: UninstallGroupKind, category: AppLeftoverCategory, names: [String])] = [
        (.disposable, .caches, ["Caches"]),
        (.disposable, .logs, ["Logs"]),
        (.userData, .support, ["Support"]),
        (.userData, .preferences, ["Settings.plist"]),
        (.backgroundHelper, .launchAgents, ["Agent-1.plist", "Agent-2.plist"]),
        (.shared, .groupContainers, ["Group-1", "Group-2"]),
        (.uncertain, .support, ["Derived-1", "Derived-2"]),
        (.systemFiles, .launchDaemons, ["Daemon.plist"]),
        (.stays(reason: "In your exclusion list"), .caches, ["Excluded"]),
    ]

    static let groupTickKinds: [UninstallGroupKind] = [.disposable, .userData, .backgroundHelper]
    static let pathTickKinds: [UninstallGroupKind] = [.shared, .uncertain]

    static func path(_ name: String, of app: InstalledApp) -> String { "/tmp/pare-test/\(app.name)/\(name)" }

    static func leftovers(of app: InstalledApp) -> [AppLeftover] {
        files.flatMap { entry in
            entry.names.map { name in
                AppLeftover(
                    path: path(name, of: app), sizeBytes: 1, category: entry.category,
                    isGroupContainer: entry.category == .groupContainers,
                    isSelectedByDefault: entry.kind.section == .trash,
                    reportOnlyReason: reason(of: entry.kind)
                )
            }
        }
    }

    static func reason(of kind: UninstallGroupKind) -> String? {
        switch kind {
        case .systemFiles: return "System file, needs an administrator"
        case .stays(let reason): return reason
        default: return nil
        }
    }

    static func paths(_ kinds: [UninstallGroupKind], of name: String) -> [String] {
        let app = UninstallTestKit.app(name)
        return files.filter { kinds.contains($0.kind) }.flatMap { entry in entry.names.map { path($0, of: app) } }
    }
}

/// A group tick must send the engine exactly what ticking each of its paths sends.
@MainActor
final class UninstallGroupTickTests: XCTestCase {
    private typealias Kit = UninstallTestKit
    private typealias Call = RecordingUninstaller.Call

    private typealias Fixture = UninstallGroupFixture

    private func makeModel(_ uninstaller: RecordingUninstaller) -> AppManagerViewModel {
        let model = AppManagerViewModel(
            leftoverFinder: { app, _, _ in UninstallGroupFixture.leftovers(of: app) },
            batchRunner: UninstallBatchRunner(uninstaller: uninstaller),
            bundleState: { _ in .movable },
            processQuitter: WillingQuitter(),
            caskRecords: NoCaskRecords(),
            homebrewIsBusy: { false }
        )
        model.apps = ["Tidepool", "Lumen"].map(Kit.app)
        return model
    }

    private struct Sent: Equatable {
        let calls: [Call]
        let choiceTitles: [String]
    }

    /// Opens the Review, lets `decide` tick, confirms, and returns what the uninstaller was asked to move.
    private func sent(after decide: (AppManagerViewModel) -> Void) async throws -> Sent {
        let uninstaller = RecordingUninstaller()
        let model = makeModel(uninstaller)
        try await Kit.openReview(model)
        decide(model)
        let titles = (model.uninstallBatch?.items ?? []).map(\.choiceTitle)
        model.confirmUninstall()
        try await Kit.waitUntil { model.uninstallState == .finished }
        return Sent(calls: uninstaller.calls, choiceTitles: titles)
    }

    private func items(_ model: AppManagerViewModel) -> [AppUninstallItem] { model.uninstallBatch?.items ?? [] }

    private func tickGroup(_ kind: UninstallGroupKind, _ ticked: Bool, in model: AppManagerViewModel) {
        for item in items(model) { model.setGroup(kind, ticked: ticked, for: item) }
    }

    private func tickPaths(_ kind: UninstallGroupKind, _ ticked: Bool, in model: AppManagerViewModel) {
        let wanted = Set(model.apps.flatMap { Fixture.paths([kind], of: $0.name) })
        for item in items(model) {
            for leftover in item.leftovers ?? [] where wanted.contains(leftover.path) {
                model.setLeftover(leftover, ticked: ticked, for: item)
            }
        }
    }

    /// The four ways a Review can stand before a group is touched.
    private var starts: [(name: String, prepare: (AppManagerViewModel) -> Void)] {
        [
            ("default", { _ in }),
            ("Keep data", { $0.applyToAll(.keepData) }),
            ("Remove found data", { $0.applyToAll(.removeFoundData) }),
            ("Custom", { model in
                guard let item = model.uninstallBatch?.items.first else { return }
                for leftover in item.leftovers ?? [] where ["Logs", "Agent-2.plist", "Support"].contains((leftover.path as NSString).lastPathComponent) {
                    model.setLeftover(leftover, ticked: !item.isTicked(leftover), for: item)
                }
            }),
        ]
    }

    private func expectedCalls(_ kinds: [UninstallGroupKind]) -> [Call] {
        ["Tidepool", "Lumen"].map {
            Call(app: $0, leftovers: Fixture.paths(kinds, of: $0), otherCopyPaths: [], isLeftoverPass: false)
        }
    }

    // MARK: - What each choice sends, as before the groups

    func testTheFixtureHasEveryGroupWithThePathsListedHere() {
        let app = Kit.app("Tidepool")
        let batch = UninstallBatch(apps: [app])
        let item = batch.receiving(UninstallGroupFixture.leftovers(of: app), forApp: app.id, batchID: batch.id).items[0]
        let groups = UninstallGroups.groups(for: item).filter { $0.kind != .app }

        XCTAssertEqual(groups.count, 7)
        for group in groups {
            XCTAssertEqual(group.members.map(\.path), Fixture.paths([group.kind], of: "Tidepool"), group.id)
        }
    }

    func testEachChoiceSendsThePathsItSentBeforeTheGroups() async throws {
        let untouched = try await sent { _ in }
        let keeping = try await sent { $0.applyToAll(.keepData) }
        let removing = try await sent { $0.applyToAll(.removeFoundData) }

        XCTAssertEqual(untouched.calls, expectedCalls([.disposable]))
        XCTAssertEqual(keeping.calls, expectedCalls([.disposable]))
        XCTAssertEqual(removing.calls, expectedCalls([.disposable, .userData]))
        XCTAssertEqual(untouched.choiceTitles, ["Keep data", "Keep data"])
        XCTAssertEqual(removing.choiceTitles, ["Remove found data", "Remove found data"])
    }

    func testWhatStartsUntickedIsSentOnlyAfterItsOwnTick() async throws {
        let removing = try await sent { $0.applyToAll(.removeFoundData) }
        let own = Set(["Tidepool", "Lumen"].flatMap { Fixture.paths([.backgroundHelper, .shared, .uncertain, .systemFiles], of: $0) })
        let helper = try await sent { self.tickGroup(.backgroundHelper, true, in: $0) }

        XCTAssertTrue(Set(removing.calls.flatMap(\.leftovers)).isDisjoint(with: own))
        XCTAssertEqual(helper.calls, expectedCalls([.disposable, .backgroundHelper]))
        XCTAssertEqual(helper.choiceTitles, ["Custom", "Custom"])
    }

    // MARK: - Group ticks against path ticks

    func testAGroupTickSendsWhatTickingEachPathSends() async throws {
        for start in starts {
            for kind in Fixture.groupTickKinds {
                for ticked in [true, false] {
                    let byGroup = try await sent {
                        start.prepare($0)
                        self.tickGroup(kind, ticked, in: $0)
                    }
                    let byPath = try await sent {
                        start.prepare($0)
                        self.tickPaths(kind, ticked, in: $0)
                    }
                    XCTAssertEqual(byGroup, byPath, "\(start.name), \(kind), \(ticked)")
                    XCTAssertEqual(byGroup.calls.count, 2, "\(start.name), \(kind), \(ticked)")
                }
            }
        }
    }

    func testAGroupTickSendsNoPathOfAnotherGroup() async throws {
        for start in starts {
            let before = try await sent { start.prepare($0) }
            for kind in Fixture.groupTickKinds {
                for ticked in [true, false] {
                    let after = try await sent {
                        start.prepare($0)
                        self.tickGroup(kind, ticked, in: $0)
                    }
                    for (old, new) in zip(before.calls, after.calls) {
                        let own = Set(Fixture.paths([kind], of: new.app))
                        XCTAssertEqual(new.app, old.app)
                        XCTAssertEqual(
                            new.leftovers.filter { !own.contains($0) }, old.leftovers.filter { !own.contains($0) },
                            "\(start.name), \(kind), \(ticked)"
                        )
                        XCTAssertEqual(Set(new.leftovers).intersection(own), ticked ? own : [], "\(start.name), \(kind), \(ticked)")
                    }
                }
            }
        }
    }

    // MARK: - Paths that may belong to another app

    func testAGroupTickNeverTakesPathsThatMayBelongToAnotherApp() async throws {
        for start in starts {
            let before = try await sent { start.prepare($0) }
            for kind in Fixture.pathTickKinds {
                for ticked in [true, false] {
                    let after = try await sent {
                        start.prepare($0)
                        self.tickGroup(kind, ticked, in: $0)
                    }
                    XCTAssertEqual(after, before, "\(start.name), \(kind), \(ticked)")
                }
            }
        }
    }

    func testOneOfThosePathsIsSentAloneAfterItsOwnTick() async throws {
        let lumen = Kit.app("Lumen")
        for name in ["Group-2", "Derived-1"] {
            let path = Fixture.path(name, of: lumen)
            let after = try await sent { model in
                guard let item = self.items(model).last, let leftover = item.leftovers?.first(where: { $0.path == path }) else { return }
                model.setLeftover(leftover, ticked: true, for: item)
            }
            XCTAssertEqual(after.calls.map(\.leftovers), [
                Fixture.paths([.disposable], of: "Tidepool"), Fixture.paths([.disposable], of: "Lumen") + [path],
            ], name)
        }
    }

    func testAChoiceForAllAppsTakesTheirTicksBack() async throws {
        let after = try await sent { model in
            Fixture.pathTickKinds.forEach { self.tickPaths($0, true, in: model) }
            model.applyToAll(.removeFoundData)
        }
        XCTAssertEqual(after.calls, expectedCalls([.disposable, .userData]))
    }

    func testTickingAGroupThatStaysSendsNothingMore() async throws {
        let untouched = try await sent { _ in }
        let ticked = try await sent {
            self.tickGroup(.systemFiles, true, in: $0)
            self.tickGroup(.stays(reason: "In your exclusion list"), true, in: $0)
            self.tickGroup(.app, false, in: $0)
        }

        XCTAssertEqual(ticked, untouched)
    }

    func testAGroupTickAfterTheReviewChangesNothing() async throws {
        let uninstaller = RecordingUninstaller()
        let model = makeModel(uninstaller)
        try await Kit.openReview(model)
        model.confirmUninstall()
        try await Kit.waitUntil { model.uninstallState == .finished }

        tickGroup(.userData, true, in: model)

        XCTAssertEqual(items(model).map(\.choiceTitle), ["Keep data", "Keep data"])
        XCTAssertEqual(uninstaller.calls, expectedCalls([.disposable]))
    }
}
