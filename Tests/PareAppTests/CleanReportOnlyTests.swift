import XCTest
import PareCore
@testable import PareApp

/// Folders around a file Pare only reports: never ticked, and refused by the engine when a row slips through.
@MainActor
final class CleanReportOnlyTests: XCTestCase {

    private var fx: CleanTaskFixture!
    private let openFiles = OpenFilesStub()
    private let dump = ReportOnlyNote(name: "blob.bin", isFile: true)

    override func setUp() async throws {
        fx = try CleanTaskFixture(name: "CleanReportOnlyTests")
    }

    override func tearDown() async throws {
        fx.hermetic.remove()
    }

    private func folder(of file: URL) -> URL { file.deletingLastPathComponent() }

    private func largeFile(_ file: URL) -> ScanFinding {
        ScanFinding(
            category: .diagnostics, riskLevel: .advanced, reason: "Test", path: file.path, sizeBytes: 4, lastUsed: nil,
            confidence: 1, annotations: [.brief(DiagnosticBrief(kind: .largeFiles, title: file.lastPathComponent))]
        )
    }

    /// The folder as the scan hands it over, held.
    private func heldFolder(of file: URL) -> ScanFinding {
        fx.finding(folder(of: file), risk: .advanced, annotations: [.holdsReportOnly(dump)])
    }

    /// Both folders cleanable, with a report-only file in the first: what the engine must still refuse.
    private func landUnheld(_ files: [URL], in scan: ScanDashboardViewModel) {
        land([fx.finding(folder(of: files[0])), fx.finding(folder(of: files[1])), largeFile(files[0])], in: scan)
    }

    private func land(_ findings: [ScanFinding], in scan: ScanDashboardViewModel) {
        scan.applySnapshotResults(fx.report(findings))
        scan.applyCacheActivity([:], generation: scan.currentScanGeneration)
    }

    private func assertOnlyTheFirstFolderStayed(
        _ files: [URL], _ cleanup: CleanupCoordinator, line: UInt = #line
    ) throws {
        XCTAssertEqual(cleanup.lastResult?.skipped.map(\.path), [folder(of: files[0]).path], line: line)
        guard case .holdsReportOnly(_, let note) = cleanup.lastResult?.skipped.first?.error else {
            return XCTFail("expected .holdsReportOnly", line: line)
        }
        XCTAssertEqual(note, dump, line: line)
        XCTAssertTrue(fx.exists(files[0]), line: line)
        XCTAssertFalse(fx.exists(files[1]), line: line)
    }

    // MARK: - The engine's second look

    func testCleanSelectedHandsOverTheScansReportOnlyFolders() async throws {
        let models = try fx.makeModels()
        landUnheld(models.files, in: models.scan)

        await runClean(models)

        try assertOnlyTheFirstFolderStayed(models.files, models.cleanup)
        let lines = CleanTaskText.resultKept(try XCTUnwrap(models.flow.result))
        XCTAssertEqual(lines.map(\.text), ["1 item skipped: holds items Pare only reports."])
        XCTAssertEqual(lines.first?.items.map(\.detail), ["blob.bin"])
    }

    func testTheTrayHandsOverTheScansReportOnlyFolders() async throws {
        let models = try fx.makeTrayModels(inTray: 0)
        landUnheld(models.files, in: models.scan)
        models.files.forEach { models.disk.addToReview(fx.entry(folder(of: $0))) }

        await runClean(models)

        try assertOnlyTheFirstFolderStayed(models.files, models.cleanup)
    }

    func testCleanTheRestHandsOverTheNewScansReportOnlyFolders() async throws {
        let models = try fx.makeModels(["one", "two", "three"], engine: fx.hermetic.makeEngine(openFiles: openFiles))
        land(models.files.map { fx.finding(folder(of: $0)) }, in: models.scan)
        // The third is cleaned: a Result with nothing cleaned offers no second try.
        openFiles.hold(Array(models.files.prefix(2)))
        await runClean(models)
        XCTAssertEqual(models.flow.result?.kept.count, 2)
        landUnheld(models.files, in: models.scan)

        openFiles.hold([])
        models.flow.openRest()
        XCTAssertEqual(models.flow.review?.findings.count, 2)
        models.flow.start()
        await waitForCleanupToFinish(models.cleanup)

        try assertOnlyTheFirstFolderStayed(models.files, models.cleanup)
    }

    // MARK: - A newer scan

    func testANewerScanWithoutTheFileDoesNotFreeItsFolder() async throws {
        let models = try fx.makeModels()
        landUnheld(models.files, in: models.scan)
        XCTAssertTrue(models.flow.open())

        land(models.files.map { fx.finding(folder(of: $0)) }, in: models.scan)
        XCTAssertNil(models.scan.reportOnlyHolders.note(inFolder: folder(of: models.files[0]).path))
        models.flow.start()
        await waitForCleanupToFinish(models.cleanup)

        try assertOnlyTheFirstFolderStayed(models.files, models.cleanup)
    }

    func testANewerScanThatHoldsTheFolderTakesItOutOfTheReview() throws {
        let models = try fx.makeModels()
        land(models.files.map { fx.finding(folder(of: $0)) }, in: models.scan)
        XCTAssertTrue(models.flow.open())

        land([heldFolder(of: models.files[0]), fx.finding(folder(of: models.files[1])), largeFile(models.files[0])], in: models.scan)
        models.flow.refreshReview()

        XCTAssertEqual(fx.sorted(models.flow.review), [folder(of: models.files[1]).path])
        XCTAssertEqual(models.flow.review?.leftOut.map(\.reason), [.reportOnlyInside])
        XCTAssertEqual(models.flow.review?.leftOut.map(\.detail), ["blob.bin"])
    }

    func testAnEmptyScanLeavesNothingToClean() throws {
        let models = try fx.makeModels()
        landUnheld(models.files, in: models.scan)
        XCTAssertTrue(models.flow.open())

        land([], in: models.scan)
        models.flow.refreshReview()
        models.flow.start()

        XCTAssertEqual(models.cleanup.cleanSerial, 0)
        XCTAssertTrue(fx.allExist(models.files))
    }

    func testATrayRowTheScanHoldsNowIsNamedWithItsFile() throws {
        let models = try fx.makeTrayModels(inTray: 0)
        land(models.files.map { fx.finding(folder(of: $0)) }, in: models.scan)
        models.files.forEach { models.disk.addToReview(fx.entry(folder(of: $0))) }
        land([heldFolder(of: models.files[0]), fx.finding(folder(of: models.files[1]))], in: models.scan)

        XCTAssertTrue(models.flow.open())

        XCTAssertEqual(fx.sorted(models.flow.review), [folder(of: models.files[1]).path])
        XCTAssertEqual(models.flow.review?.leftOut.map(\.reason), [.reportOnlyInside])
        XCTAssertEqual(models.flow.review?.leftOut.map(\.detail), ["blob.bin"])
    }

    // MARK: - The list

    func testAHeldFolderIsNeverTickedAndSaysWhy() throws {
        let models = try fx.makeModels()
        let held = heldFolder(of: models.files[0])
        let free = fx.finding(folder(of: models.files[1]))
        land([held, free, largeFile(models.files[0])], in: models.scan)

        let row = try XCTUnwrap(models.scan.cleanRows.first { $0.record.folderPath == held.path })
        XCTAssertEqual(row.group, .sizeOnly)
        XCTAssertFalse(row.isSelectable)
        XCTAssertEqual(models.scan.rowSubtitle(row), "Holds a file Pare only reports: blob.bin")
        XCTAssertEqual(models.scan.selectedFindingsForClean().map(\.path), [free.path], "not ticked by the scan")

        models.scan.selectAllSafe()
        models.scan.toggleCategory(.userCaches, includeReview: true)
        models.scan.cleanSections.forEach { models.scan.toggleCleanSection($0) }
        models.scan.toggleFolder(ScanDashboardViewModel.folderRow(row))
        models.scan.toggleSelection(path: held.path)

        XCTAssertFalse(models.scan.isSelected(path: held.path))
        XCTAssertFalse(models.scan.selectedFindingsForClean().contains { $0.path == held.path })
    }
}
