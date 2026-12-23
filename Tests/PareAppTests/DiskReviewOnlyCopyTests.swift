import XCTest
import PareCore
@testable import PareApp

/// A possible only copy reaches the review tray only when the user adds it itself, and the tray and sheet say why it matters.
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

    // MARK: - Confirmation sheet

    func testTheSheetNamesEveryPossibleOnlyCopyFirstAndOnce() {
        let vm = makeViewModel()
        for path in [cache, archive, backup, encrypted] { vm.addToReview(entry(path)) }

        let config = DiskReviewTrayConfirmation.config(findings: vm.reviewTrayFindings, totals: vm.reviewCleanupTotals)
        let texts = config.infoLines.map(\.text)

        XCTAssertEqual(Array(texts.prefix(3)), [onlyBackup, encryptedBackup, archiveWarning])
        XCTAssertEqual(texts.last, cache)
        XCTAssertFalse(texts.contains(archive), "the warning line already names it")
        XCTAssertEqual(config.warningText, "Includes 3 Review items.")
        XCTAssertEqual(config.subtitle, "4 findings")
    }

    /// A scan in another window finds, while the sheet is open, that the backup is now the last one.
    func testAnItemThatBecameAPossibleOnlyCopyStaysInTheTrayWithItsWarning() {
        var latest = [finding(backup, .review, .deviceBackups)]
        let vm = makeViewModel { latest }
        vm.addToReview(entry(backup))
        vm.requestReviewCleanup()
        XCTAssertEqual(vm.pendingCleanup, .diskReview)
        latest = [finding(backup, .review, .deviceBackups, reason: onlyBackup, annotations: [.onlyDeviceBackup])]

        vm.confirmReviewCleanup()

        XCTAssertNil(vm.pendingCleanup)
        XCTAssertEqual(vm.cleanupState, .idle, "nothing may be cleaned")
        XCTAssertEqual(vm.reviewTrayFindings.map(\.mayBeOnlyCopy), [true])
    }

    func testOrdinaryItemsGetNoWarning() {
        let review = finding(cache, .review, .userCaches)

        let config = DiskReviewTrayConfirmation.config(
            findings: [review], totals: CleanupRouteTotals(permanent: .zero, trash: .init(count: 1, bytes: 10)))

        XCTAssertNil(review.onlyCopyWarning)
        XCTAssertEqual(config.infoLines.last?.text, cache)
        XCTAssertFalse(config.infoLines.contains { $0.text.contains("only copy") })
    }

    // MARK: - Helpers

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
