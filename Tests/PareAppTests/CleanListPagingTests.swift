import XCTest
import PareCore
@testable import PareApp

/// Every row of a long list can be reached, 100 at a time, and opening more rows changes no tick.
@MainActor
final class CleanListPagingTests: XCTestCase {

    private static let home = "/nonexistent/pare-paging/home"
    private static let mb: Int64 = 1_000_000
    private let rows = CleanRowList(group: .projects, isSmall: false)
    private let smallRows = CleanRowList(group: .projects, isSmall: true)

    /// `count` build folders, each in a project of its own, largest first.
    private func report(_ count: Int, megabytes: Int64) -> ScanReport {
        ScanReport(findings: (0..<count).map { number in
            ScanFinding(
                category: .projectArtifacts, riskLevel: .safe, reason: "test", path: path(number),
                sizeBytes: megabytes * Self.mb + Int64(count - number), lastUsed: nil, confidence: 1
            )
        }, summaries: [])
    }

    private func path(_ number: Int) -> String { String(format: "\(Self.home)/Code/p%03d/dist", number) }

    private func inputs(_ count: Int) -> OwnerInputs {
        let roots = (0..<count).map { URL(fileURLWithPath: path($0)).deletingLastPathComponent().path }
        return OwnerInputs(
            homeDirectory: URL(fileURLWithPath: Self.home), installedApps: .empty,
            registeredRoots: [URL(fileURLWithPath: Self.home + "/Code")],
            probe: SnapshotFixtures.FixtureProjectProbe(gitRoots: Set(roots), markerRoots: [])
        )
    }

    private func loaded(_ count: Int, megabytes: Int64) -> ScanDashboardViewModel {
        let vm = ScanDashboardViewModel()
        vm.applySnapshotResults(report(count, megabytes: megabytes), owners: inputs(count))
        return vm
    }

    private func projects(_ vm: ScanDashboardViewModel) throws -> CleanSection {
        try XCTUnwrap(vm.cleanSections.first { $0.group == .projects })
    }

    func testShowMoreReachesEveryRowOfALongSection() throws {
        let vm = loaded(300, megabytes: 60)
        let ticked = vm.selection.selectedFolderIds
        XCTAssertEqual(try projects(vm).rows.count, 100)
        XCTAssertEqual(try projects(vm).hiddenRowCount, 200)

        vm.showMoreRows(of: rows)
        XCTAssertEqual(try projects(vm).rows.count, 200)
        vm.showMoreRows(of: rows)

        let all = try projects(vm)
        XCTAssertEqual(all.rows.map(\.record.folderPath), (0..<300).map { path($0) })
        XCTAssertEqual(all.hiddenRowCount, 0)
        XCTAssertEqual(vm.selection.selectedFolderIds, ticked)
    }

    func testTheFoldOfSmallRowsOpensOnItsOwn() throws {
        let vm = loaded(130, megabytes: 1)
        XCTAssertEqual(try projects(vm).hiddenSmallRowCount, 30)

        vm.showMoreRows(of: rows)
        XCTAssertEqual(try projects(vm).smallRows.count, 100, "the other list")

        vm.showMoreRows(of: smallRows)
        XCTAssertEqual(try projects(vm).smallRows.count, 130)
        XCTAssertEqual(try projects(vm).smallRowCount, 130)
    }

    func testShownRowsSurviveAFilterAndAnExclusionButNotANewScan() throws {
        let vm = loaded(300, megabytes: 60)
        vm.showMoreRows(of: rows)

        vm.setOwnerFilter(ScanDashboardViewModel.projectsChipId)
        XCTAssertEqual(try projects(vm).rows.count, 200)
        vm.applyExclusions(of: [path(0)])
        XCTAssertEqual(try projects(vm).rows.count, 200)
        XCTAssertEqual(try projects(vm).hiddenRowCount, 99)

        vm.applySnapshotResults(report(300, megabytes: 60), owners: inputs(300))
        XCTAssertEqual(try projects(vm).rows.count, 100)
        XCTAssertEqual(try projects(vm).hiddenRowCount, 200)
    }

    func testTheButtonSaysHowManyRowsItAdds() {
        let cases = [(200, "Show 100 more"), (100, "Show 100 more"), (37, "Show 37 more"), (1, "Show 1 more")]
        for (left, title) in cases {
            XCTAssertEqual(ScanDashboardViewModel.showMoreTitle(left: left), title)
        }
        XCTAssertEqual(
            ScanDashboardViewModel.showMoreLabel(left: 137, of: rows), "Show 100 more of 137 rows left in Projects"
        )
        XCTAssertEqual(
            ScanDashboardViewModel.showMoreLabel(left: 37, of: smallRows),
            "Show 37 more of 37 small items left in Projects"
        )
    }
}
