import XCTest
@testable import PareCore

/// Which picks a section offers: All, one per dependency folder kind, and the idle ones.
final class ReviewPicksTests: XCTestCase {

    private static let code = "/nonexistent/pare-picks/Code"

    private func row(
        _ project: String, _ folder: String, _ bytes: Int64, risk: RiskLevel = .review,
        category: ScanCategory = .projectArtifacts, itemCount: Int = 1
    ) -> CleanRow {
        let root = "\(Self.code)/\(project)"
        let path = "\(root)/\(folder)"
        let record = FolderRecord(
            id: "\(category.rawValue)|\(path)", folderPath: path, category: category, bytes: bytes,
            itemCount: itemCount, riskLevel: risk, hasPartialSize: false
        )
        let group: CleanCategory = risk == .advanced ? .sizeOnly : .projects
        return CleanRow(record: record, owner: .project(ProjectRef(root: root, name: project)), group: group)
    }

    private func root(_ project: String) -> String { "\(Self.code)/\(project)" }

    private func ids(_ rows: [CleanRow]) -> Set<String> { Set(rows.map(\.id)) }

    private func pick(_ id: String, in picks: [ReviewPick]) throws -> ReviewPick {
        try XCTUnwrap(picks.first { $0.id == id }, id)
    }

    // MARK: - All

    func testASingleEligibleRowGivesNoPick() {
        let rows = [row("atlas", "node_modules", 500)]

        XCTAssertEqual(ReviewPicks.make(rows: rows, idleDays: [root("atlas"): 200], heldFolderIds: []), [])
        XCTAssertEqual(ReviewPicks.make(rows: [], idleDays: [:], heldFolderIds: []), [])
    }

    func testTwoRowsOfOneKindGiveOnlyAll() throws {
        let rows = [row("atlas", "node_modules", 500), row("harbor", "node_modules", 300)]

        let picks = ReviewPicks.make(rows: rows, idleDays: [:], heldFolderIds: [])

        XCTAssertEqual(picks.map(\.id), [ReviewPicks.allId])
        XCTAssertEqual(picks.first?.title, "All")
        XCTAssertEqual(picks.first?.folderIds, ids(rows))
    }

    func testOnlyReviewDependencyFoldersAreTaken() {
        let dependencies = [row("atlas", "node_modules", 500), row("harbor", ".venv", 300)]
        let others = [
            row("atlas", "target", 900, risk: .safe),
            row("atlas", "dist", 800),
            row("harbor", "build", 700),
            row("harbor", "node_modules", 600, risk: .advanced),
            row("pier", "node_modules", 400, itemCount: 0),
            row("pier", "venv", 350, category: .installerFiles),
        ]

        let picks = ReviewPicks.make(rows: dependencies + others, idleDays: [:], heldFolderIds: [])

        XCTAssertEqual(picks.first?.folderIds, ids(dependencies))
        XCTAssertTrue(picks.allSatisfy { $0.folderIds.isSubset(of: ids(dependencies)) })
        for other in others { XCTAssertNil(ReviewPicks.kind(of: other), other.id) }
    }

    func testHeldRowsAreInNoPick() {
        let free = [row("atlas", "node_modules", 500), row("harbor", ".venv", 300)]
        let held = row("pier", "node_modules", 900)
        let idle = [root("atlas"): 100, root("pier"): 100]

        let picks = ReviewPicks.make(rows: free + [held], idleDays: idle, heldFolderIds: [held.id])

        XCTAssertFalse(picks.isEmpty)
        XCTAssertTrue(picks.allSatisfy { !$0.folderIds.contains(held.id) })
    }

    func testHeldRowsDoNotCountTowardsTheMinimum() {
        let rows = [row("atlas", "node_modules", 500), row("harbor", "node_modules", 300)]

        XCTAssertEqual(ReviewPicks.make(rows: rows, idleDays: [:], heldFolderIds: [rows[0].id]), [])
    }

    // MARK: - Kinds

    func testKindsAppearWhenTwoExistLargestFirst() throws {
        let modules = [row("atlas", "node_modules", 100), row("harbor", "node_modules", 100)]
        let venvs = [row("pier", ".venv", 900)]
        let bundles = [row("quay", ".bundle", 50), row("reef", ".bundle", 60)]

        let picks = ReviewPicks.make(rows: modules + venvs + bundles, idleDays: [:], heldFolderIds: [])

        XCTAssertEqual(picks.map(\.title), ["All", ".venv", "node_modules", ".bundle"])
        XCTAssertEqual(try pick(ReviewPicks.kindId("node_modules"), in: picks).folderIds, ids(modules))
        XCTAssertEqual(try pick(ReviewPicks.kindId(".venv"), in: picks).folderIds, ids(venvs))
        XCTAssertEqual(try pick(ReviewPicks.kindId(".bundle"), in: picks).folderIds, ids(bundles))
    }

    func testFolderNameCaseDoesNotSplitAKind() {
        let rows = [row("atlas", "node_modules", 100), row("harbor", "Node_Modules", 100), row("pier", "venv", 10)]

        let picks = ReviewPicks.make(rows: rows, idleDays: [:], heldFolderIds: [])

        XCTAssertEqual(picks.map(\.title), ["All", "node_modules", "venv"])
    }

    func testEveryKindNameComesFromThePolicy() {
        let rows = ScanPolicy.projectDependencyDirectoryNames.sorted().enumerated().map { index, name in
            row("project\(index)", name, Int64(100 + index))
        }

        let picks = ReviewPicks.make(rows: rows, idleDays: [:], heldFolderIds: [])

        XCTAssertEqual(Set(picks.dropFirst().map(\.title)), ScanPolicy.projectDependencyDirectoryNames)
    }

    // MARK: - Idle

    func testIdlePicksTakeProjectsAtOrPastTheirLimit() throws {
        let rows = [
            row("atlas", "node_modules", 500), row("harbor", "node_modules", 400),
            row("pier", "node_modules", 300), row("quay", "node_modules", 200),
        ]
        let idle = [root("atlas"): 29, root("harbor"): 30, root("pier"): 90]

        let picks = ReviewPicks.make(rows: rows, idleDays: idle, heldFolderIds: [])

        XCTAssertEqual(picks.map(\.title), ["All", "Idle 30+ days", "Idle 90+ days"])
        XCTAssertEqual(try pick(ReviewPicks.idleId(days: 30), in: picks).folderIds, ids([rows[1], rows[2]]))
        XCTAssertEqual(try pick(ReviewPicks.idleId(days: 90), in: picks).folderIds, ids([rows[2]]))
    }

    func testAnUnknownAgeIsNeverIdle() {
        let rows = [row("atlas", "node_modules", 500), row("harbor", "node_modules", 400)]

        let picks = ReviewPicks.make(rows: rows, idleDays: [root("atlas"): 400], heldFolderIds: [])

        XCTAssertEqual(picks.map(\.id), [ReviewPicks.allId, ReviewPicks.idleId(days: 30), ReviewPicks.idleId(days: 90)])
        XCTAssertTrue(picks.dropFirst().allSatisfy { $0.folderIds == ids([rows[0]]) })
    }

    func testAnIdlePickEqualToAllOrEmptyIsHidden() {
        let rows = [row("atlas", "node_modules", 500), row("harbor", "node_modules", 400)]
        let cases: [(name: String, idle: [String: Int], expected: [String])] = [
            ("nobody idle", [root("atlas"): 3, root("harbor"): 10], [ReviewPicks.allId]),
            ("everybody past 30", [root("atlas"): 45, root("harbor"): 60], [ReviewPicks.allId]),
            ("everybody past 90", [root("atlas"): 95, root("harbor"): 400], [ReviewPicks.allId]),
            ("one past 90", [root("atlas"): 45, root("harbor"): 400], [ReviewPicks.allId, ReviewPicks.idleId(days: 90)]),
        ]
        for testCase in cases {
            let picks = ReviewPicks.make(rows: rows, idleDays: testCase.idle, heldFolderIds: [])

            XCTAssertEqual(picks.map(\.id), testCase.expected, testCase.name)
        }
    }

    func testIdleDaysAreWholeDaysAndNeverNegative() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        XCTAssertEqual(ReviewPicks.idleDays(since: now.addingTimeInterval(-30 * 86_400 + 1), now: now), 29)
        XCTAssertEqual(ReviewPicks.idleDays(since: now.addingTimeInterval(-30 * 86_400), now: now), 30)
        XCTAssertEqual(ReviewPicks.idleDays(since: now.addingTimeInterval(3_600), now: now), 0)
    }

    // MARK: - Order and cap

    func testOrderIsAllThenKindsThenIdleAndAtMostSeven() {
        let names = ["node_modules", ".venv", "venv", ".bundle"]
        var rows: [CleanRow] = []
        for (index, name) in names.enumerated() {
            rows.append(row("old\(index)", name, Int64(1_000 - index * 100)))
            rows.append(row("new\(index)", name, 10))
        }
        var idle: [String: Int] = [:]
        for index in names.indices { idle[root("old\(index)")] = index == 0 ? 120 : 40 }

        let picks = ReviewPicks.make(rows: rows, idleDays: idle, heldFolderIds: [])

        XCTAssertEqual(
            picks.map(\.title), ["All", "node_modules", ".venv", "venv", ".bundle", "Idle 30+ days", "Idle 90+ days"]
        )
        XCTAssertLessThanOrEqual(picks.count, ReviewPicks.maxPicks)
        XCTAssertEqual(Set(picks.map(\.id)).count, picks.count)
    }
}
