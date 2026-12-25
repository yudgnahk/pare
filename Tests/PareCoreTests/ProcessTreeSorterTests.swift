import XCTest
@testable import PareCore

final class ProcessTreeSorterTests: XCTestCase {
    private typealias Fixture = ProcessTreeFixture

    /// Memory order: 10 (11, 12), 20. CPU order differs on both levels.
    private let tree = ProcessTreeBuilder.build([
        ProcessTreeFixture.input(10, mb: 500, cpu: 1),
        ProcessTreeFixture.input(11, parent: 10, mb: 300, cpu: 2),
        ProcessTreeFixture.input(12, parent: 10, mb: 100, cpu: 40),
        ProcessTreeFixture.input(20, mb: 200, cpu: 90)
    ])

    func testMemorySortKeepsTheBuilderOrder() {
        XCTAssertEqual(ProcessTreeSorter.sorted(tree, by: .memory), tree)
        XCTAssertEqual(Fixture.pids(tree.roots), [10, 11, 12, 20])
    }

    func testCPUSortOrdersEveryLevelByBranchValue() {
        let sorted = ProcessTreeSorter.sorted(tree, by: .cpu)

        XCTAssertEqual(Fixture.pids(sorted.roots), [20, 10, 12, 11])
    }

    func testCPUSortWithoutReadingsIsMemoryOrder() {
        let unmeasured = ProcessTreeBuilder.build([Fixture.input(1_000, mb: 1), Fixture.input(2_000, mb: 9)])

        XCTAssertEqual(Fixture.pids(ProcessTreeSorter.sorted(unmeasured, by: .cpu).roots), [2_000, 1_000])
    }

    func testBranchWithoutReadingGoesAfterAnIdleOne() {
        let mixed = ProcessTreeBuilder.build([Fixture.input(30, mb: 900), Fixture.input(31, mb: 1, cpu: 0)])

        XCTAssertEqual(Fixture.pids(ProcessTreeSorter.sorted(mixed, by: .cpu).roots), [31, 30])
    }

    func testKeptPlacesHoldAndNewProcessesAreAppendedToTheirLevel() {
        let grown = ProcessTreeBuilder.build([
            Fixture.input(10, mb: 500, cpu: 1),
            Fixture.input(11, parent: 10, mb: 300, cpu: 2),
            Fixture.input(12, parent: 10, mb: 100, cpu: 40),
            Fixture.input(13, parent: 10, mb: 800, cpu: 80),
            Fixture.input(20, mb: 200, cpu: 90),
            Fixture.input(40, mb: 4_000, cpu: 99)
        ])
        let places = [Fixture.id(20): 0, Fixture.id(10): 1, Fixture.id(12): 0, Fixture.id(11): 1]

        let sorted = ProcessTreeSorter.sorted(grown, by: .memory, keeping: places)

        XCTAssertEqual(Fixture.pids(sorted.roots), [20, 10, 12, 11, 13, 40])
    }

    func testSortingLeavesTotalsUnchanged() {
        let sorted = ProcessTreeSorter.sorted(tree, by: .cpu)

        XCTAssertEqual(sorted.processCount, tree.processCount)
        XCTAssertEqual(sorted.totalFootprintBytes, tree.totalFootprintBytes)
        XCTAssertEqual(sorted.totalResidentBytes, tree.totalResidentBytes)
        XCTAssertEqual(sorted.totalCPUPercent, tree.totalCPUPercent)
        let parent = sorted.roots.first { $0.id == Fixture.id(10) }
        XCTAssertEqual(parent?.branchFootprintBytes, 900 << 20)
        XCTAssertEqual(parent?.branchCPUPercent, 43)
        XCTAssertEqual(parent?.descendantCount, 2)
    }
}
