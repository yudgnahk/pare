#if DEBUG
import PareCore
import SwiftUI

/// Both cleans on their task screens: each Review, the run and every way it can end; `13` selects them all.
extension SnapshotRenderer {
    static var cleanTaskScenes: [Scene] {
        [
            clean("13a-clean-review") { openReview($0, report: SnapshotFixtures.scanReport) },
            clean("13b-clean-review-warnings", opensGroups: true, opensReasons: true, height: 1700) { store in
                openReview(store, report: warningsReport, ticksReview: true)
                // Through the real path: an exclusion made while the Review is open.
                store.scan.applyExclusions(of: [SnapshotFixtures.homeURL.path + "/Library/Caches/com.spotify.client"])
            },
            clean("13c-clean-review-empty", opensReasons: true) { store in
                openReview(store, report: SnapshotFixtures.scanReport)
                store.scan.applyExclusions(of: [SnapshotFixtures.homeURL.path])
            },
            clean("13d-clean-progress") { store in
                showResults(store)
                store.cleanup.applySnapshotState(.cleaning, owner: .selected)
                store.cleanTask.applySnapshotStage(.cleaning)
            },
            result("13e-clean-result-complete", CleanTaskResult(kind: .cleaned(completeOutcome), canUndo: true)),
            result(
                "13f-clean-result-partly", opensReasons: true, height: 900,
                CleanTaskResult(kind: .cleaned(partlyOutcome), historySaveFailed: true, canUndo: true)
            ),
            result("13g-clean-result-nothing", CleanTaskResult(kind: .cleaned(.empty))),
            result("13h-clean-undo-partly-failed", CleanTaskResult(kind: undoneKind, canUndo: true)),
            result(
                "13i-clean-engine-error",
                CleanTaskResult(kind: .failed("The undo record could not be saved, so nothing was removed."))
            ),
            clean("13j-clean-result-waits-for-uninstall") { store in
                showResults(store)
                store.cleanTask.applySnapshotStage(.result(CleanTaskResult(kind: .cleaned(completeOutcome), canUndo: true)))
                store.apps.applySnapshotUninstall(
                    apps: SnapshotFixtures.uninstallApps, selected: [], batch: SnapshotFixtures.uninstallBatch, isRunning: true
                )
            },
            clean("13k-clean-result-rest", opensReasons: true) { showRest($0, scanned: true) },
            clean("13l-clean-result-rest-waits") { showRest($0, scanned: false) },
            clean("13m-clean-rest-review", opensGroups: true, opensReasons: true, height: 900) { store in
                showRest(store, scanned: true)
                store.cleanTask.openRest()
            },
            clean("13r-clean-review-dependencies", prepare: openDependencyReview),
            clean("13s-clean-review-held-folder", opensReasons: true) { store in
                openReview(store, report: SnapshotFixtures.scanReport)
                store.scan.applySnapshotResults(SnapshotFixtures.heldFolderReport, owners: SnapshotFixtures.ownerInputs)
                store.cleanTask.refreshReview()
            },
            clean("13t-clean-review-unchecked-projects", opensGroups: true, height: 1500, prepare: openUncheckedReview),
        ] + trayCleanScenes
    }

    /// The Disk Analyzer tray's clean: `13n` to `13q`.
    private static var trayCleanScenes: [Scene] {
        [
            clean("13n-tray-review", of: .diskReview) { store in
                openResults(store)
                fillTray(store, with: [SnapshotFixtures.homeURL.path + "/Library/Caches"])
                store.diskClean.open()
            },
            clean("13o-tray-review-warnings", of: .diskReview, opensReasons: true, height: 1500) { store in
                store.scan.applySnapshotResults(
                    manyPathsReport, cacheActivity: SnapshotFixtures.cacheActivity, owners: SnapshotFixtures.ownerInputs
                )
                SnapshotFixtures.trayEntries.forEach { store.disk.addToReview($0) }
                store.diskClean.open()
                // Through the real path: an exclusion made while the Review is open.
                store.scan.applyExclusions(of: [SnapshotFixtures.homeURL.path + "/Library/Caches/com.spotify.client"])
            },
            clean("13p-tray-progress", of: .diskReview) { store in
                store.cleanup.applySnapshotState(.cleaning, owner: .diskReview)
                store.diskClean.applySnapshotStage(.cleaning)
            },
            clean("13q-tray-result-partly", of: .diskReview, opensReasons: true, height: 900) { store in
                store.diskClean.applySnapshotStage(
                    .result(CleanTaskResult(kind: .cleaned(partlyOutcome), historySaveFailed: true, canUndo: true))
                )
            },
        ]
    }

    private static func fillTray(_ store: AppModelStore, with paths: [String]) {
        for path in paths {
            let url = URL(fileURLWithPath: path)
            store.disk.addToReview(DiskEntry(
                id: path, url: url, name: url.lastPathComponent, isDirectory: true, isPackage: false,
                sizeBytes: 1_000_000_000, itemCount: 1, modified: nil, kind: .folder
            ))
        }
    }

    /// The only-copy findings next to enough caches that their paths need the scroll.
    private static var manyPathsReport: ScanReport {
        let caches = (1...12).map { number in
            ScanFinding(
                category: .userCaches, riskLevel: .safe, reason: "Cache",
                path: SnapshotFixtures.homeURL.path + "/Library/Caches/com.example.tool\(number)/Cache.db-with-a-long-name",
                sizeBytes: Int64(number) * 37_000_000, lastUsed: nil, confidence: 1
            )
        }
        return SnapshotFixtures.report(of: SnapshotFixtures.onlyCopyReport.findings + caches)
    }

    /// A Result that kept four items in use, then the scan after it; `scanned` false leaves that scan running.
    private static func showRest(_ store: AppModelStore, scanned: Bool) {
        openResults(store)
        let kept = restFindings.map { CleanReview.Kept(path: $0.path, risk: $0.riskLevel) }
        let line = SkipReasonLine(group: CleanupSkipGroup(
            reason: .inUse, count: kept.count, items: kept.map { .init(path: $0.path, detail: "node (pid 4312)") }
        ))
        let outcome = CleanupOutcome(totals: completeOutcome.totals, skippedCount: kept.count, skipLines: [line])
        store.cleanTask.applySnapshotStage(
            .result(CleanTaskResult(kind: .cleaned(outcome), canUndo: true, kept: kept)), ownsClean: true
        )
        if scanned {
            openResults(store)
        } else {
            store.scan.applySnapshotCleaned()
            store.scan.applySnapshotScanning(step: 2, completed: 14, total: 36, title: "Scanning developer caches…")
        }
    }

    /// Two plain caches, the hot npm cache and a device's only backup.
    private static var restFindings: [ScanFinding] {
        let caches = ["/.npm/_cacache", "/Library/Caches/Homebrew", "/Library/Caches/com.spotify.client"]
            .map { SnapshotFixtures.homeURL.path + $0 }
        return warningsReport.findings.filter { caches.contains($0.path) || $0.annotations.contains(.onlyDeviceBackup) }
    }

    private static func openResults(_ store: AppModelStore) {
        store.scan.applySnapshotResults(
            warningsReport, cacheActivity: SnapshotFixtures.cacheActivity, owners: SnapshotFixtures.ownerInputs
        )
    }

    private static let completeOutcome = CleanupOutcome(totals: SnapshotFixtures.cleanupOutcome.totals)

    private static var partlyOutcome: CleanupOutcome {
        let whole = SnapshotFixtures.cleanupOutcome
        return CleanupOutcome(
            totals: whole.totals, unfinishedCount: 1, skippedCount: whole.skippedCount, skipLines: whole.skipLines
        )
    }

    private static var undoneKind: CleanTaskResult.Kind {
        let report = SnapshotFixtures.partialRestoreReport
        return .undone(restored: report.restoredCount, failed: report.failures.count, report: report)
    }

    /// Possible only copies next to site data, so every warning of a Review shows at once.
    private static var warningsReport: ScanReport {
        SnapshotFixtures.report(of: SnapshotFixtures.scanReport.findings + SnapshotFixtures.onlyCopyReport.findings.filter {
            $0.riskLevel == .review
        })
    }

    private static func showResults(_ store: AppModelStore) {
        store.scan.applySnapshotResults(
            SnapshotFixtures.scanReport, cacheActivity: SnapshotFixtures.cacheActivity, owners: SnapshotFixtures.ownerInputs
        )
    }

    private static func openReview(_ store: AppModelStore, report: ScanReport, ticksReview: Bool = false) {
        store.scan.applySnapshotResults(report, cacheActivity: SnapshotFixtures.cacheActivity, owners: SnapshotFixtures.ownerInputs)
        if ticksReview {
            store.scan.cleanRows.filter { $0.record.riskLevel == .review }
                .forEach { store.scan.toggleFolder(ScanDashboardViewModel.folderRow($0)) }
        }
        store.cleanTask.open()
    }

    /// Every project row ticked by hand although no project got its label.
    private static func openUncheckedReview(_ store: AppModelStore) {
        store.scan.applySnapshotResults(
            SnapshotFixtures.scanReport, cacheActivity: SnapshotFixtures.cacheActivity,
            projectActivity: ["/nonexistent/pare-fixture/other": ProjectActivityLabel(newestEditDate: .distantPast)],
            owners: SnapshotFixtures.ownerInputs
        )
        store.scan.cleanRows.filter { $0.group == .projects && !store.scan.isSelected(path: $0.record.folderPath) }
            .forEach { store.scan.toggleFolder(ScanDashboardViewModel.folderRow($0)) }
        store.cleanTask.open()
    }

    private static func result(
        _ name: String, opensReasons: Bool = false, height: CGFloat = AppTheme.Window.minHeight, _ result: CleanTaskResult
    ) -> Scene {
        clean(name, opensReasons: opensReasons, height: height) { store in
            showResults(store)
            store.cleanTask.applySnapshotStage(.result(result))
        }
    }

    /// The whole shell at the smallest window, so the sidebar mark and the hidden page are in the picture.
    private static func clean(
        _ name: String, of owner: CleanOwner = .selected, opensGroups: Bool = false, opensReasons: Bool = false,
        height: CGFloat = AppTheme.Window.minHeight, prepare: @escaping @MainActor (AppModelStore) -> Void
    ) -> Scene {
        Scene(
            name: name, destination: owner.destination, width: AppTheme.Window.minWidth, height: height,
            root: { store in
                AnyView(MainShellView(selection: .constant(owner.destination), models: store, snapshotRoute: { route in
                    guard route == .task(owner.taskKind) else { return nil }
                    return AnyView(CleanTaskScreen(
                        model: owner == .selected ? store.cleanTask : store.diskClean,
                        startsWithGroupsOpen: opensGroups, startsWithReasonsOpen: opensReasons
                    ))
                }))
            },
            prepare: prepare
        )
    }
}
#endif
