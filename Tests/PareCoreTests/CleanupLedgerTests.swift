import XCTest
@testable import PareCore

final class CleanupLedgerTests: XCTestCase {

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private static func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    private static let now = date(2026, 12, 11)

    private static func record(
        _ timestamp: Date,
        bytes: [Int64],
        dryRun: Bool = false,
        freeBefore: Int64? = 1_000,
        freeAfter: Int64? = 2_000
    ) -> CleanupTransaction {
        let items = bytes.enumerated().map { index, size in
            CleanupItem(originalPath: "/tmp/item\(index)", trashedPath: dryRun ? nil : "/tmp/.Trash/item\(index)",
                        sizeBytes: size, reason: "test", riskLevel: .safe)
        }
        return CleanupTransaction(timestamp: timestamp, profileName: "test", isDryRun: dryRun, items: items,
                                  freeBytesBefore: freeBefore, freeBytesAfter: freeAfter)
    }

    private func ledger(_ transactions: [CleanupTransaction]) -> CleanupLedger {
        CleanupLedger(transactions: transactions, now: Self.now, calendar: Self.calendar)
    }

    private static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    func testDryRunsAndEmptyRecordsAreExcluded() {
        let result = ledger([
            Self.record(Self.date(2026, 12, 1), bytes: [500_000_000]),
            Self.record(Self.date(2026, 12, 2), bytes: [900_000_000], dryRun: true),
            Self.record(Self.date(2026, 12, 3), bytes: []),
        ])

        XCTAssertEqual(result.thisMonthBytes, 500_000_000)
        XCTAssertEqual(result.allTimeBytes, 500_000_000)
        XCTAssertEqual(result.cleanupCount, 1)
    }

    func testLastMonthCountsInTotalOnly() {
        let result = ledger([
            Self.record(Self.date(2026, 12, 1), bytes: [100]),
            Self.record(Self.date(2026, 11, 30), bytes: [200, 300]),
        ])

        XCTAssertEqual(result.thisMonthBytes, 100)
        XCTAssertEqual(result.allTimeBytes, 600)
        XCTAssertEqual(result.cleanupCount, 2)
    }

    func testSameMonthOfAnotherYearIsNotThisMonth() {
        let result = ledger([Self.record(Self.date(2025, 12, 11), bytes: [700])])

        XCTAssertEqual(result.thisMonthBytes, 0)
        XCTAssertEqual(result.allTimeBytes, 700)
    }

    func testNothingThisMonthCopy() {
        let result = ledger([Self.record(Self.date(2026, 10, 5), bytes: [2_000_000_000])])

        XCTAssertEqual(result.text, "Moved to Trash: nothing this month · \(Self.format(2_000_000_000)) in total")
    }

    func testNoTextWithoutRealCleanups() {
        XCTAssertNil(ledger([]).text)
        XCTAssertNil(ledger([Self.record(Self.now, bytes: [1_000_000], dryRun: true)]).text)
        XCTAssertEqual(ledger([]), CleanupLedger(transactions: [], now: Self.now, calendar: Self.calendar))
    }

    func testUnmeasuredRecordsStillCount() {
        let uninstall = Self.record(Self.date(2026, 12, 4), bytes: [40_000_000], freeBefore: nil, freeAfter: nil)

        let result = ledger([uninstall])

        XCTAssertEqual(result.thisMonthBytes, 40_000_000)
        XCTAssertEqual(result.cleanupCount, 1)
    }

    func testPermanentDeletesAreTotalledApartFromTheTrash() {
        let items: [CleanupItem] = [
            CleanupItem(originalPath: "/tmp/a", trashedPath: "/tmp/.Trash/a", sizeBytes: 100, reason: "test", riskLevel: .safe),
            CleanupItem(originalPath: "/tmp/b", trashedPath: nil, sizeBytes: 700, reason: "test", riskLevel: .safe,
                        route: .permanent),
        ]
        let mixed = CleanupTransaction(timestamp: Self.date(2026, 12, 2), profileName: "test", isDryRun: false, items: items)
        let older = CleanupTransaction(timestamp: Self.date(2026, 11, 2), profileName: "test", isDryRun: false,
                                       items: [items[1]])

        let result = ledger([mixed, older])

        XCTAssertEqual(result.thisMonthBytes, 100)
        XCTAssertEqual(result.allTimeBytes, 100)
        XCTAssertEqual(result.permanentThisMonthBytes, 700)
        XCTAssertEqual(result.permanentAllTimeBytes, 1_400)
        XCTAssertEqual(result.text, "Moved to Trash: \(Self.format(100)) this month · \(Self.format(100)) in total")
        XCTAssertEqual(
            result.permanentText,
            "Deleted permanently: \(Self.format(700)) this month · \(Self.format(1_400)) in total"
        )
        XCTAssertNil(ledger([older]).text, "nothing was ever moved to the Trash")
    }

    func testTextForKnownBytes() {
        let result = ledger([
            Self.record(Self.date(2026, 12, 10), bytes: [1_500_000_000]),
            Self.record(Self.date(2026, 6, 1), bytes: [2_500_000_000]),
        ])

        XCTAssertEqual(
            result.text,
            "Moved to Trash: \(Self.format(1_500_000_000)) this month · \(Self.format(4_000_000_000)) in total"
        )
        XCTAssertEqual(CleanupLedger.helpText,
                       "Item sizes at cleanup time. Restored items still count; space returns once the Trash is emptied.")
    }
}
