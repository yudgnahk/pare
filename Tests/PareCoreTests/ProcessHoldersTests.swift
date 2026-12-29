import XCTest
@testable import PareCore

final class ProcessHoldersTests: XCTestCase {
    private typealias Fixture = ProcessTreeFixture

    private let total: UInt64 = 10_000 << 20

    private func memory(_ sizes: [UInt64]) -> [Int32] {
        let tree = ProcessTreeBuilder.build(sizes.enumerated().map { Fixture.input(Int32($0.offset + 10), mb: $0.element) })
        return ProcessHolders.memory(in: tree, totalBytes: total).map(\.id.pid)
    }

    func testAtMostTwoBranchesOfATenthOrMore() {
        XCTAssertEqual(memory([999, 2_000, 3_000, 4_000]), [13, 12])
        XCTAssertEqual(memory([1_000, 999]), [10])
        XCTAssertEqual(memory([999, 999]), [])
        XCTAssertEqual(memory([]), [])
    }

    func testABranchCountsWithItsChildren() {
        let tree = ProcessTreeBuilder.build([Fixture.input(10, mb: 600), Fixture.input(11, parent: 10, mb: 600)])

        XCTAssertEqual(ProcessHolders.memory(in: tree, totalBytes: total).map(\.id.pid), [10])
    }

    func testUnknownMemorySizeNamesNobody() {
        let tree = ProcessTreeBuilder.build([Fixture.input(10, mb: 5_000)])

        XCTAssertTrue(ProcessHolders.memory(in: tree, totalBytes: nil).isEmpty)
        XCTAssertTrue(ProcessHolders.memory(in: tree, totalBytes: 0).isEmpty)
    }

    func testBusiestRootFromHalfACore() {
        func cpu(_ values: [Double?]) -> Int32? {
            let tree = ProcessTreeBuilder.build(values.enumerated().map { Fixture.input(Int32($0.offset + 10), cpu: $0.element) })
            return ProcessHolders.cpu(in: tree)?.id.pid
        }

        XCTAssertEqual(cpu([50, 179, nil]), 11)
        XCTAssertEqual(cpu([49.9, 50]), 11)
        XCTAssertNil(cpu([49.9, nil]))
        XCTAssertNil(cpu([]))
    }
}
