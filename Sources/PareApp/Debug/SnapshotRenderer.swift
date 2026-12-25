import SwiftUI

#if DEBUG
import AppKit
import PareCore

/// DEBUG-only: `PARE_SNAPSHOT_DIR=<dir> PareApp` renders key screens to PNG in light + dark, then quits.
@MainActor
enum SnapshotRenderer {
    static let environmentKey = "PARE_SNAPSHOT_DIR"
    private static let size = CGSize(width: 1240, height: 800)

    struct Scene {
        let name: String
        let destination: AppDestination
        /// Long enough for appear springs and count-ups to settle before capture.
        var settleSeconds: Double = 2.4
        var width: CGFloat = SnapshotRenderer.size.width
        var height: CGFloat = 800
        /// Sheets open in their own window, so a scene with one renders it in place of the shell.
        var sheet: (@MainActor (AppModelStore) -> AnyView)?
        let prepare: @MainActor (AppModelStore) -> Void
    }

    static func runIfRequested() -> Bool {
        guard let dir = ProcessInfo.processInfo.environment[environmentKey] else { return false }
        PermissionCoachingModel.snapshotOverride = .init(status: .granted)
        hideAppWindows()
        Task { @MainActor in
            await renderAll(to: URL(fileURLWithPath: dir, isDirectory: true))
            NSApp.terminate(nil)
        }
        return true
    }

    private static func renderAll(to directory: URL) async {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let only = ProcessInfo.processInfo.environment["PARE_SNAPSHOT_ONLY"]?.split(separator: ",").map(String.init)
        for scene in scenes where only?.contains(where: { scene.name.hasPrefix($0) }) ?? true {
            for (suffix, appearanceName) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                PermissionCoachingModel.snapshotOverride = .init(status: .granted)
                let store = SnapshotFixtures.makeModelStore()
                scene.prepare(store)
                let url = directory.appendingPathComponent("\(scene.name)-\(suffix).png")
                await render(store: store, scene: scene, appearance: appearanceName, to: url)
            }
        }
    }

    private static func render(
        store: AppModelStore,
        scene: Scene,
        appearance: NSAppearance.Name,
        to url: URL
    ) async {
        let size = CGSize(width: scene.width, height: scene.height)
        let root = scene.sheet?(store)
            ?? AnyView(MainShellView(selection: .constant(scene.destination), models: store))
        let wrapped = DisplayScaleReader { root }
            .environmentObject(TextZoomController())
            .environment(\.isSnapshotRendering, true)
            .frame(width: size.width, height: size.height)

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.identifier = sceneWindowIdentifier
        window.appearance = NSAppearance(named: appearance)
        window.backgroundColor = .windowBackgroundColor
        let host = NSHostingView(rootView: wrapped)
        host.frame = NSRect(origin: .zero, size: size)
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -30_000, y: -30_000))
        window.orderFrontRegardless()

        try? await Task.sleep(nanoseconds: UInt64(scene.settleSeconds * 1_000_000_000))
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
            host.cacheDisplay(in: host.bounds, to: rep)
        }
        if let data = rep.representation(using: .png, properties: [:]) {
            do {
                try data.write(to: url)
            } catch {
                NSLog("Snapshot write failed for \(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        window.orderOut(nil)
    }
}

// MARK: - Scenes

extension SnapshotRenderer {
    /// An expanded record: one item back, one kept out by a new copy, one gone, and the skip reasons.
    private static func expandedHistoryRecord(_ store: AppModelStore) -> AnyView {
        let record = SnapshotFixtures.partlyRestoredTransaction
        return AnyView(TransactionCard(
            transaction: record,
            summary: HistoryRecordSummary(transaction: record, places: SnapshotFixtures.places(in: record)),
            isExpanded: true, showsTrashHint: true, isRestoring: false, canRestore: true,
            report: SnapshotFixtures.partialRestoreReport,
            formatBytes: store.history.formattedBytes, formatDate: store.history.formattedDate,
            onToggle: {}, onRestoreItem: { _ in }, onRestoreAll: {}
        ).frame(width: 820).padding(24))
    }

    /// The skip reasons opened, and the banner of an Undo that left items behind.
    private static func skipReasonsAndUndo(_: AppModelStore) -> AnyView {
        let lines = SnapshotFixtures.cleanupOutcome.skipLines
        return AnyView(VStack(alignment: .leading, spacing: 20) {
            SkipReasonList(lines: lines, expanded: Set(lines.map(\.id)))
            UndoneBanner(
                title: SnapshotFixtures.partialRestoreReport.title, detail: SnapshotFixtures.partialRestoreReport.detail,
                hasFailures: true, onRetry: {}, onDismiss: {}
            )
        }.frame(width: 820).padding(24))
    }

    /// The review tray above the sheet it opens.
    private static func reviewTraySheet(_ store: AppModelStore) -> AnyView {
        let disk = store.disk
        return AnyView(VStack(spacing: 0) {
            DiskReviewTray(
                count: disk.reviewTrayCount, totalBytes: disk.reviewTrayTotalBytes,
                reviewRiskCount: disk.reviewTrayReviewRiskCount, findings: disk.reviewTrayFindings,
                formatBytes: disk.formattedBytes, onClear: {}, onReviewAndClean: {}, leftOutNote: disk.reviewTrayLeftOutNote
            )
            sheet(DiskReviewTrayConfirmation.config(findings: disk.reviewTrayFindings, totals: disk.reviewCleanupTotals))
        })
    }

    /// The details pane of a file no Smart Scan rule covers; the app's own folder, so it exists and can be removed.
    private static func notCheckedPane(_ store: AppModelStore) -> AnyView {
        let url = Bundle.main.bundleURL
        return AnyView(DiskInspectorPane(
            entry: DiskEntry(
                id: DiskEntry.standardizedID(for: url), url: url, name: "Holiday video.mov", isDirectory: false,
                isPackage: false, sizeBytes: 4_300_000_000, itemCount: 1, modified: nil, kind: .video
            ),
            resolution: .notCandidate, formatBytes: store.disk.formattedBytes,
            onReveal: { _ in }, onCopyPath: { _ in }, onAddToReview: { _ in }, onRunSmartScan: {}
        ))
    }

    /// Quick Clean, Deep Clean and Clean Selected side by side.
    private static func cleanSheets(_ store: AppModelStore) -> AnyView {
        let view = ScanDashboardView(viewModel: store.scan, volume: store.volume, exclusions: store.exclusions)
        return AnyView(HStack(spacing: 0) {
            sheet(view.quickCleanConfig)
            sheet(view.deepCleanConfig)
            sheet(view.selectedCleanConfig)
        }.fixedSize(horizontal: false, vertical: true))
    }

    private static func sheet(_ config: CleanConfirmationSheet.Config) -> AnyView {
        AnyView(CleanConfirmationSheet(config: config, onCancel: {}, onConfirm: {}))
    }

    private static func showCleaned(_ store: AppModelStore) {
        store.scan.applySnapshotResults(SnapshotFixtures.scanReport, owners: SnapshotFixtures.ownerInputs)
        store.cleanup.applySnapshotState(
            .done(bytesFreed: 12_884_901_888, skippedCount: 0), outcome: SnapshotFixtures.cleanupOutcome,
            undo: SnapshotFixtures.partlyRestoredTransaction
        )
    }

    /// One row per state, docker being the longest name.
    private static func developerToolsCard(_: AppModelStore) -> AnyView {
        let model = DeveloperToolsViewModel(registry: ConfirmedToolRegistry(store: NoConfirmedToolStore()))
        model.applySnapshot(rows: [
            .init(tool: .go, state: .confirmed(path: "/usr/local/go/bin/go")),
            .init(tool: .uv, state: .notFound(changed: false)),
            .init(tool: .pnpm, state: .rejected(path: "/opt/homebrew/bin/pnpm", reason: .notThisTool)),
            .init(tool: .docker, state: .available(path: "/usr/local/bin/docker", changed: false)),
        ])
        return AnyView(DeveloperToolsCard(model: model).padding(24))
    }

    /// Empty, then filled with a folder that could not be saved; the lists live in a temporary folder.
    private static func exclusionSheets(_: AppModelStore) -> AnyView {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pare-shots-\(UUID().uuidString)")
        let empty = ExclusionListViewModel(store: ExclusionStore(fileURL: folder.appendingPathComponent("empty.json")))
        let filled = ExclusionListViewModel(store: ExclusionStore(fileURL: folder.appendingPathComponent("filled.json")))
        ["/Users/you/Projects/site", "/Users/you/Movies"].forEach { filled.add(folder: URL(fileURLWithPath: $0)) }
        filled.errorMessage = "Not saved: You don’t have permission to save the file “exclusions.json”."
        try? FileManager.default.removeItem(at: folder)
        return AnyView(HStack(spacing: 0) {
            ExclusionListView(viewModel: empty)
            ExclusionListView(viewModel: filled)
        })
    }

    static var scenes: [Scene] {
        [
            Scene(name: "01-smart-scan-idle", destination: .smartScan) { _ in },
            Scene(name: "02-smart-scan-scanning", destination: .smartScan) { store in
                store.scan.applySnapshotScanning(step: 2, completed: 21, total: 36, title: "Browser caches…")
            },
            Scene(name: "02b-smart-scan-preparing", destination: .smartScan) { store in
                store.scan.applySnapshotFinalizing(total: 36)
            },
            Scene(name: "03-smart-scan-results", destination: .smartScan) { store in
                store.scan.applySnapshotResults(
                    SnapshotFixtures.scanReport, cacheActivity: SnapshotFixtures.cacheActivity, owners: SnapshotFixtures.ownerInputs
                )
            },
            Scene(name: "03b-smart-scan-results-full", destination: .smartScan, height: 1500) { store in
                store.scan.applySnapshotResults(
                    SnapshotFixtures.scanReport, cacheActivity: SnapshotFixtures.cacheActivity, owners: SnapshotFixtures.ownerInputs
                )
            },
            Scene(name: "03c-smart-scan-hot-cache", destination: .smartScan, height: 1800) { store in
                store.scan.applySnapshotResults(
                    SnapshotFixtures.scanReport, cacheActivity: SnapshotFixtures.cacheActivity,
                    projectActivity: SnapshotFixtures.projectActivity, owners: SnapshotFixtures.ownerInputs
                )
                store.scan.setOwnerFilter(ScanDashboardViewModel.toolsChipId)
                store.scan.toggleCleanExpanded(.developerTools)
            },
            Scene(name: "03g-smart-scan-smallest", destination: .smartScan, width: AppTheme.Window.minWidth, height: AppTheme.Window.minHeight) { store in
                store.scan.applySnapshotResults(
                    SnapshotFixtures.scanReport, cacheActivity: SnapshotFixtures.cacheActivity, owners: SnapshotFixtures.ownerInputs
                )
                store.scan.setOwnerFilter(ScanDashboardViewModel.toolsChipId)
            },
            Scene(name: "03j-smart-scan-other-filter", destination: .smartScan, height: 1100) { store in
                store.scan.applySnapshotResults(
                    SnapshotFixtures.scanReport, cacheActivity: SnapshotFixtures.cacheActivity, owners: SnapshotFixtures.ownerInputs
                )
                store.scan.setOwnerFilter(ScanDashboardViewModel.otherChipId)
                store.scan.cleanSections.forEach { store.scan.toggleCleanExpanded($0.group) }
            },
            Scene(name: "03h-clean-sheets-all-categories", destination: .smartScan, width: 1400, height: 700, sheet: cleanSheets) { store in
                store.scan.applySnapshotResults(
                    SnapshotFixtures.scanReport, cacheActivity: SnapshotFixtures.cacheActivity, owners: SnapshotFixtures.ownerInputs
                )
                store.scan.cleanRows.filter { $0.record.riskLevel == .review }
                    .forEach { store.scan.toggleFolder(ScanDashboardViewModel.folderRow($0)) }
            },
            Scene(name: "04-smart-scan-cleaned", destination: .smartScan, prepare: showCleaned),
            Scene(name: "04a-smart-scan-updating", destination: .smartScan) { store in
                showCleaned(store)
                store.scan.applySnapshotCleaned()
                store.scan.applySnapshotScanning(step: 2, completed: 21, total: 36, title: "Browser caches…")
            },
            Scene(name: "04c-smart-scan-update-cancelled", destination: .smartScan, width: AppTheme.Window.minWidth, height: AppTheme.Window.minHeight) { store in
                showCleaned(store)
                store.scan.applySnapshotCleaned()
                store.scan.applySnapshotScanning(step: 2, completed: 21, total: 36, title: "Browser caches…")
                store.scan.cancelScan()
            },
            Scene(name: "03d-smart-scan-categories", destination: .smartScan, height: 2800) { store in
                store.scan.applySnapshotResults(
                    SnapshotFixtures.scanReport, cacheActivity: SnapshotFixtures.cacheActivity,
                    projectActivity: SnapshotFixtures.projectActivity, owners: SnapshotFixtures.ownerInputs
                )
                CleanCategory.allCases.forEach(store.scan.toggleCleanExpanded)
                store.scan.toggleSmallRowsExpanded(.appCaches)
            },
            Scene(name: "03e-clean-sheets", destination: .smartScan, width: 1400, sheet: cleanSheets) { store in
                store.scan.applySnapshotResults(SnapshotFixtures.onlyCopyReport, owners: SnapshotFixtures.ownerInputs)
                // One safe cache unticked, every Review row ticked.
                let cache = store.scan.cleanRows.first { $0.record.riskLevel == .safe }
                (store.scan.cleanRows.filter { $0.record.riskLevel == .review } + [cache].compactMap { $0 })
                    .forEach { store.scan.toggleFolder(ScanDashboardViewModel.folderRow($0)) }
            },
            Scene(name: "03f-only-copy-rows", destination: .smartScan, height: 1200) { store in
                store.scan.applySnapshotResults(SnapshotFixtures.onlyCopyReport, owners: SnapshotFixtures.ownerInputs)
                CleanCategory.allCases.forEach(store.scan.toggleCleanExpanded)
            },
            Scene(name: "05-disk-analyzer-empty", destination: .disk) { _ in },
            Scene(name: "05b-disk-analyzer-folder", destination: .disk, settleSeconds: 5) { store in
                store.scan.applySnapshotResults(SnapshotFixtures.scanReport, owners: SnapshotFixtures.ownerInputs)
                store.disk.open(root: URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
            },
            Scene(name: "05d-disk-analyzer-measuring", destination: .disk) { store in
                store.disk.applySnapshotMeasuring(URL(fileURLWithPath: "/"), progress: .init(scanned: 9, total: 23))
            },
            Scene(name: "05e-disk-analyzer-not-checked", destination: .disk, width: 280, height: 560, sheet: notCheckedPane) { _ in },
            Scene(name: "05c-review-tray-sheet", destination: .disk, sheet: reviewTraySheet) { store in
                store.scan.applySnapshotResults(SnapshotFixtures.onlyCopyReport, owners: SnapshotFixtures.ownerInputs)
                SnapshotFixtures.trayEntries.forEach { store.disk.addToReview($0) }
            },
            Scene(name: "06-apps", destination: .apps) { store in
                store.apps.applySnapshotUninstall(apps: SnapshotFixtures.listedApps, selected: [])
                store.apps.updateFeedback = "1 update found. 2 of 3 apps could be checked."
            },
            Scene(name: "06g-apps-homebrew-current", destination: .apps) { store in
                store.apps.applySnapshotUninstall(apps: SnapshotFixtures.listedApps, selected: [])
                store.apps.updateFeedback = store.homebrew.noNewerVersionText(for: SnapshotFixtures.listedApps[0])
            },
            Scene(name: "06b-apps-selected", destination: .apps) { store in
                store.apps.applySnapshotUninstall(
                    apps: SnapshotFixtures.uninstallApps, selected: SnapshotFixtures.uninstallSelection
                )
            },
            Scene(name: "06c-uninstall-review", destination: .apps, width: AppTheme.Window.minWidth, height: AppTheme.Window.minHeight) { store in
                store.apps.applySnapshotUninstall(
                    apps: SnapshotFixtures.uninstallApps, selected: SnapshotFixtures.uninstallSelection,
                    batch: SnapshotFixtures.uninstallBatch
                )
            },
            Scene(name: "06d-uninstall-refused", destination: .apps) { store in
                store.apps.applySnapshotUninstall(
                    apps: SnapshotFixtures.uninstallApps, selected: SnapshotFixtures.uninstallSelection,
                    batch: SnapshotFixtures.uninstallBatch, outcomes: SnapshotFixtures.uninstallOutcomes,
                    quittable: [SnapshotFixtures.uninstallApps[0].id]
                )
            },
            Scene(name: "06e-uninstall-finder", destination: .apps) { store in
                store.apps.applySnapshotUninstall(
                    apps: SnapshotFixtures.uninstallApps, selected: [], batch: SnapshotFixtures.finderUninstallBatch
                )
            },
            Scene(name: "06h-uninstall-no-app-list", destination: .apps) { store in
                store.apps.applySnapshotUninstall(
                    apps: SnapshotFixtures.uninstallApps, selected: [], batch: SnapshotFixtures.uninstallBatch,
                    outcomes: SnapshotFixtures.unlistedOutcomes
                )
            },
            Scene(name: "06f-uninstall-homebrew", destination: .apps) { store in
                let ids = SnapshotFixtures.uninstallApps.map(\.id)
                store.apps.applySnapshotUninstall(
                    apps: SnapshotFixtures.uninstallApps, selected: [], batch: SnapshotFixtures.uninstallBatch,
                    outcomes: SnapshotFixtures.removedOutcomes,
                    homebrew: [ids[0]: .removable(token: "whisper", removesLoginItem: true), ids[1]: .removed]
                )
            },
            Scene(name: "06i-uninstall-progress", destination: .apps) { store in
                store.apps.applySnapshotUninstall(
                    apps: SnapshotFixtures.uninstallApps, selected: [], batch: SnapshotFixtures.uninstallBatch,
                    outcomes: Array(SnapshotFixtures.removedOutcomes.prefix(1)), isRunning: true
                )
            },
            Scene(name: "06j-uninstall-done", destination: .apps) { store in
                store.apps.applySnapshotUninstall(
                    apps: SnapshotFixtures.uninstallApps, selected: [], batch: SnapshotFixtures.singleUninstallBatch,
                    outcomes: SnapshotFixtures.cleanOutcomes
                )
            },
            Scene(name: "06k-uninstall-waiting", destination: .apps, width: AppTheme.Window.minWidth, height: AppTheme.Window.minHeight) { store in
                store.apps.applySnapshotUninstall(
                    apps: SnapshotFixtures.uninstallApps, selected: [], batch: SnapshotFixtures.singleUninstallBatch
                )
                // Through the real feed: an uninstall waits for a clean.
                store.cleanup.applySnapshotState(.cleaning)
            },
            Scene(name: "06l-clean-waits-for-uninstall", destination: .smartScan) { store in
                showCleaned(store)
                store.apps.applySnapshotUninstall(
                    apps: SnapshotFixtures.uninstallApps, selected: [], batch: SnapshotFixtures.uninstallBatch, isRunning: true
                )
            },
            Scene(name: "07-maintenance", destination: .maintenance) { $0.maintenance.applySnapshot() },
            Scene(name: "07b-maintenance-results", destination: .maintenance) { store in
                store.maintenance.applySnapshot(
                    states: [
                        MaintenanceCatalog.restartFinder.id: .success,
                        MaintenanceCatalog.vacuumDatabases.id: .partlyDone("Skipped Safari: still open."),
                        MaintenanceCatalog.dockerPrune.id: .nothingDone("Docker had nothing to remove."),
                    ],
                    docker: LocalDockerEndpoint(context: "desktop-linux", host: "unix:///var/run/docker.sock")
                )
            },
            Scene(name: "07c-maintenance-nothing-done", destination: .maintenance, width: AppTheme.Window.minWidth, height: AppTheme.Window.minHeight) { store in
                store.maintenance.applySnapshot(states: [
                    MaintenanceCatalog.vacuumDatabases.id: .nothingDone("Skipped Mail and Safari: no Full Disk Access."),
                ])
            },
            Scene(name: "08-history", destination: .history) { store in
                store.history.applySnapshotTransactions(SnapshotFixtures.historyTransactions())
            },
            Scene(name: "08b-history-expanded", destination: .history, sheet: expandedHistoryRecord) { _ in },
            Scene(name: "04b-skip-reasons", destination: .smartScan, sheet: skipReasonsAndUndo) { _ in },
            Scene(name: "09b-developer-tools", destination: .settings, width: 620, height: 360, sheet: developerToolsCard) { _ in },
            Scene(name: "09-settings", destination: .settings) { _ in },
            Scene(name: "09d-excluded-paths", destination: .settings, width: 2 * AppTheme.Sheet.standardWidth, height: AppTheme.Sheet.standardHeight, sheet: exclusionSheets) { _ in },
            Scene(name: "11-processes", destination: .processes) { store in
                store.processes.applySnapshotTree(SnapshotFixtures.processTree, expanded: SnapshotFixtures.processSnapshotExpanded)
            }
        ] + fullDiskAccessScenes + homebrewScenes + taskFrameScenes
    }
}
#endif

// MARK: - Environment flag (present in release so views compile unconditionally)

private struct SnapshotRenderingKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True only inside the DEBUG snapshot renderer; swaps live AppKit materials for opaque fills.
    var isSnapshotRendering: Bool {
        get { self[SnapshotRenderingKey.self] }
        set { self[SnapshotRenderingKey.self] = newValue }
    }
}
