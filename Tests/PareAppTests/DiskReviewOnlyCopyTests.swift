import XCTest
import PareCore
@testable import PareApp

/// A possible only copy reaches the review tray only when the user adds it itself, and the tray and its Review say why it matters.
@MainActor
final class DiskReviewOnlyCopyTests: XCTestCase {

    private static let library = "/nonexistent/pare-only-copy/home/Library"
    private let archive = library + "/Developer/Xcode/Archives/2026-01-01/Shop.xcarchive"
    private let backup = library + "/Application Support/MobileSync/Backup/00008110-000A"
    private let encrypted = library + "/Application Support/MobileSync/Backup/00008110-000B"
    private let cache = library + "/Caches/com.acme.app"
    private let onlyBackup = "Only complete backup of iPhone (26.1), 200d old. Back up again before deleting."
    private let encryptedBackup = "iPad (26.1) — encrypted backup from 1 Jan 2026. "
        + "Newer ones aren't encrypted: no saved passwords or Health data."
    private let archiveWarning = "Shop.xcarchive: may be your only copy of this build and its dSYMs"

    private var findings: [ScanFinding] {
        [
            finding(cache, .safe, .userCaches),
            finding(archive, .review, .developerBuildArtifacts),
            finding(backup, .review, .deviceBackups, reason: onlyBackup, annotations: [.onlyDeviceBackup]),
            finding(encrypted, .review, .deviceBackups, reason: encryptedBackup, annotations: [.onlyEncryptedDeviceBackup]),
        ]
    }

    // MARK: - Adding

    func testAParentFolderLeavesPossibleOnlyCopiesOutAndSaysSo() {
        let vm = makeViewModel()

        vm.addToReview(entry(Self.library))

        XCTAssertEqual(vm.reviewTrayFindings.map(\.path), [cache])
        XCTAssertEqual(vm.reviewTrayLeftOutNote, "3 possible only copies left out. Add each on its own.")

        vm.addToReview(entry(archive))
        vm.addToReview(entry(backup))

        XCTAssertEqual(Set(vm.reviewTrayFindings.map(\.path)), [cache, archive, backup])
        XCTAssertEqual(vm.reviewTrayLeftOutNote, "1 possible only copy left out. Add it on its own.")

        vm.clearReview()
        XCTAssertNil(vm.reviewTrayLeftOutNote)
    }

    func testAFolderHoldingOnlyPossibleOnlyCopiesAddsNothing() {
        for folder in ["/Application Support/MobileSync", "/Developer/Xcode/Archives/2026-01-01"] {
            let vm = makeViewModel()

            guard case .holdsOnlyCopies = vm.addToReview(entry(Self.library + folder)) else { return XCTFail(folder) }

            XCTAssertEqual(vm.reviewTrayCount, 0, folder)
            XCTAssertNil(vm.reviewTrayLeftOutNote, folder)
        }
    }

    func testAnItemInsideAnArchiveAddsTheNamedArchive() {
        let vm = makeViewModel()

        guard case .insideFinding(let container) = vm.addToReview(entry(archive + "/dSYMs")) else {
            return XCTFail("expected .insideFinding")
        }

        XCTAssertEqual(container.path, archive)
        XCTAssertEqual(vm.reviewTrayFindings.map(\.path), [archive])
    }

    func testBatchOfFoldersDoesNotCountPossibleOnlyCopies() {
        let vm = makeViewModel()
        let batch = DiskReviewBatchSummary(resolutions: [
            vm.reviewResolution(for: entry(Self.library)),
            vm.reviewResolution(for: entry(Self.library + "/Application Support/MobileSync")),
        ])

        XCTAssertEqual(batch.findingPaths, [cache])
        XCTAssertEqual(batch.selectedItemCount, 1)
    }

    // MARK: - The Review

    func testTheReviewNamesEveryPossibleOnlyCopyOnceAndKeepsEveryPathReachable() throws {
        let vm = makeViewModel()
        for path in [cache, archive, backup, encrypted] { vm.addToReview(entry(path)) }

        let review = try openReview(of: vm)

        let header = CleanTaskText.reviewHeader(review)
        XCTAssertEqual(header.title, "Review & Clean")
        XCTAssertEqual(header.facts, "4 findings")
        XCTAssertEqual(header.backTitle, "Disk Analyzer")
        let warnings = CleanTaskText.reviewWarnings(review)
        XCTAssertEqual(warnings, [onlyBackup, encryptedBackup, archiveWarning])
        XCTAssertEqual(CleanTaskText.reviewFooter(review, waitingFor: nil, confirm: {}).warnings, warnings)
        XCTAssertEqual(CleanTaskText.reviewNotes(review).map(\.text), [
            "Moves to Trash: \(ScanReportPresenter.formatFindingSize(bytes: 40, isComplete: true)) · can be undone",
            "Each finding is cleaned whole, unselected parts too.",
            "Includes 3 Review items.",
        ])
        for line in warnings + CleanTaskText.reviewNotes(review).map(\.text) {
            XCTAssertTrue(header.announcement.contains(line), line)
        }
        let groups = review.groups
        XCTAssertEqual(groups.map { CleanTaskText.cardTitle($0, of: review.owner) }, ["From the tray"])
        XCTAssertEqual(groups.flatMap(\.rows).map(\.folderPath).sorted(), [cache, archive, backup, encrypted].sorted())
        XCTAssertTrue(groups.allSatisfy { $0.folded.isEmpty }, "No path hides behind a count")
        let noted = groups.flatMap(\.rows).filter { CleanTaskText.rowNote($0) == "May be your only copy" }
        XCTAssertEqual(noted.map(\.folderPath).sorted(), [archive, backup, encrypted].sorted())
    }

    func testOrdinaryItemsGetNoWarning() throws {
        let review = finding(cache, .review, .userCaches)
        let vm = makeViewModel { [review] }
        vm.addToReview(entry(cache))

        let shown = try openReview(of: vm)

        XCTAssertNil(review.onlyCopyWarning)
        XCTAssertTrue(CleanTaskText.reviewWarnings(shown).isEmpty)
        XCTAssertEqual(shown.groups.flatMap(\.rows).map(\.folderPath), [cache])
        XCTAssertEqual(shown.groups.flatMap(\.rows).compactMap { CleanTaskText.rowNote($0) }, [])
        XCTAssertTrue(CleanTaskText.reviewNotes(shown).contains { $0.text == "Includes 1 Review item." })
    }

    // MARK: - Helpers

    /// The Review the tray's flow freezes; nothing is cleaned.
    private func openReview(of vm: DiskAnalyzerViewModel) throws -> CleanReview {
        let flow = CleanTaskModel(cleanup: vm.coordinator, scan: ScanDashboardViewModel(), tray: vm)
        XCTAssertTrue(flow.open())
        return try XCTUnwrap(flow.review)
    }

    private func makeViewModel(_ latest: (() -> [ScanFinding])? = nil) -> DiskAnalyzerViewModel {
        let engine = SnapshotFixtures.inertEngine(
            store: CleanupTransactionStore(directory: URL(fileURLWithPath: "/nonexistent/pare-only-copy/transactions")))
        let fixed = findings
        return DiskAnalyzerViewModel(findingsProvider: latest ?? { fixed }, coordinator: CleanupCoordinator(engine: engine))
    }

    private func finding(
        _ path: String, _ risk: RiskLevel, _ category: ScanCategory,
        reason: String = "test", annotations: [FindingAnnotation] = []
    ) -> ScanFinding {
        ScanFinding(category: category, riskLevel: risk, reason: reason, path: path, sizeBytes: 10,
                    lastUsed: nil, confidence: 1, annotations: annotations)
    }

    private func entry(_ path: String) -> DiskEntry {
        let url = URL(fileURLWithPath: path)
        return DiskEntry(id: path, url: url, name: url.lastPathComponent, isDirectory: true, isPackage: false,
                         sizeBytes: 10, itemCount: 1, modified: nil, kind: .folder)
    }
}
