import XCTest
import PareCore
@testable import PareApp

/// The selection side of a review pick: it adds through the bulk path, so held members stay out and no click is recorded.
final class ScanSelectionPickTests: XCTestCase {

    private static let caches = "/nonexistent/pare-pick-model/Library/Caches"
    private let solo = caches + "/Solo"
    private let mixedOne = caches + "/Mixed/one"
    private let mixedTwo = caches + "/Mixed/two"
    private let other = caches + "/Other"

    private var findings: [ScanFinding] {
        [(solo, 100), (mixedOne, 10), (mixedTwo, 20), (other, 5)].map { path, bytes in
            ScanFinding(
                category: .userCaches, riskLevel: .review, reason: "test", path: path,
                sizeBytes: Int64(bytes), lastUsed: nil, confidence: 0.9
            )
        }
    }

    /// Review rows only, so nothing starts ticked.
    private func makeModel() -> (ScanSelectionModel, FolderAggregate) {
        let aggregate = FolderRollup.buildAggregate(from: findings)
        var model = ScanSelectionModel()
        model.updateContext(
            aggregate: aggregate,
            findingsByPath: Dictionary(uniqueKeysWithValues: findings.map { ($0.path, $0) }),
            resetToSafeSelection: true
        )
        return (model, aggregate)
    }

    private func id(_ path: String, in aggregate: FolderAggregate) throws -> String {
        try XCTUnwrap(aggregate.folderIdByPath[path], path)
    }

    private func row(_ path: String, in aggregate: FolderAggregate) throws -> CategoryFolderRow {
        let folderId = try id(path, in: aggregate)
        return try XCTUnwrap(aggregate.rowsByCategory[.userCaches]?.first { $0.id == folderId }, path)
    }

    private func allIds(_ aggregate: FolderAggregate) -> Set<String> { Set(aggregate.metaByFolderId.keys) }

    // MARK: - Adding

    func testAddTicksEveryFolderAndTheTotalsGrowByWhatWasAnnounced() {
        var (model, aggregate) = makeModel()
        XCTAssertEqual(model.selectedCount, 0)
        let announced = model.addable(allIds(aggregate))

        model.addFolders(allIds(aggregate))

        XCTAssertEqual(announced.count, 4)
        XCTAssertEqual(announced.bytes, 135)
        XCTAssertEqual(model.selectedCount, 4)
        XCTAssertEqual(model.selectedBytes, 135)
        XCTAssertEqual(model.selectedReviewCount, 4)
        XCTAssertEqual(model.addable(allIds(aggregate)).count, 0)
    }

    func testAddLeavesOutAFullyHeldFolderAndTheHeldMemberOfAPartlyHeldOne() {
        var (model, aggregate) = makeModel()
        model.applyHotPaths([solo, mixedOne])
        let announced = model.addable(allIds(aggregate))

        model.addFolders(allIds(aggregate))

        XCTAssertFalse(model.isSelected(path: solo))
        XCTAssertFalse(model.isSelected(path: mixedOne))
        XCTAssertTrue(model.isSelected(path: mixedTwo))
        XCTAssertTrue(model.isSelected(path: other))
        XCTAssertEqual(announced.count, 2)
        XCTAssertEqual(announced.bytes, 25)
        XCTAssertEqual(model.selectedCount, 2)
        XCTAssertEqual(model.selectedBytes, 25)
        XCTAssertEqual(model.selectedHotCount, 0)
    }

    func testAMemberTickedOnItsOwnIsNotAnnouncedTwice() throws {
        var (model, aggregate) = makeModel()
        model.togglePath(mixedTwo)
        XCTAssertEqual(model.selectedCount, 1)
        let mixed: Set<String> = [try id(mixedOne, in: aggregate)]

        let announced = model.addable(mixed)
        model.addFolders(mixed)

        XCTAssertEqual(announced.count, 1)
        XCTAssertEqual(announced.bytes, 10)
        XCTAssertEqual(model.selectedCount, 2)
        XCTAssertEqual(model.selectedBytes, 30)
    }

    func testUnknownAndAlreadyTickedFoldersAddNothing() throws {
        var (model, aggregate) = makeModel()
        model.toggleFolder(try row(other, in: aggregate))
        let before = model.selectedFolderIds
        let ids: Set<String> = ["userCaches|/nonexistent/gone", try id(other, in: aggregate)]

        XCTAssertEqual(model.addable(ids).count, 0)
        XCTAssertEqual(model.addable(ids).bytes, 0)
        model.addFolders(ids)

        XCTAssertEqual(model.selectedFolderIds, before)
        XCTAssertEqual(model.selectedCount, 1)
    }

    // MARK: - Removing

    func testRemoveUnticksThePickAndKeepsAHeldMemberTheUserTicked() throws {
        var (model, aggregate) = makeModel()
        model.applyHotPaths([mixedOne])
        model.togglePath(mixedOne)
        let mixed: Set<String> = [try id(mixedOne, in: aggregate)]
        model.addFolders(mixed)
        XCTAssertTrue(model.isSelected(path: mixedTwo))

        model.removeFolders(mixed)

        XCTAssertFalse(model.isSelected(path: mixedTwo))
        XCTAssertTrue(model.isSelected(path: mixedOne), "ticked on its own row, never part of the pick")
        XCTAssertEqual(model.selectedCount, 1)
        XCTAssertEqual(model.selectedBytes, 10)
    }

    func testRemoveAlsoUnticksAMemberTickedOnItsOwn() throws {
        var (model, aggregate) = makeModel()
        model.togglePath(mixedTwo)
        let mixed: Set<String> = [try id(mixedOne, in: aggregate)]
        XCTAssertEqual(model.addable(mixed).count, 1)

        model.removeFolders(mixed)

        XCTAssertFalse(model.isSelected(path: mixedTwo))
        XCTAssertEqual(model.selectedCount, 0)
        XCTAssertEqual(model.selectedBytes, 0)
    }

    func testRemoveLeavesOtherFoldersAlone() throws {
        var (model, aggregate) = makeModel()
        model.addFolders(allIds(aggregate))

        model.removeFolders([try id(solo, in: aggregate)])

        XCTAssertFalse(model.isSelected(path: solo))
        XCTAssertEqual(model.selectedCount, 3)
        XCTAssertEqual(model.selectedBytes, 35)
    }

    // MARK: - Late labels

    func testALateHotLabelUnticksWhatAPickTickedAndKeepsAHandTick() throws {
        var (model, aggregate) = makeModel()
        model.toggleFolder(try row(other, in: aggregate))
        model.addFolders(allIds(aggregate))

        model.applyHotPaths([solo, other])

        XCTAssertFalse(model.isSelected(path: solo), "ticked by the pick")
        XCTAssertTrue(model.isSelected(path: other), "ticked by hand before the pick")
    }

    func testARowTheUserUntickedAndAPickTickedAgainIsNotPinned() throws {
        var (model, aggregate) = makeModel()
        let soloRow = try row(solo, in: aggregate)
        model.toggleFolder(soloRow)
        model.toggleFolder(soloRow)
        XCTAssertFalse(model.isSelected(path: solo))
        model.addFolders([soloRow.id])
        XCTAssertTrue(model.isSelected(path: solo))

        model.applyHotPaths([solo])

        XCTAssertFalse(model.isSelected(path: solo))
        XCTAssertEqual(model.selectedCount, 0)
    }
}
