import XCTest
@testable import PareCore

/// The growth line names three owners at most; the rest stay reachable.
final class GrowthLineTests: XCTestCase {

    private let mb: Int64 = 1_000_000

    private func item(_ name: String, _ megabytes: Int64, isNew: Bool = false, id: String? = nil) -> GrowthLine.Item {
        GrowthLine.Item(id: id ?? name, name: name, grewBy: megabytes * mb, isNew: isNew)
    }

    private func size(_ megabytes: Int64) -> String { ScanReportPresenter.formatBytes(megabytes * mb) }

    func testNothingGrownMeansNoLine() {
        XCTAssertNil(GrowthLine(items: []))
    }

    func testThreeNamesAreShownAndAllAreInTheDetails() throws {
        let line = try XCTUnwrap(GrowthLine(items: [
            item("delta", 100), item("atlas", 700), item("harbor", 500, isNew: true), item("pier", 300), item("npm", 200),
        ]))

        XCTAssertEqual(
            line.text, "Grew since last scan: atlas +\(size(700)), harbor new \(size(500)), pier +\(size(300)) and 2 more")
        XCTAssertEqual(line.details.split(separator: "\n").count, 5)
        XCTAssertTrue(line.details.hasSuffix("delta +\(size(100))"))
    }

    func testPathsOfOneOwnerAreOneNameAndNewOnlyWhenAllAre() throws {
        let line = try XCTUnwrap(GrowthLine(items: [
            item("Chrome", 400, isNew: true, id: "app:chrome"), item("Chrome", 300, id: "app:chrome"),
            item("atlas", 200, isNew: true),
        ]))

        XCTAssertEqual(line.text, "Grew since last scan: Chrome +\(size(700)), atlas new \(size(200))")
    }
}
