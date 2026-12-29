import XCTest
@testable import PareCore

final class OwnerChipFoldingTests: XCTestCase {

    private static let mb: Int64 = 1_000_000

    private func total(_ id: String, _ megabytes: Int64, unknown: Bool = false) -> OwnerChipTotal {
        OwnerChipTotal(id: id, title: id, bytes: megabytes * Self.mb, isUnknownOwner: unknown)
    }

    func testAChipNeedsBothTheShareAndTheFloor() {
        let cases: [(name: String, totals: [OwnerChipTotal], big: [String])] = [
            ("60 MB is a large share of a nearly clean Mac", [total("a", 60), total("b", 20)], []),
            ("exactly the floor", [total("a", 100), total("b", 20)], ["a"]),
            ("one byte under the floor", [OwnerChipTotal(id: "a", title: "a", bytes: 99_999_999), total("b", 20)], []),
            ("150 MB beside 40 GB is under 2 %", [total("a", 40_000), total("b", 150)], ["a"]),
            ("exactly 2 %", [total("a", 9_800), total("b", 200)], ["a", "b"]),
            ("just under 2 %", [total("a", 9_801), total("b", 199)], ["a"]),
        ]
        for testCase in cases {
            XCTAssertEqual(OwnerChipFolding.fold(testCase.totals).bigIds, testCase.big, testCase.name)
        }
    }

    func testTheLineIsTheLargerOfShareAndFloor() {
        XCTAssertEqual(OwnerChipFolding.fold([total("a", 200)]).lineBytes, OwnerChipFolding.minBytes)
        XCTAssertEqual(OwnerChipFolding.fold([total("a", 22_100)]).lineBytes, 442 * Self.mb)
    }

    func testAtMostFiveBigChipsLargestFirstTiesByTitle() {
        let totals = [
            total("c", 300), total("g", 100), total("a", 300), total("e", 500), total("b", 900), total("d", 700), total("f", 200),
        ]

        let folding = OwnerChipFolding.fold(totals)

        XCTAssertEqual(folding.bigIds, ["b", "d", "e", "a", "c"])
        XCTAssertEqual(folding.bigIds.count, OwnerChipFolding.maxBig)
        XCTAssertEqual(folding.foldedIds, ["f", "g"])
        XCTAssertEqual(folding.largestFoldedKnownBytes, 200 * Self.mb)
        XCTAssertGreaterThanOrEqual(folding.largestFoldedKnownBytes, folding.lineBytes, "the cap folded an owner above the line")
    }

    func testBigChipsAndOtherAddUpToAll() {
        let totals = [total("a", 5_000), total("b", 800), total("c", 90), total("d", 0), total("other", 2_000, unknown: true)]
        let bytes = Dictionary(uniqueKeysWithValues: totals.map { ($0.id, $0.bytes) })

        let folding = OwnerChipFolding.fold(totals)

        let big = folding.bigIds.reduce(Int64(0)) { $0 + (bytes[$1] ?? 0) }
        XCTAssertEqual(big + folding.otherBytes, totals.reduce(0) { $0 + $1.bytes })
        XCTAssertEqual(Set(folding.bigIds).union(folding.foldedIds), Set(totals.map(\.id)))
        XCTAssertTrue(Set(folding.bigIds).isDisjoint(with: folding.foldedIds))
    }

    func testNothingBigMeansNoChips() {
        let folding = OwnerChipFolding.fold([total("a", 50), total("b", 40), total("other", 900, unknown: true)])

        XCTAssertEqual(folding.bigIds, [])
        XCTAssertEqual(folding.foldedIds, ["a", "b", "other"])
        XCTAssertEqual(OwnerChipFolding.fold([]), .empty)
        XCTAssertEqual(OwnerChipFolding.empty.bigIds, [])
        XCTAssertEqual(OwnerChipFolding.empty.otherBytes, 0)
    }

    func testTheUnknownOwnerAlwaysFolds() {
        let folding = OwnerChipFolding.fold([total("other", 9_000, unknown: true), total("a", 500)])

        XCTAssertEqual(folding.bigIds, ["a"])
        XCTAssertEqual(folding.foldedIds, ["other"])
        XCTAssertEqual(folding.otherBytes, 9_000 * Self.mb)
        XCTAssertTrue(folding.hasUnknownOwner)
        XCTAssertEqual(folding.foldedKnownCount, 0)
        XCTAssertNil(folding.singleFoldedTitle)
    }

    func testFoldedOwnersAreCountedWithoutTheUnknownOne() {
        let one = OwnerChipFolding.fold([total("a", 500), total("b", 5), total("other", 1, unknown: true)])
        let many = OwnerChipFolding.fold([total("a", 500), total("b", 5), total("c", 7)])

        XCTAssertEqual(one.foldedKnownCount, 1)
        XCTAssertEqual(one.singleFoldedTitle, "b")
        XCTAssertEqual(many.foldedKnownCount, 2)
        XCTAssertNil(many.singleFoldedTitle)
        XCTAssertFalse(many.hasUnknownOwner)
        XCTAssertEqual(many.largestFoldedKnownBytes, 7 * Self.mb)
    }

    func testThresholdsCanBeOverridden() {
        let folding = OwnerChipFolding.fold(
            [total("a", 30), total("b", 20), total("c", 10)], minSharePercent: 0, minBytes: 0, maxBig: 2
        )

        XCTAssertEqual(folding.bigIds, ["a", "b"])
        XCTAssertEqual(folding.foldedIds, ["c"])
    }
}
