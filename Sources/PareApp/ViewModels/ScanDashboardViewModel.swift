import Combine
import Foundation
import SwiftUI
import AppKit
import PareCore

@MainActor
final class ScanDashboardViewModel: ObservableObject {
    enum ScanState: Equatable {
        case idle
        case scanning
        case success
    }

    enum Screen: Equatable {
        case start
        case results
    }

    // MARK: - Published scan state

    @Published private(set) var state: ScanState = .idle
    /// The rows are from before the last clean or undo; only finished scan results clear it.
    @Published private(set) var areResultsOutdated = false
    @Published private(set) var totalReclaimableBytes: Int64 = 0
    /// The total is "at least" this much: some folder sizes stopped at their deadline.
    @Published private(set) var isTotalSizePartial = false
    /// "Grew since last scan: …" for the results summary; nil on the first scan or when nothing grew.
    @Published private(set) var growthChanges: [GrowthChange] = []
    @Published private(set) var scanWarnings: [String] = []
    /// What the last scan could not read, named for the warning or the Full Disk Access card.
    @Published private(set) var unreadablePlaces = UnreadablePlaces.none
    /// Cache activity by finding path, filled after results appear; hot rows the user has not clicked get unticked.
    @Published private(set) var cacheActivity: [String: CacheActivityLabel] = [:]
    /// Newest cache label per folder row, so rows can say when their cache was last written.
    @Published private(set) var activityByFolderId: [String: CacheActivityLabel] = [:]
    /// Folders whose every member has a known last write; empty until the labels land.
    private(set) var datedFolderIds: Set<String> = []
    /// True from results appearing until the labels land; clean actions wait so no hot row slips through.
    @Published private(set) var isLabelingCacheActivity = false
    /// Newest-edit label per project root, filled with the cache labels; active projects' rows start unticked.
    @Published private(set) var projectActivity: [String: ProjectActivityLabel] = [:]
    /// Finding paths held out because their project was edited recently or its activity is unknown.
    private(set) var heldProjectPaths: Set<String> = []
    /// The part of `heldProjectPaths` whose last edit nobody could find out.
    private(set) var uncheckedProjectPaths: Set<String> = []
    /// Paths of possible only copies (`ScanFinding.mayBeOnlyCopy`), held out from the moment results appear.
    private(set) var heldOnlyCopyPaths: Set<String> = []
    @Published private(set) var summaries: [SummaryItem] = []
    @Published private(set) var topFindings: [FindingItem] = []
    @Published private(set) var lastScanDate: Date?
    @Published private(set) var lastScanDuration: TimeInterval?
    /// When the scan behind the shown findings began.
    var lastScanStart: Date? { lastScanDate.map { $0.addingTimeInterval(-(lastScanDuration ?? 0)) } }
    @Published private(set) var revealFeedback: String?
    /// Selection domain: folder/path selection, cached totals, expansion state.
    @Published private(set) var selection = ScanSelectionModel()
    /// Pre-aggregated **lightweight** folder rows per category (built once per scan).
    @Published private(set) var categoryFolderRows: [ScanCategory: [CategoryFolderRow]] = [:]
    /// Tool/app groups under a category (e.g. Developer Package Caches → JetBrains, Package Managers).
    @Published private(set) var categoryToolGroups: [ScanCategory: [CategoryToolGroup]] = [:]
    /// Every reclaimable folder grouped by owner; feeds project activity, labels and chips, not the list.
    @Published private(set) var ownerSections: [OwnerSection] = []
    /// The Smart Scan list: rows grouped by what cleaning costs, narrowed by `ownerFilter`.
    @Published private(set) var cleanSections: [CleanSection] = []
    /// Project row titles two rows share; only those show their path.
    private(set) var sharedProjectTitles: Set<String> = []
    @Published private(set) var ownerChips: [OwnerChip] = []
    /// Which chips stand alone and which join `Other`; from the unfiltered rows, once per scan or exclusion.
    @Published private(set) var chipFolding = OwnerChipFolding.empty
    /// Chip id of the active owner filter; nil shows every owner. UI state only, reset per scan.
    @Published private(set) var ownerFilter: String?
    /// Scan progress for 3-step hero (1...3) and status line.
    @Published private(set) var scanStep: Int = 1
    @Published private(set) var scanStepTitle: String = ""
    @Published private(set) var scanRulesCompleted: Int = 0
    @Published private(set) var scanRulesTotal: Int = 0
    /// True between the last rule finishing and results being applied.
    @Published private(set) var isFinalizingScan = false
    /// After a successful scan with ~0 reclaimable bytes, coach the user on next steps.
    @Published private(set) var showEmptyScanCoaching: Bool = false
    /// Empty-scan card presentation when `showEmptyScanCoaching` is true.
    @Published private(set) var emptyScanCoachingStyle: EmptyScanCoachingStyle = .genuinelyEmpty

    /// Shared FDA state machine (also used by Settings).
    let permissions = PermissionCoachingModel()
    /// Cleanup lifecycle (engine calls and undo), shared with the Disk Analyzer.
    let cleanup: CleanupCoordinator
    /// Runs after cache or project labels changed what the list holds back; an open clean Review looks again.
    var onActivityLabelsApplied: () -> Void = {}
    /// Runs after excluded paths left the results, whoever excluded them.
    var onExclusionsApplied: ([String]) -> Void = { _ in }
    /// Told why "Exclude from Scans" was not saved; nothing left the list then.
    var onExclusionFailed: (String) -> Void = { _ in }

    /// Everything the scan found, held rows included; the hero line shows this.
    private(set) var foundCandidateStats = CandidateStats()

    /// "Needs your attention" of the shown results; rebuilt with every change of the findings.
    @Published private(set) var attention = AttentionContent.empty
    /// Asked once per scan for each `Open <name>` button.
    var isAppInstalled: (String) -> Bool = { DiagnosticActionPerformer.isInstalled(bundleID: $0) }

    /// Raw findings kept after scan so cleanup can reference them.
    private var latestFindings: [ScanFinding] = [] {
        didSet {
            reportOnlyHolders = ReportOnlyHolders(findings: latestFindings)
            refreshAttention()
        }
    }
    /// Folders the shown findings hold back; always of the same scan as they are, so a Review takes both at once.
    private(set) var reportOnlyHolders = ReportOnlyHolders.none
    /// Read-only view of the latest scan's findings, for other view models (e.g. Disk Analyzer).
    var latestFindingsSnapshot: [ScanFinding] { latestFindings }
    /// O(1) path → finding lookup (not published).
    private(set) var findingsByPath: [String: ScanFinding] = [:]
    /// Findings the engine would delete for good, indexed once per scan so view bodies never walk every finding.
    private(set) var permanentPaths: Set<String> = []
    /// Path expansion map: SwiftUI views must never read it.
    private(set) var pathsByFolderId: [String: [String]] = [:]
    /// Owners resolved at scan finish, replayed when an exclusion rebuilds the groups.
    private var ownerByFolderPath: [String: FolderOwner] = [:]
    /// Every clean-list row of the scan, unfiltered.
    private(set) var cleanRows: [CleanRow] = []
    /// Installed app bundle path per app owner key, for row and chip icons.
    private(set) var appIconPathByOwnerKey: [String: String] = [:]
    let exclusionStore: ExclusionStore
    /// Excluded after the running scan read the list, so its results still hold them.
    private var excludedDuringScan: [String] = []
    /// Precomputed at scan finish (background pass) — see `existingPaths`.
    private var revealablePaths: Set<String> = []
    private let scanCache = ScanMetadataCache()
    private var scanTask: Task<Void, Never>?
    private let growthStore: GrowthSnapshotStore
    private let cacheActivityLabeler: @Sendable ([ScanFinding]) async -> [String: CacheActivityLabel]
    private let projectActivityLabeler: @Sendable ([String]) async -> [String: ProjectActivityLabel]
    /// Bumped per scan so growth lines or labels computed for an older scan cannot land after a newer one started.
    private var scanGeneration = 0
    /// Goes up with every scan whose results are shown, so a screen can tell results newer than a clean.
    private(set) var resultsSerial = 0
    /// The shown results have no activity labels yet; a cancelled rescan must fetch them before a clean.
    private var needsActivityLabels = false
    private var cancellables: Set<AnyCancellable> = []

    init(
        cleanup: CleanupCoordinator = CleanupCoordinator(),
        growthStore: GrowthSnapshotStore = GrowthSnapshotStore(),
        cacheActivityLabeler: @escaping @Sendable ([ScanFinding]) async -> [String: CacheActivityLabel] = {
            CacheActivityLabeler.labels(for: $0)
        },
        projectActivityLabeler: @escaping @Sendable ([String]) async -> [String: ProjectActivityLabel] = {
            ProjectActivityLabeler.labels(
                forRoots: $0, homeDirectory: FileManager.default.homeDirectoryForCurrentUser
            )
        },
        exclusionStore: ExclusionStore = .shared
    ) {
        self.cleanup = cleanup
        self.growthStore = growthStore
        self.cacheActivityLabeler = cacheActivityLabeler
        self.projectActivityLabeler = projectActivityLabeler
        self.exclusionStore = exclusionStore
        // Child observable objects publish through the dashboard so existing
        // `@ObservedObject var viewModel` views keep re-rendering.
        permissions.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        cleanup.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        cleanup.addCompletionHandler { [weak self] in self?.rescanAfterCleanup() }
    }

    // MARK: - Derived state

    var isScanning: Bool {
        state == .scanning
    }

    var screen: Screen {
        // Rows from before a clean are never shown again: the start screen draws the rescan.
        if areResultsOutdated { return .start }
        switch state {
        case .idle: return .start
        case .scanning: return summaries.isEmpty ? .start : .results
        case .success: return .results
        }
    }

    static let finalizingProgressCap = 0.95
    static let finalizingTitle = "Preparing results…"

    /// Rule-count progress scaled to the finalize cap so the ring never steps back.
    var scanProgress: Double {
        guard scanRulesTotal > 0 else { return 0 }
        return Double(scanRulesCompleted) / Double(scanRulesTotal) * Self.finalizingProgressCap
    }

    // MARK: - Selection (forwarded to ScanSelectionModel)

    func isSelected(path: String) -> Bool {
        selection.isSelected(path: path)
    }

    func isSelectable(path: String) -> Bool {
        selection.isSelectable(path: path)
    }

    func riskLevel(for path: String) -> RiskLevel? {
        selection.riskLevel(for: path)
    }

    func toggleSelection(path: String) {
        selection.togglePath(path)
    }

    func toggleFolder(_ row: CategoryFolderRow) {
        selection.toggleFolder(row)
    }

    /// A partly held row's recent members, ticked only by the user from that row's menu.
    func toggleHeldMembers(forFolderId folderId: String) {
        selection.toggleHotMembers(inFolder: folderId)
    }

    func folderSelectionState(_ row: CategoryFolderRow) -> CategorySelectState {
        selection.folderSelectionState(row)
    }

    /// Toggles the group's SAFE folders only; review rows stay one click each.
    func toggleToolGroup(_ group: CategoryToolGroup) {
        guard group.isSelectable else { return }
        selection.toggleFolderIds(group.safeFolderIds)
    }

    /// Reads the safe rows only, so a hand-ticked review row never flips the group checkbox.
    func toolGroupSelectionState(_ group: CategoryToolGroup) -> CategorySelectState {
        selection.selectionState(of: group.safeFolderIds)
    }

    func selectAllSafe() {
        selection.selectAllSafe()
    }

    func clearSelection() {
        selection.clear()
    }

    func toggleCategory(_ category: ScanCategory, includeReview: Bool = false) {
        let folderIds: Set<String>
        if includeReview {
            folderIds = Set((categoryFolderRows[category] ?? []).filter(\.isSelectable).map(\.id))
        } else {
            folderIds = selection.safeFolderIds(in: category)
        }
        selection.toggleFolderIds(folderIds)
    }

    func categorySelectionState(_ category: ScanCategory) -> CategorySelectState {
        selection.selectionState(of: selection.safeFolderIds(in: category))
    }

    // MARK: - Browser expansion

    func isCategoryExpanded(_ category: ScanCategory) -> Bool {
        selection.expandedCategories.contains(category.rawValue)
    }

    func toggleCategoryExpanded(_ category: ScanCategory) {
        if !selection.expandedCategories.insert(category.rawValue).inserted {
            selection.expandedCategories.remove(category.rawValue)
        }
    }

    func isToolGroupExpanded(_ group: CategoryToolGroup) -> Bool {
        selection.expandedToolGroups.contains(group.id)
    }

    func toggleToolGroupExpanded(_ group: CategoryToolGroup) {
        toggleExpandedGroup(group.id)
    }

    func toggleExpandedGroup(_ id: String) {
        if !selection.expandedToolGroups.insert(id).inserted {
            selection.expandedToolGroups.remove(id)
        }
    }

    // MARK: - Clean list (state changes; copy and readers live in +CleanList)

    /// Swaps in a scan's rows and folds the chips again; a filter whose owner folded moves to Other, a gone one to All.
    func applyCleanRows(_ rows: [CleanRow]) {
        cleanRows = rows
        ownerChips = Self.makeChips(from: rows)
        chipFolding = Self.folding(of: ownerChips)
        ownerFilter = resolvedOwnerFilter(ownerFilter)
        rebuildCleanSections()
    }

    /// Narrows the list to one chip's rows; selection is untouched.
    func setOwnerFilter(_ chipId: String?) {
        let valid = resolvedOwnerFilter(chipId)
        guard valid != ownerFilter else { return }
        ownerFilter = valid
        rebuildCleanSections()
    }

    /// Draws the next rows of one list; no tick changes.
    func showMoreRows(of list: CleanRowList) {
        let step = CleanListing.defaultMaxRowsShown
        selection.shownRowCounts[list] = (selection.shownRowCounts[list] ?? step) + step
        rebuildCleanSections()
    }

    private func rebuildCleanSections() {
        let visible = ownerFilter.map { id in cleanRows.filter { isRow($0, shownUnder: id) } }
        sharedProjectTitles = Self.sharedProjectTitles(of: cleanRows)
        cleanSections = CleanListing.sections(rows: visible ?? cleanRows, shownCounts: selection.shownRowCounts)
    }

    /// Section tick: `+SectionTick` chooses the ids; held rows stay with their own checkbox.
    func toggleGroup(_ tick: SectionTick, allFolderIds: Set<String>) {
        selection.toggleGroup(bulkFolderIds: tick.folderIds, allFolderIds: allFolderIds)
    }

    /// Pick tick: `+ReviewPicks` chooses the ids; held members stay out and nothing counts as clicked.
    func setPickFolders(_ folderIds: Set<String>, ticked: Bool) {
        if ticked {
            selection.addFolders(folderIds)
        } else {
            selection.removeFolders(folderIds)
        }
    }

    private func refreshAttention() {
        let next = AttentionContent.make(from: latestFindings, isInstalled: isAppInstalled)
        if next != attention { attention = next }
    }

    func toggleCleanExpanded(_ group: CleanCategory) {
        let id = Self.expansionId(group)
        if !selection.flippedCleanCategories.insert(id).inserted {
            selection.flippedCleanCategories.remove(id)
        }
    }

    /// Collapse all expanded browser sections (before Clear/All Safe re-diffs huge views).
    func collapseBrowserSections() {
        selection.expandedCategories.removeAll()
        selection.expandedToolGroups.removeAll()
    }

    /// Expand folder ids → findings only when cleaning (not during scroll/UI).
    func selectedFindingsForClean() -> [ScanFinding] {
        selection.selectedFindingPaths(pathsByFolderId: pathsByFolderId)
            .compactMap { findingsByPath[$0] }
            .filter { $0.riskLevel != .advanced }
    }

    // MARK: - Scan lifecycle

    /// Back to the previous results when they still hold; after a clean they do not, so nothing in them can be cleaned.
    func cancelScan() {
        scanGeneration += 1
        scanTask?.cancel()
        scanTask = nil
        isLabelingCacheActivity = false
        state = lastScanDate == nil || areResultsOutdated ? .idle : .success
        scanRulesCompleted = 0
        scanRulesTotal = 0
        scanStepTitle = ""
        scanStep = 1
        isFinalizingScan = false
        showEmptyScanCoaching = false
        emptyScanCoachingStyle = .genuinelyEmpty
        refreshPermissionCoaching()
        if state == .success, needsActivityLabels { relabelKeptResults() }
    }

    /// The rescan dropped the labels on their way to these results; cleaning waits for new ones.
    private func relabelKeptResults() {
        isLabelingCacheActivity = true
        let generation = scanGeneration
        scanTask = Task { await publishActivityLabels(generation: generation) }
    }

    /// Re-probe Full Disk Access and update coaching banners.
    /// Safe to call from any Smart Scan surface (hero or results) on activation/appear.
    func refreshPermissionCoaching() {
        permissions.refresh()
        updateEmptyScanCoaching()
    }

    var showFullDiskAccessBanner: Bool { permissions.showBanner }

    func dismissFullDiskAccessBanner() {
        permissions.dismissBanner()
        // Empty-scan coaching may still apply once the primary banner is dismissed.
        updateEmptyScanCoaching()
    }

    /// Derive empty-scan coaching from live FDA status vs. the status at last scan finish.
    private func updateEmptyScanCoaching() {
        guard state == .success, totalReclaimableBytes == 0 else {
            showEmptyScanCoaching = false
            emptyScanCoachingStyle = .genuinelyEmpty
            return
        }

        // Primary FDA banner takes precedence while still visible.
        if permissions.showBanner {
            showEmptyScanCoaching = false
            return
        }

        showEmptyScanCoaching = true
        emptyScanCoachingStyle = permissions.emptyScanStyle()
    }

    /// A scan in flight (e.g. during a Disk Analyzer clean) may still list what was just trashed.
    private func rescanAfterCleanup() {
        areResultsOutdated = true
        if isScanning { cancelScan() }
        runScan()
    }

    func runScan(forceRescan: Bool = false) {
        guard !isScanning else { return }

        let generation = beginScan()
        let startedAt = Date()
        let cache = scanCache

        scanTask = Task(priority: .userInitiated) {
            if forceRescan {
                await ProjectRootDiscovery.shared.markStale()
            }
            let installedApps = SmartScanFeatures.ownerView ? Self.startInstalledAppsLoad() : nil
            defer { if Task.isCancelled { installedApps?.cancel() } }
            let rules = RuleCatalog.all
            let exclusionList = try? exclusionStore.load()
            let runner = ScanRunner(exclusionList: exclusionList, cache: cache, regrowth: RegrowthDetector())
            let totalRules = rules.count
            await MainActor.run { self.scanRulesTotal = totalRules }

            let report = await runner.run(rules: rules, forceRescan: forceRescan) { completed, total, title in
                Task { @MainActor in
                    self.applyRuleProgress(completed: completed, total: total, title: title)
                }
            }

            // If the task was cancelled, don't update UI with partial results.
            guard !Task.isCancelled else { return }

            // Detached: a plain `Task` here inherits the main actor, and aggregating many findings would freeze the app.
            let finishedAt = Date()
            beginFinalizingScan()
            let owners = await Self.gatherOwnerInputs(installedApps)
            let router = cleanup.router
            let prepared = await Task.detached(priority: .userInitiated) {
                Self.prepareScanResults(from: report, owners: owners, router: router)
            }.value

            guard !Task.isCancelled else { return }

            applyPreparedScanResults(prepared, startedAt: startedAt, finishedAt: finishedAt)

            await publishPostScanDetails(report: report, generation: generation)
        }
    }

    /// Clears the last scan's progress and coaching; returns the new scan's generation.
    private func beginScan() -> Int {
        scanGeneration += 1
        isLabelingCacheActivity = false
        excludedDuringScan = []
        state = .scanning
        showEmptyScanCoaching = false
        emptyScanCoachingStyle = .genuinelyEmpty
        scanStep = 1
        scanStepTitle = "Scanning system & app caches…"
        scanRulesCompleted = 0
        scanRulesTotal = 0
        isFinalizingScan = false
        return scanGeneration
    }

    /// Growth recording and cache and project labeling run side by side; each lands only while its scan is current.
    /// The clean hold lasts until both label sets are applied.
    func publishPostScanDetails(report: ScanReport, generation: Int) async {
        cacheActivity = [:]
        projectActivity = [:]
        isLabelingCacheActivity = true
        needsActivityLabels = true
        let store = growthStore
        let growthJob = Task.detached(priority: .utility) { Self.recordGrowth(report: report, store: store) }
        await publishActivityLabels(generation: generation)
        let growth = await growthJob.value
        if generation == scanGeneration, !Task.isCancelled { growthChanges = growth }
    }

    private func publishActivityLabels(generation: Int) async {
        // Every row is checked, not only the largest, so no hot row stays ticked for bulk cleans.
        let rows = latestFindings
        let labeler = cacheActivityLabeler
        let activityJob = Task.detached(priority: .utility) { await labeler(rows) }
        let projectLabeler = projectActivityLabeler
        let roots = projectRootsForActivity()
        let projectJob = Task.detached(priority: .utility) { await projectLabeler(roots) }

        let activity = await activityJob.value
        let projects = await projectJob.value
        if !Task.isCancelled {
            applyProjectActivity(projects, generation: generation)
            applyCacheActivity(activity, generation: generation)
        }
        if generation == scanGeneration { isLabelingCacheActivity = false }
    }

    /// Labels from an older scan are dropped so they cannot change a newer scan's selection.
    func applyCacheActivity(_ labels: [String: CacheActivityLabel], generation: Int) {
        guard generation == scanGeneration else { return }
        isLabelingCacheActivity = false
        needsActivityLabels = false
        cacheActivity = labels
        rebuildFolderActivity()
        selection.applyHotPaths(Set(labels.filter { $0.value.activity == .hot }.keys))
        onActivityLabelsApplied()
    }

    /// Not a label that arrives later: nothing may clean such a row before the user ticks it.
    private func holdOnlyCopies() {
        heldOnlyCopyPaths = Set(latestFindings.filter { $0.riskLevel != .advanced && $0.mayBeOnlyCopy }.map(\.path))
        guard !heldOnlyCopyPaths.isEmpty else { return }
        selection.applyHotPaths(heldOnlyCopyPaths)
    }

    /// Unticks artifact rows of projects edited recently; a project with no label counts as active.
    func applyProjectActivity(_ labels: [String: ProjectActivityLabel], generation: Int, now: Date = Date()) {
        guard generation == scanGeneration else { return }
        projectActivity = labels
        var held: Set<String> = []
        var unchecked: Set<String> = []
        for group in ownerSections.flatMap(\.groups) where group.owner.kind == .project {
            let label = group.owner.projectRoot.flatMap { labels[$0] }
            guard label?.isActive(now: now) ?? true else { continue }
            for id in group.folderIds {
                let paths = (pathsByFolderId[id] ?? []).filter { selection.isSelectable(path: $0) }
                held.formUnion(paths)
                if label?.newestEditDate == nil { unchecked.formUnion(paths) }
            }
        }
        heldProjectPaths = held
        uncheckedProjectPaths = unchecked
        selection.applyHotPaths(held)
        onActivityLabelsApplied()
    }

    var currentScanGeneration: Int { scanGeneration }

    private func rebuildFolderActivity() {
        datedFolderIds = Set(pathsByFolderId.filter { _, paths in
            !paths.isEmpty && paths.allSatisfy { cacheActivity[$0]?.newestEntryDate != nil }
        }.keys)
        guard !cacheActivity.isEmpty else {
            activityByFolderId = [:]
            return
        }
        activityByFolderId = pathsByFolderId.compactMapValues { paths in
            Self.newestLabel(paths.compactMap { cacheActivity[$0] })
        }
    }

    /// Rule callbacks hop to the main actor unstructured, so one can land after finalize began; drop it.
    func applyRuleProgress(completed: Int, total: Int, title: String) {
        guard isScanning, !isFinalizingScan else { return }
        scanRulesCompleted = completed
        scanRulesTotal = total
        scanStepTitle = title
        let fraction = Double(completed) / Double(max(total, 1))
        if fraction < 0.34 {
            scanStep = 1
        } else if fraction < 0.67 {
            scanStep = 2
        } else {
            scanStep = 3
        }
    }

    func beginFinalizingScan() {
        guard isScanning else { return }
        isFinalizingScan = true
        scanStepTitle = Self.finalizingTitle
    }

    private func applyPreparedScanResults(
        _ prepared: PreparedScanResults,
        startedAt: Date,
        finishedAt: Date
    ) {
        scanTask = nil
        resultsSerial += 1
        areResultsOutdated = false
        isLabelingCacheActivity = false
        needsActivityLabels = false
        growthChanges = []
        latestFindings = prepared.findings
        findingsByPath = prepared.findingsByPath
        permanentPaths = prepared.permanentPaths
        pathsByFolderId = prepared.aggregate.pathsByFolderId
        revealablePaths = prepared.revealablePaths
        categoryFolderRows = prepared.aggregate.rowsByCategory
        categoryToolGroups = prepared.aggregate.toolGroupsByCategory
        ownerSections = prepared.ownerSections
        ownerByFolderPath = prepared.ownerByFolderPath
        appIconPathByOwnerKey = prepared.appIconPathByOwnerKey
        ownerFilter = nil
        selection.shownRowCounts = [:]
        applyCleanRows(prepared.cleanRows)
        projectActivity = [:]
        heldProjectPaths = []
        uncheckedProjectPaths = []
        activityByFolderId = [:]
        datedFolderIds = []
        totalReclaimableBytes = prepared.totalReclaimableBytes
        isTotalSizePartial = prepared.isTotalSizePartial
        scanWarnings = prepared.scanWarnings
        unreadablePlaces = prepared.unreadablePlaces
        summaries = prepared.summaries
        topFindings = prepared.sortedTopFindings
        foundCandidateStats = prepared.candidateStats
        // Default: all SAFE *folders* (dozens of ids) — never 25k file paths.
        selection.updateContext(
            aggregate: prepared.aggregate,
            findingsByPath: prepared.findingsByPath,
            permanentPaths: prepared.permanentPaths,
            resetToSafeSelection: true
        )
        dropRows(excluded: excludedDuringScan)
        holdOnlyCopies()
        lastScanDate = finishedAt
        lastScanDuration = finishedAt.timeIntervalSince(startedAt)
        revealFeedback = nil
        scanStep = 3
        scanStepTitle = "Scan complete"
        isFinalizingScan = false
        state = .success
        // Snapshot FDA at scan finish so later grants can show "rescan needed"
        // instead of a misleading clean-disk empty state.
        permissions.snapshotStatusAfterScan()
        refreshPermissionCoaching()
    }

    func revealInFinder(path: String) {
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: path) else {
            revealFeedback = "File no longer exists: \(path)"
            return
        }

        NSWorkspace.shared.activateFileViewerSelecting([url])
        revealFeedback = nil
    }

    /// Answers from the scan-time snapshot: row bodies call this, so it must never touch the disk.
    func canReveal(path: String) -> Bool {
        revealablePaths.contains(path)
    }

    // MARK: - Exclusion

    /// For paths already saved to the exclusion list, wherever they were added.
    func applyExclusions(of paths: [String]) {
        if isScanning { excludedDuringScan += paths }
        dropRows(excluded: paths)
        onExclusionsApplied(paths)
    }

    private func dropRows(excluded paths: [String]) {
        guard !paths.isEmpty else { return }
        // Captured before removal, so the totals can be adjusted.
        let excluded = Self.findings(latestFindings, heldBy: paths)
        let excludedPaths = Set(excluded.map(\.path))
        guard !excludedPaths.isEmpty else { return }
        latestFindings.removeAll { excludedPaths.contains($0.path) }
        isTotalSizePartial = ScanReport.hasPartialSizes(in: latestFindings)
        for removed in excludedPaths { findingsByPath.removeValue(forKey: removed) }
        permanentPaths = permanentPaths.subtracting(excludedPaths)
        topFindings.removeAll { excludedPaths.contains($0.path) }
        // Rebuild private maps + lightweight rows (not on scroll hot path).
        let resolver = SmartScanFeatures.ownerView ? CachedOwnerResolver(owners: ownerByFolderPath) : nil
        let owned = Self.ownerResults(
            aggregate: FolderRollup.buildAggregate(from: latestFindings), findings: latestFindings, resolver: resolver,
            home: cleanup.router.homeDirectory
        )
        let aggregate = owned.aggregate
        pathsByFolderId = aggregate.pathsByFolderId
        categoryFolderRows = aggregate.rowsByCategory
        categoryToolGroups = aggregate.toolGroupsByCategory
        ownerSections = owned.sections
        applyCleanRows(owned.cleanRows)
        // `.advanced` findings were never counted as reclaimable, so they don't reduce totals.
        let reclaimed = excluded.filter { $0.riskLevel != .advanced }
        totalReclaimableBytes = max(0, totalReclaimableBytes - reclaimed.reduce(0) { $0 + $1.sizeBytes })
        summaries = Self.summaries(
            summaries, removing: excluded, remaining: latestFindings, folderRows: categoryFolderRows
        )
        for removed in excludedPaths { selection.removePath(removed) }
        selection.updateContext(
            aggregate: aggregate,
            findingsByPath: findingsByPath,
            permanentPaths: permanentPaths,
            resetToSafeSelection: false
        )
        rebuildFolderActivity()
        foundCandidateStats = CandidateStats.compute(from: latestFindings)
    }
}

#if DEBUG
// MARK: - Snapshot fixtures (DEBUG only)

extension ScanDashboardViewModel {
    /// Loads a canned report through the real results pipeline so snapshots show production layout.
    func applySnapshotResults(
        _ report: ScanReport,
        cacheActivity: [String: CacheActivityLabel] = [:],
        projectActivity: [String: ProjectActivityLabel] = [:],
        duration: TimeInterval = 14.2,
        owners: OwnerInputs = OwnerInputs(),
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) {
        let prepared = Self.prepareScanResults(
            from: report, owners: SmartScanFeatures.ownerView ? owners : nil, router: cleanup.router, home: home
        )
        let finishedAt = Date()
        applyPreparedScanResults(prepared, startedAt: finishedAt.addingTimeInterval(-duration), finishedAt: finishedAt)
        if !projectActivity.isEmpty { applyProjectActivity(projectActivity, generation: scanGeneration) }
        if !cacheActivity.isEmpty { applyCacheActivity(cacheActivity, generation: scanGeneration) }
    }

    /// What the last scan would have said grew; nothing is read or saved.
    func applySnapshotGrowth(_ changes: [GrowthChange]) {
        growthChanges = changes
    }

    /// Holds results in the window between the scan finishing and its labels landing.
    func applySnapshotLabelingCacheActivity() {
        isLabelingCacheActivity = true
        needsActivityLabels = true
    }

    /// Marks the results as older than the last clean, as its completion does before the rescan starts.
    func applySnapshotCleaned() {
        areResultsOutdated = true
    }

    /// Freezes the hero in its finalize state (all rules done, results being prepared).
    func applySnapshotFinalizing(total: Int) {
        applySnapshotScanning(step: 3, completed: total, total: total, title: "")
        beginFinalizingScan()
    }

    /// Freezes the hero in its scanning state without starting a real scan.
    func applySnapshotScanning(step: Int, completed: Int, total: Int, title: String) {
        state = .scanning
        scanStep = step
        scanRulesCompleted = completed
        scanRulesTotal = total
        scanStepTitle = title
    }
}
#endif
