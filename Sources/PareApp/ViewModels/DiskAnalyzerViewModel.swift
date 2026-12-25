import Foundation
import AppKit
import Combine
import PareCore

/// Drives one Disk Analyzer level; its tray cleans only through `CleanupCoordinator`, never the disk directly.
@MainActor
final class DiskAnalyzerViewModel: ObservableObject {

    // MARK: - Published state

    @Published private(set) var rootURL: URL?
    @Published private(set) var currentURL: URL?
    @Published private(set) var crumbs: [DiskBreadcrumb.Crumb] = []
    @Published private(set) var level: DiskLevelLoader.Level?
    @Published private(set) var isLoading = false
    @Published private(set) var loadingProgress: DiskLevelLoader.Progress?
    @Published var errorMessage: String?

    @Published var search = ""
    @Published var kindFilter: DiskKind?
    @Published var sizeFloor: DiskSizeFloor = .any
    @Published var sortOrder = DiskSortDescriptor.sizeDescending
    @Published var selection: Set<DiskEntryID> = []

    /// Findings currently staged for cleanup, keyed by path so re-adding an
    /// already-covered entry never double-counts its bytes.
    @Published private(set) var reviewFindingsByPath: [String: ScanFinding] = [:] {
        didSet { if reviewFindingsByPath.isEmpty { leftOutOnlyCopyPaths = [] } }
    }
    /// Possible only copies inside folders the user added; the tray says they stay.
    @Published private(set) var leftOutOnlyCopyPaths: Set<String> = []
    /// Mid-scan findings are stale, and a cleanup would cancel the scan via `rescanAfterCleanup`.
    @Published private(set) var isSmartScanRunning = false
    /// Set only at `/` or the Data volume root: other volumes and unaccounted space, so totals reach used space.
    @Published private(set) var volumeAccounting: VolumeAccounting.Result?

    let coordinator: CleanupCoordinator

    private static let startupDisk = URL(fileURLWithPath: "/")

    private var breadcrumb: DiskBreadcrumb?
    /// Where `level` was measured; nil before the first one and after a clean, when its rows are outdated.
    private var measuredBreadcrumb: DiskBreadcrumb?
    private let findingsProvider: () -> [ScanFinding]
    private let levelLoader: DiskLevelLoader
    private let containerReader: @Sendable () async -> APFSContainerUsage?
    private var loadTask: Task<Void, Never>?
    private var loadGeneration = UUID()
    private var cancellables: Set<AnyCancellable> = []

    // MARK: - Init

    init(
        findingsProvider: @escaping () -> [ScanFinding],
        smartScanRunning: AnyPublisher<Bool, Never> = Just(false).eraseToAnyPublisher(),
        levelLoader: DiskLevelLoader = DiskLevelLoader(),
        coordinator: CleanupCoordinator = CleanupCoordinator(),
        containerReader: @escaping @Sendable () async -> APFSContainerUsage? = { await APFSContainerReader.startupContainer() }
    ) {
        self.findingsProvider = findingsProvider
        self.levelLoader = levelLoader
        self.containerReader = containerReader
        self.coordinator = coordinator
        smartScanRunning
            .removeDuplicates()
            .sink { [weak self] running in self?.isSmartScanRunning = running }
            .store(in: &cancellables)
        coordinator.addCompletionHandler { [weak self] in
            self?.handleCleanupCompleted()
        }
        // Forward so the view's single @ObservedObject re-renders on sheet/state changes.
        coordinator.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    // MARK: - Cleanup lifecycle (forwarded to `coordinator`)

    var cleanupState: CleanupCoordinator.CleanupState { coordinator.state }
    /// The tray's own clean and Undo; a Smart Scan clean shows on its task screen.
    var trayCleanupState: CleanupCoordinator.CleanupState {
        coordinator.owner == .diskReview ? coordinator.state : .idle
    }
    var canUndo: Bool { coordinator.canUndo }
    var undoReport: RestoreReport? { coordinator.undoReport }
    var cleanupIsBusy: Bool { coordinator.isCleaning || coordinator.isUndoing }
    var cleanupSkippedReasons: [String] { coordinator.lastResult?.skipped.map(\.reason) ?? [] }
    var cleanupSymlinkSkipExplanation: String? { coordinator.symlinkSkipExplanation }
    /// Reasons for skips the symlink explanation does not cover.
    var cleanupNonSymlinkSkipReasons: [String] {
        (coordinator.lastResult?.skipped ?? []).compactMap { item in
            if case .symbolicLinkBlocked = item.error { return nil }
            return item.reason
        }
    }
    var cleanupReclaim: ReclaimSummary? { coordinator.lastReclaim }
    var transactionSaveError: String? { coordinator.transactionSaveError }

    /// Drives the tray's confirmation sheet (`.sheet(item:)`); only ever `.diskReview`.
    var pendingCleanup: PendingCleanup? {
        get { coordinator.pending == .diskReview ? .diskReview : nil }
        set {
            if newValue == .diskReview {
                coordinator.pending = newValue
            } else if newValue == nil, pendingCleanup != nil {
                // Escape nils the binding before onDismiss, so this path must reset state too.
                coordinator.cancelPending()
            }
        }
    }

    func cancelPendingCleanup() {
        guard pendingCleanup != nil else { return }
        coordinator.cancelPending()
    }

    func dismissCleanupResult() {
        coordinator.dismissResult()
    }

    func undoLastCleanup() {
        coordinator.undoLastCleanup()
    }

    // MARK: - Derived

    var visibleEntries: [DiskEntry] {
        DiskTableQuery.apply(
            entries: level?.entries ?? [],
            search: search,
            kind: kindFilter,
            sizeFloor: sizeFloor,
            sortOrder: sortOrder
        )
    }

    /// Possible only copies first, so their warnings lead.
    var reviewTrayFindings: [ScanFinding] {
        let byPath = reviewFindingsByPath.values.sorted { $0.path < $1.path }
        return byPath.filter(\.mayBeOnlyCopy) + byPath.filter { !$0.mayBeOnlyCopy }
    }
    var reviewTrayLeftOutNote: String? {
        OnlyCopyText.leftOut(leftOutOnlyCopyPaths.filter { reviewFindingsByPath[$0] == nil }.count)
    }
    var reviewTrayCount: Int { reviewFindingsByPath.count }
    var reviewTrayTotalBytes: Int64 { reviewFindingsByPath.values.reduce(0) { $0 + $1.sizeBytes } }
    var reviewTrayReviewRiskCount: Int {
        reviewFindingsByPath.values.filter { $0.riskLevel == .review }.count
    }

    // MARK: - Navigation

    func chooseDirectory() {
        guard let url = FolderPicker.pick(message: "Choose a folder to analyze", prompt: "Analyze") else { return }
        open(root: url)
    }

    func openHomeFolder() {
        open(root: FileManager.default.homeDirectoryForCurrentUser)
    }

    func openStartupDisk() {
        open(root: Self.startupDisk)
    }

    /// What Finder calls the startup disk, e.g. "Macintosh HD".
    var startupDiskName: String { VolumeUsage.name(of: Self.startupDisk) }

    /// Path of the shown folder; the disk's own name instead of "/".
    var currentLocation: String? {
        currentURL.map { $0.path == Self.startupDisk.path ? startupDiskName : $0.path }
    }

    func open(root url: URL) {
        guard let crumb = DiskBreadcrumb(root: url, current: url) else { return }
        selection = []
        loadLevel(breadcrumb: crumb)
    }

    /// Drills into `entry` when it is a real directory inside the current level.
    func open(_ entry: DiskEntry) {
        guard entry.isDirectory,
              let breadcrumb, let next = breadcrumb.enter(entry.url) else { return }
        selection = []
        loadLevel(breadcrumb: next)
    }

    func goUp() {
        guard let breadcrumb, let previous = breadcrumb.up() else { return }
        selection = []
        loadLevel(breadcrumb: previous)
    }

    /// Jumps directly to a breadcrumb crumb (e.g. the user clicked an ancestor).
    func select(crumb: DiskBreadcrumb.Crumb) {
        guard let root = rootURL, let target = DiskBreadcrumb(root: root, current: crumb.url) else { return }
        selection = []
        loadLevel(breadcrumb: target)
    }

    func refresh() {
        guard let current = breadcrumb?.current else { return }
        selection = []
        Task {
            await levelLoader.invalidate(directoryAndAncestors: current)
            reloadCurrentLevel()
        }
    }

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.selectFile(url.path, inFileViewerRootedAtPath: "")
    }

    func formattedBytes(_ bytes: Int64) -> String {
        ScanReportPresenter.formatBytes(bytes)
    }

    // MARK: - Review tray

    /// Whether/why `entry` may be added to the review tray, without mutating state.
    func reviewResolution(for entry: DiskEntry) -> DiskReviewResolution {
        DiskReviewResolver.resolve(entryPath: entry.url.path, findings: findingsProvider())
    }

    /// Adds the findings covering `entry` to the tray, except possible only copies below it.
    @discardableResult
    func addToReview(_ entry: DiskEntry) -> DiskReviewResolution {
        let resolution = reviewResolution(for: entry)
        switch resolution {
        case .covered(let findings):
            merge(findings)
            leftOutOnlyCopyPaths.formUnion(
                DiskReviewResolver.onlyCopiesLeftOut(entryPath: entry.url.path, findings: findingsProvider()))
        case .insideFinding(let finding):
            merge([finding])
        case .holdsOnlyCopies, .notCandidate, .noScan:
            break
        }
        return resolution
    }

    func removeFromReview(path: String) {
        reviewFindingsByPath.removeValue(forKey: path)
    }

    func clearReview() {
        reviewFindingsByPath = [:]
    }

    /// Why Review & Clean is unavailable right now, or nil when it may run.
    var reviewCleanupBlockedReason: String? {
        isSmartScanRunning ? "Wait for Smart Scan to finish before cleaning." : nil
    }

    func requestReviewCleanup() {
        guard !reviewFindingsByPath.isEmpty, !cleanupIsBusy, !isSmartScanRunning else { return }
        let latestByPath = Dictionary(findingsProvider().map { ($0.path, $0) }, uniquingKeysWith: { _, latest in latest })
        reviewFindingsByPath = reviewFindingsByPath.compactMapValues { latestByPath[$0.path] }
        guard !reviewFindingsByPath.isEmpty else { return }
        coordinator.request(.diskReview)
    }

    /// Hands the coordinator exactly the tray's findings, and only for a tray request.
    func confirmReviewCleanup() {
        guard coordinator.pending == .diskReview else { return }
        guard !isSmartScanRunning else {
            coordinator.cancelPending()
            return
        }
        let latestByPath = Dictionary(findingsProvider().map { ($0.path, $0) }, uniquingKeysWith: { _, latest in latest })
        let warned = Set(reviewTrayFindings.filter(\.mayBeOnlyCopy).map(\.path))
        let latest = reviewTrayFindings.compactMap { latestByPath[$0.path] }.filter { $0.riskLevel != .advanced }
        // One that became a possible only copy since the sheet opened stays in the tray, now with its warning.
        let current = latest.filter { !$0.mayBeOnlyCopy || warned.contains($0.path) }
        reviewFindingsByPath = Dictionary(latest.map { ($0.path, $0) }, uniquingKeysWith: { _, latest in latest })
        guard !current.isEmpty else {
            coordinator.cancelPending()
            return
        }
        coordinator.confirm(.diskReview, findings: current)
    }

    #if DEBUG
    /// Snapshot renderer only: the measuring state, with no walk behind it.
    func applySnapshotMeasuring(_ url: URL, progress: DiskLevelLoader.Progress) {
        show(DiskBreadcrumb(root: url, current: url))
        isLoading = true
        loadingProgress = progress
    }
    #endif

    // MARK: - Private

    private func merge(_ findings: [ScanFinding]) {
        for finding in findings {
            if reviewFindingsByPath.keys.contains(where: { isAncestorOrSame($0, finding.path) }) {
                continue
            }
            reviewFindingsByPath = reviewFindingsByPath.filter { !isAncestorOrSame(finding.path, $0.key) }
            reviewFindingsByPath[finding.path] = finding
        }
    }

    private func isAncestorOrSame(_ ancestor: String, _ child: String) -> Bool {
        ScanPolicy.isCanonicallyEqualToOrDescendant(
            candidate: URL(fileURLWithPath: child),
            root: URL(fileURLWithPath: ancestor)
        )
    }

    private func updateVolumeAccounting(for url: URL, level: DiskLevelLoader.Level, generation: UUID) async {
        guard let root = VolumeAccounting.MeasuredRoot(path: url.path), let container = await containerReader(),
              !Task.isCancelled, generation == loadGeneration else { return }
        volumeAccounting = VolumeAccounting.reconcile(container: container, measuredBytes: level.totalBytes, root: root)
    }

    /// Stops measuring and goes back to the last measured folder, or to the start page.
    func cancelMeasuring() {
        guard isLoading else { return }
        loadTask?.cancel()
        loadGeneration = UUID()
        isLoading = false
        loadingProgress = nil
        show(measuredBreadcrumb)
        guard let measuredBreadcrumb, let level else {
            level = nil
            return
        }
        let generation = loadGeneration
        loadTask = Task { await updateVolumeAccounting(for: measuredBreadcrumb.current, level: level, generation: generation) }
    }

    private func show(_ breadcrumb: DiskBreadcrumb?) {
        self.breadcrumb = breadcrumb
        rootURL = breadcrumb?.root
        currentURL = breadcrumb?.current
        crumbs = (breadcrumb?.crumbs ?? []).map { crumb in
            guard crumb.url.path == Self.startupDisk.path else { return crumb }
            return DiskBreadcrumb.Crumb(id: crumb.id, url: crumb.url, name: startupDiskName)
        }
    }

    private func loadLevel(breadcrumb: DiskBreadcrumb) {
        loadGeneration = UUID()
        let generation = loadGeneration
        show(breadcrumb)
        isLoading = true
        loadingProgress = nil
        errorMessage = nil
        volumeAccounting = nil

        loadTask?.cancel()
        loadTask = Task { await measure(breadcrumb, generation: generation) }
    }

    private func measure(_ breadcrumb: DiskBreadcrumb, generation: UUID) async {
        do {
            let level = try await levelLoader.load(directory: breadcrumb.current) { progress in
                Task { @MainActor in self.showProgress(progress, generation: generation) }
            }
            guard !Task.isCancelled, generation == loadGeneration else { return }
            self.level = level
            measuredBreadcrumb = breadcrumb
            isLoading = false
            loadingProgress = nil
            await updateVolumeAccounting(for: breadcrumb.current, level: level, generation: generation)
        } catch is CancellationError {
            // Superseded by a newer navigation; drop silently.
        } catch {
            guard generation == loadGeneration else { return }
            isLoading = false
            loadingProgress = nil
            errorMessage = "Could not read \(breadcrumb.current.path): \(error.localizedDescription)"
        }
    }

    private func showProgress(_ progress: DiskLevelLoader.Progress, generation: UUID) {
        guard loadGeneration == generation else { return }
        loadingProgress = progress
    }

    /// Clears the tray and re-walks the current level so it reflects what cleanup just moved.
    private func handleCleanupCompleted() {
        selection = []
        measuredBreadcrumb = nil
        let succeededPaths = Set(coordinator.lastResult?.succeeded.map(\.originalPath) ?? [])
        reviewFindingsByPath = reviewFindingsByPath.filter { !succeededPaths.contains($0.key) }
        let latestPaths = Set(findingsProvider().map(\.path))
        reviewFindingsByPath = reviewFindingsByPath.filter { latestPaths.contains($0.key) }
        Task {
            await levelLoader.invalidateAll()
            reloadCurrentLevel()
        }
    }

    /// Re-reads the location after an `await`, since the user may have navigated meanwhile.
    private func reloadCurrentLevel() {
        guard let breadcrumb else { return }
        loadLevel(breadcrumb: breadcrumb)
    }
}
