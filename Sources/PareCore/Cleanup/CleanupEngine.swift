import Foundation

// MARK: - CleanupResult

/// Summary of a completed cleanup run.
public struct CleanupResult: Sendable {
    /// Items moved to the Trash or, per `CleanupItem.route`, deleted permanently (or dry-run candidates).
    public let succeeded: [CleanupItem]
    /// Items that were skipped because of a safety check failure, with typed reasons.
    public let skipped: [CleanupSkippedItem]
    /// The persisted transaction record (nil for dry-run that explicitly opts out of persistence).
    public let transaction: CleanupTransaction?
    /// Non-nil when the undo transaction could not be (fully) persisted to disk.
    /// Files may already have been moved to Trash — surfaced here instead of throwing.
    public let transactionSaveError: String?
    /// True when the open-file check could not run for this batch: only running apps' caches, cached
    /// databases, partial downloads and project dependency folders were held back.
    public let inUseCheckUnavailable: Bool

    public static let inUseCheckUnavailableNote =
        "Couldn't check open files, so app caches, databases, downloads and dependency folders were held back."

    init(
        succeeded: [CleanupItem],
        skipped: [CleanupSkippedItem],
        transaction: CleanupTransaction?,
        transactionSaveError: String? = nil,
        inUseCheckUnavailable: Bool = false
    ) {
        self.succeeded = succeeded
        self.skipped = skipped
        self.transaction = transaction
        self.transactionSaveError = transactionSaveError
        self.inUseCheckUnavailable = inUseCheckUnavailable
    }

    public var totalBytesFreed: Int64 {
        succeeded.reduce(0) { $0 + $1.sizeBytes }
    }
}

// MARK: - CleanupEngine

/// Moves selected `ScanFinding` items to the Trash, records a `CleanupTransaction`,
/// and supports dry-run mode and undo/restore. With `deletesCachesPermanently`, items that
/// `ScanPolicy.deletionRoute` routes `.permanent` are removed for good instead.
///
/// Safety rules applied to every finding before deletion:
/// 1. Docker VM disk paths (`Docker.raw` / `…/data/vms/…`) are always blocked — never Trash them;
///    they hold images, containers, **and volumes**. Reclaim only via Docker CLI without `--volumes`.
/// 2. `ADVANCED`-risk findings are always blocked — they require app-native prune flows.
/// 3. The path must pass `ScanPolicy.isLowImpactPath` OR persona markers, or be an Xcode folder by place —
///    whichever gate the matching rule used originally.  We re-verify here as a belt-and-suspenders check.
/// 4. The file must exist on disk.
/// 5. The minimum age threshold from `ScanPolicy.defaultMinimumAgeSeconds` must still be satisfied.
public actor CleanupEngine {
    private let store: CleanupTransactionStore
    /// Supplies the registered project scan roots (Spotlight-discovered + manual) used by
    /// the fail-closed project-artifact re-verification gate. Injectable for tests.
    private let projectRootsProvider: @Sendable () async -> [String]
    /// Supplies the user's exclusion list at cleanup time (scan-time filtering alone is
    /// not enough — exclusions added after a scan must still block cleanup). Nil = unreadable, which stops the run.
    private let exclusionsProvider: @Sendable () -> ExclusionList?
    /// Injectable clock for age re-checks — tests shift this instead of
    /// back-dating real files. Defaults to the wall clock.
    private let now: @Sendable () -> Date
    /// Moves one item to the Trash and returns where it landed; injectable so tests never touch the real Trash.
    private let trashItem: @Sendable (URL) throws -> URL?
    /// The only code path that removes anything for good.
    private let permanentDeletion: PermanentCacheDeletion
    /// Home folder the permanent-delete allow-list is anchored to; injectable for tests.
    private let homeDirectory: URL
    /// Folders whose `.app` entries pass only `ScanPolicy.oldAppCopyRefusal`; injectable so tests never see real apps.
    private let applicationDirectories: [URL]
    /// Proof that a newer app copy runs here, and the commands that may use an old version; injectable for tests.
    private let newerCopyCheck: NewerAppCopyCheck
    private let commandLinks: CommandLinkSources
    /// Re-checks git ignore evidence for `build`/`dist`/`target` at cleanup time.
    private let gitInspector: any GitArtifactInspecting
    /// Custom Go cache locations (`go env`) that are never cleaned, alongside the default spellings.
    private let goCacheLocations: GoCacheLocations
    /// Open-file snapshot and running apps for the in-use gate; injectable so tests never run lsof.
    private let openFiles: any OpenFileSnapshotProviding
    private let runningApps: any RunningAppsProviding
    /// Measures volume free space around real runs so the UI can show what the disk actually gained.
    private let freeSpace: any VolumeFreeSpaceProviding
    /// Running executables: one list per run for the old-version gates, a fresh one per DerivedData item.
    private let runningExecutables: any RunningExecutablesProviding
    /// Codex staging folders are only cleanable while Codex and ChatGPT are not running. Injectable.
    private let isCodexRunning: @Sendable () async -> Bool
    /// The active pnpm store (`…/store/v<N>`), re-resolved at cleanup; nil fails closed. Injectable.
    private let pnpmActiveStore: @Sendable () async -> URL?

    /// Persist the undo record every N successful trash moves so a crash mid-cleanup
    /// loses at most this many items from the record.
    private static let incrementalSaveInterval = 20
    /// Files deleted for good per record write; each group is on record before its first file goes.
    private static let permanentFileGroupSize = 20

    public init(
        store: CleanupTransactionStore = .shared,
        projectRootsProvider: (@Sendable () async -> [String])? = nil,
        exclusionsProvider: (@Sendable () -> ExclusionList?)? = nil,
        now: @escaping @Sendable () -> Date = { Date() },
        trashItem: (@Sendable (URL) throws -> URL?)? = nil,
        gitInspector: any GitArtifactInspecting = SystemGitArtifactInspector(),
        goCacheLocations: GoCacheLocations = .shared,
        openFiles: any OpenFileSnapshotProviding = LsofOpenFileSnapshotProvider(),
        runningApps: any RunningAppsProviding = WorkspaceRunningAppsProvider(),
        freeSpace: any VolumeFreeSpaceProviding = SystemVolumeFreeSpace(),
        runningExecutables: any RunningExecutablesProviding = LibprocRunningExecutablesProvider(),
        isCodexRunning: (@Sendable () async -> Bool)? = nil,
        pnpmActiveStore: (@Sendable () async -> URL?)? = nil,
        permanentDeletion: PermanentCacheDeletion = PermanentCacheDeletion(),
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        applicationDirectories: [URL]? = nil,
        newerCopyCheck: NewerAppCopyCheck = .system,
        commandLinks: CommandLinkSources? = nil
    ) {
        self.store = store
        self.projectRootsProvider = projectRootsProvider ?? {
            let discovered = await ProjectRootDiscovery.shared.confirmedRoots().map(\.path)
            return discovered + ProjectScanPathStore.shared.paths
        }
        self.exclusionsProvider = exclusionsProvider ?? { try? ExclusionStore.shared.load() }
        self.now = now
        self.trashItem = trashItem ?? Self.moveToSystemTrash
        self.permanentDeletion = permanentDeletion
        self.homeDirectory = homeDirectory
        let environment = ScanEnvironment(homeDirectory: homeDirectory)
        self.applicationDirectories = applicationDirectories ?? environment.applicationDirectories
        self.newerCopyCheck = newerCopyCheck
        self.commandLinks = commandLinks ?? environment.commandLinkSources
        self.pnpmActiveStore = pnpmActiveStore ?? {
            await PnpmStoreLocator.activeStore(home: FileManager.default.homeDirectoryForCurrentUser)
        }
        self.isCodexRunning = isCodexRunning ?? CodexActivity.system
        self.runningExecutables = runningExecutables
        self.gitInspector = gitInspector
        self.goCacheLocations = goCacheLocations
        self.openFiles = openFiles
        self.runningApps = runningApps
        self.freeSpace = freeSpace
    }

    /// Both readings in one metric (Finder's "important usage" when both have it), so the delta is meaningful.
    static func comparableFreeBytes(
        before: VolumeFreeSpace?,
        after: VolumeFreeSpace?
    ) -> (before: Int64?, after: Int64?) {
        if let first = before?.importantUsageBytes {
            return (first, after?.importantUsageBytes)
        }
        return (before?.availableBytes, after?.availableBytes)
    }

    /// The finding's parent (or nearest existing ancestor), which still exists after the item is trashed.
    private static func nearestExistingDirectory(of path: String) -> URL {
        var url = URL(fileURLWithPath: path).deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: url.path), url.path != "/" {
            url = url.deletingLastPathComponent()
        }
        return url
    }

    /// The first finding's directory, or nil when the batch spans volumes: one before/after reading can't measure that.
    private func measurementVolume(for findings: [ScanFinding]) -> URL? {
        guard let first = findings.first else { return nil }
        var identifierByParent: [String: String?] = [:]
        var identifiers = Set<String>()
        for finding in findings {
            let parent = (finding.path as NSString).deletingLastPathComponent
            let identifier: String?
            if let cached = identifierByParent[parent] {
                identifier = cached
            } else {
                identifier = freeSpace.volumeIdentifier(for: Self.nearestExistingDirectory(of: finding.path))
                identifierByParent[parent] = identifier
            }
            if let identifier { identifiers.insert(identifier) }
            if identifiers.count > 1 { return nil }
        }
        return Self.nearestExistingDirectory(of: first.path)
    }

    private static let moveToSystemTrash: @Sendable (URL) throws -> URL? = { url in
        var trashURL: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &trashURL)
        return trashURL as URL?
    }

    // MARK: - Quick Clean (safe-risk only)

    /// Moves all `.safe`-risk findings to Trash. Skips `.review` and `.advanced` findings.
    /// Returns a `CleanupResult` and persists a `CleanupTransaction`.
    /// `deletesCachesPermanently`: see `clean(findings:profileName:dryRun:deletesCachesPermanently:)`.
    public func quickClean(
        findings: [ScanFinding],
        profileName: String,
        dryRun: Bool = false,
        deletesCachesPermanently: Bool = false
    ) async throws -> CleanupResult {
        let safeFindings = findings.filter { $0.riskLevel == .safe }
        return try await clean(
            findings: safeFindings, reportOnlyHolders: Self.reportOnlyHolderKeys(findings), profileName: profileName,
            dryRun: dryRun, deletesCachesPermanently: deletesCachesPermanently
        )
    }

    // MARK: - Deep Clean (safe + review-risk)

    /// Moves both `.safe` and `.review`-risk findings to Trash, except possible only copies: those need their own tick,
    /// so only `clean` takes them.
    /// `.advanced` findings are still always blocked.
    ///
    /// Callers **must** present an explicit user-facing warning before invoking this method
    /// — the `confirmed` parameter acts as an API-level assertion that the warning was shown.
    public func deepClean(
        findings: [ScanFinding],
        profileName: String,
        dryRun: Bool = false,
        confirmed: Bool,
        deletesCachesPermanently: Bool = false
    ) async throws -> CleanupResult {
        guard confirmed else {
            return CleanupResult(succeeded: [], skipped: [], transaction: nil)
        }
        let candidates = findings.filter { ($0.riskLevel == .safe || $0.riskLevel == .review) && !$0.mayBeOnlyCopy }
        return try await clean(
            findings: candidates, reportOnlyHolders: Self.reportOnlyHolderKeys(findings), profileName: profileName,
            dryRun: dryRun, deletesCachesPermanently: deletesCachesPermanently
        )
    }

    // MARK: - Full Clean

    /// Moves the given findings to Trash after applying all safety guards.
    /// - Parameters:
    ///   - findings: The findings to clean. `ADVANCED`-risk items are always skipped.
    ///   - profileName: Name of the scan profile (recorded in the transaction log).
    ///   - dryRun: When `true`, no files are moved and nothing is persisted.
    ///   - deletesCachesPermanently: When `true`, items routed `.permanent` are deleted with no undo;
    ///     callers must have told the user so.
    public func clean(
        findings: [ScanFinding],
        profileName: String,
        dryRun: Bool = false,
        deletesCachesPermanently: Bool = false
    ) async throws -> CleanupResult {
        try await clean(
            findings: findings, reportOnlyHolders: Self.reportOnlyHolderKeys(findings), profileName: profileName,
            dryRun: dryRun, deletesCachesPermanently: deletesCachesPermanently
        )
    }

    /// Canonical path keys of every `.advanced` finding and each of its ancestors, for one set lookup per item.
    static func reportOnlyHolderKeys(_ findings: [ScanFinding]) -> Set<String> {
        var keys = Set<String>()
        for finding in findings where finding.riskLevel == .advanced {
            var url = ScanPolicy.canonicalPathURL(URL(fileURLWithPath: finding.path))
            // A key already present means its ancestors are too.
            while url.path != "/", keys.insert(url.path.lowercased()).inserted {
                url = url.deletingLastPathComponent()
            }
        }
        return keys
    }

    /// A folder whose key is in `reportOnlyHolders` holds a `.advanced` finding of the same scan and is never trashed.
    private func clean(
        findings: [ScanFinding],
        reportOnlyHolders: Set<String>,
        profileName: String,
        dryRun: Bool,
        deletesCachesPermanently: Bool
    ) async throws -> CleanupResult {
        var succeeded: [CleanupItem] = []
        var skipped: [CleanupSkippedItem] = []

        // Resolved once per run — project-artifact re-verification needs the registered roots,
        // and exclusions must be honored at cleanup time (not only at scan time).
        guard let exclusions = exclusionsProvider() else { throw CleanupError.exclusionsUnreadable }
        let projectRootPaths = await projectRootsProvider()
        // The .gitignore can change, or files be force-added, between scan and clean.
        let gitStatuses = await gitInspector.cleanupEvidence(for: findings)
        let goCacheRoots = await goCacheLocations.resolveIfNeeded().all
        let inUse = InUseBatchCheck(
            openFiles: openFiles, runningApps: runningApps, runningExecutables: runningExecutables, home: homeDirectory, now: now)
        // Checked once per batch, and only when it contains Codex staging paths.
        let codexIdle = findings.contains { ScanPolicy.codexStagingRoot(containing: $0.path) != nil }
            ? !(await isCodexRunning())
            : false
        // Resolved once per batch, and only when it contains pnpm store version folders.
        let activePnpmStore = findings.contains { ScanPolicy.isPnpmGuardedPath(URL(fileURLWithPath: $0.path)) }
            ? await pnpmActiveStore()
            : nil

        // Durable-undo guarantee: for real runs, the transaction record is written
        // BEFORE anything is trashed and re-written incrementally during the loop.
        // If the initial record cannot be persisted, abort — never delete without
        // a durable undo record.
        let transactionID = UUID()
        let transactionTimestamp = Date()
        var transactionSaveError: String?
        let volumeURL = dryRun ? nil : measurementVolume(for: findings)
        let readingBefore = volumeURL.flatMap { freeSpace.freeSpace(forVolumeContaining: $0) }
        var readingAfter: VolumeFreeSpace?
        var executablesSnapshot: [String]??
        // Counts activity walks only, or content walks and moves would use up the later folders' share. Past it: refuse.
        var dependencyActivitySpent: TimeInterval = 0
        // Permanent deletes that failed part-way; `starting` adds the ones about to run.
        var unfinishedDeletions: [CleanupItem] = []
        // Single files that passed every gate and wait for a full group.
        var pendingFiles: [CleanupItem] = []

        func makeTransaction(_ items: [CleanupItem], starting: [CleanupItem] = []) -> CleanupTransaction {
            let bytes = Self.comparableFreeBytes(before: readingBefore, after: readingAfter)
            return CleanupTransaction(
                id: transactionID,
                timestamp: transactionTimestamp,
                profileName: profileName,
                isDryRun: dryRun,
                items: items,
                freeBytesBefore: bytes.before,
                freeBytesAfter: bytes.after,
                unfinishedDeletions: unfinishedDeletions + starting
            )
        }

        /// Saves the record as it stands; returns why it could not.
        @discardableResult
        func saveRecord(starting items: [CleanupItem] = []) -> String? {
            do {
                try store.save(makeTransaction(succeeded, starting: items))
                transactionSaveError = nil
            } catch {
                transactionSaveError = error.localizedDescription
            }
            return transactionSaveError
        }

        /// Records all of `items` before the first one is deleted; without a record nothing is deleted.
        func deletePermanently(_ items: [CleanupItem]) {
            guard !items.isEmpty else { return }
            if let detail = saveRecord(starting: items) {
                skipped += items.map { CleanupSkippedItem(path: $0.originalPath, error: .undoRecordUnavailable(detail)) }
                return
            }
            for item in items {
                guard let failure = permanentDeletion.delete(URL(fileURLWithPath: item.originalPath)) else {
                    succeeded.append(item)
                    continue
                }
                if case .permanentDeleteFailed(_, _, mayBePartial: true) = failure {
                    unfinishedDeletions.append(item)
                }
                skipped.append(CleanupSkippedItem(path: item.originalPath, error: failure))
            }
            // Otherwise a crash before the next save leaves finished deletes marked unfinished.
            saveRecord()
        }

        /// `holders` is a second open-file check, because a file can wait here for the rest of its group.
        func deletePendingFiles(holders: [String: String]) {
            let group = pendingFiles
            pendingFiles = []
            skipped += group.compactMap { item in
                holders[item.originalPath].map {
                    CleanupSkippedItem(path: item.originalPath, error: .inUse(item.originalPath, holder: $0))
                }
            }
            deletePermanently(group.filter { holders[$0.originalPath] == nil })
        }

        if !dryRun, !findings.isEmpty {
            do {
                try store.save(makeTransaction([]))
            } catch {
                let detail = error.localizedDescription
                return CleanupResult(
                    succeeded: [],
                    skipped: findings.map {
                        CleanupSkippedItem(path: $0.path, error: .undoRecordUnavailable(detail))
                    },
                    transaction: nil,
                    transactionSaveError: detail
                )
            }
        }

        for finding in findings {
            let url = URL(fileURLWithPath: finding.path)

            // Every gate below resolves `..` on paper, but the disk resolves it through symlinks.
            guard ScanPolicy.hasNoRelativeComponent(finding.path) else {
                skipped.append(CleanupSkippedItem(path: finding.path, error: .unsafePath(finding.path)))
                continue
            }

            // User exclusions always win — even if the finding predates the exclusion.
            if exclusions.blocksRemoval(of: finding.path) {
                skipped.append(CleanupSkippedItem(path: finding.path, error: .excludedByUser(finding.path)))
                continue
            }

            // Path-level ban: Docker VM disk / volume data — independent of risk label.
            // Mis-tagged findings must still never trash Docker.raw or the vms tree.
            if ScanPolicy.isDockerNeverDeletePath(url) {
                skipped.append(CleanupSkippedItem(path: finding.path, error: .dockerNeverDelete(finding.path)))
                continue
            }

            // Before every allow-list: project-artifact evidence would otherwise admit `go/pkg/mod/…/build`.
            // A Go cache under any name (`GOCACHE=$PWD/tmp/.cache`), or anything inside one, is the same working set.
            if ScanPolicy.isNeverCleanPath(url, customRoots: goCacheRoots) || ScanPolicy.isGoCacheLayout(url)
                || ScanPolicy.isInsideGoCacheLayout(url) {
                skipped.append(CleanupSkippedItem(path: finding.path, error: .workingSetProtected(finding.path)))
                continue
            }

            // Spotlight / Core Spotlight / Help / media analysis — deleting these
            // forces a costly reindex. Never trash even if a rule mis-reports them.
            if ScanPolicy.isSearchIndexSensitivePath(url) {
                skipped.append(CleanupSkippedItem(path: finding.path, error: .searchIndexProtected(finding.path)))
                continue
            }

            // ADVANCED findings must never be deleted directly; diagnostics never, whatever their label.
            if finding.riskLevel == .advanced || finding.category == .diagnostics {
                skipped.append(CleanupSkippedItem(path: finding.path, error: .advancedRiskBlocked(finding.path)))
                continue
            }

            // A stale or mis-tagged `.safe` label on site data or a review-required cache is never trusted, whichever entry point sent it.
            if finding.riskLevel == .safe, ScanPolicy.requiresReview(url) {
                skipped.append(CleanupSkippedItem(path: finding.path, error: .reviewRequired(finding.path)))
                continue
            }

            // Trashing a folder takes everything inside it, including content Pare must never delete.
            if ScanPolicy.holdsNeverCleanLocation(url, customRoots: goCacheRoots) || ScanPolicy.holdsGoCacheLayout(url)
                || reportOnlyHolders.contains(ScanPolicy.canonicalPathKey(finding.path)) {
                skipped.append(CleanupSkippedItem(path: finding.path, error: .holdsProtectedContent(finding.path)))
                continue
            }

            // Set when the dependency gate decides: project activity then replaces the folder's own age.
            var isProjectDependency = false
            // A version a process runs from must not go when the open-file check cannot see it.
            var isVersionSibling = false
            // Set only in the branch whose gate just passed: packages and apps ship files named like `login.html`.
            var provenByGate: ScanPolicy.FolderProof?

            if ScanPolicy.isApplicationDirectoryEntry(url, applicationDirectories: applicationDirectories) {
                // First, so an app named like a backup or a version folder still needs its own proof.
                if executablesSnapshot == nil {
                    executablesSnapshot = .some(await runningExecutables.runningExecutablePaths())
                }
                if let refusal = await ScanPolicy.oldAppCopyRefusal(
                    url, applicationDirectories: applicationDirectories,
                    runningExecutables: executablesSnapshot ?? nil, customRoots: goCacheRoots,
                    newerCopyCheck: newerCopyCheck, commandLinks: commandLinks) {
                    let error: CleanupError = FileManager.default.fileExists(atPath: finding.path)
                        ? .versionKept(finding.path, reason: refusal.reason) : .fileNotFound(finding.path)
                    skipped.append(CleanupSkippedItem(path: finding.path, error: error))
                    continue
                }
                provenByGate = .oldAppCopy
            } else if ScanPolicy.isDeviceBackupGuardedPath(url) {
                if let rejection = deviceBackupRejection(for: finding) {
                    skipped.append(CleanupSkippedItem(path: finding.path, error: rejection))
                    continue
                }
            } else if ScanPolicy.hasUpgradeBackupSignal(url.lastPathComponent) {
                // Backup-named paths pass only through the upgrade-backup gate, never the generic allow-lists.
                if !ScanPolicy.isReclaimableUpgradeBackup(url, now: now()) {
                    skipped.append(CleanupSkippedItem(path: finding.path, error: .unsafePath(finding.path)))
                    continue
                }
            } else if ScanPolicy.isVersionSiblingMember(url) {
                // Version siblings pass only their own re-verification, never a broader allow-list.
                isVersionSibling = true
                if executablesSnapshot == nil {
                    executablesSnapshot = .some(await runningExecutables.runningExecutablePaths())
                }
                if let refusal = ScanPolicy.versionSiblingRefusal(
                    url, runningExecutables: executablesSnapshot ?? nil, customRoots: goCacheRoots,
                    commandLinks: commandLinks) {
                    let error: CleanupError = refusal == .outsidePolicy
                        ? .unsafePath(finding.path) : .versionKept(finding.path, reason: refusal.reason)
                    skipped.append(CleanupSkippedItem(path: finding.path, error: error))
                    continue
                }
            } else if ScanPolicy.isPnpmGuardedPath(url) {
                // Anything in a pnpm store or pnpm home passes only the old-store or wrong-platform check,
                // never the broad pnpm persona marker.
                if ScanPolicy.isReclaimableOldPnpmStore(url, activeStore: activePnpmStore, now: now()) {
                    provenByGate = .oldPnpmStore
                } else if !ScanPolicy.isCleanableWrongPlatformPath(url) {
                    let error: CleanupError = ScanPolicy.isPnpmStoreVersionPath(url)
                        && ScanPolicy.holdsInstalledPnpmPackages(url)
                        ? .versionKept(finding.path, reason: "installed pnpm tools or projects run from this store")
                        : .unsafePath(finding.path)
                    skipped.append(CleanupSkippedItem(path: finding.path, error: error))
                    continue
                }
            } else if ScanPolicy.isProjectDependencyDirectory(url.lastPathComponent) {
                // Dependency folders pass only their own gate, even under a low-impact or persona path.
                isProjectDependency = true
                let started = now()
                let isReclaimable = ScanPolicy.isReclaimableProjectDependency(
                    url, registeredRootPaths: projectRootPaths, tier: dependencyTier(for: url), now: started,
                    activityDeadline: started.addingTimeInterval(
                        ScanPolicy.projectActivityBatchTimeBudget - dependencyActivitySpent),
                    clock: now)
                dependencyActivitySpent += now().timeIntervalSince(started)
                guard isReclaimable else {
                    skipped.append(CleanupSkippedItem(path: finding.path, error: .unsafePath(finding.path)))
                    continue
                }
                if !ScanPolicy.gitEvidenceAllows(dependency: url, status: gitStatuses[url.path]) {
                    skipped.append(CleanupSkippedItem(path: finding.path, error: .notGitIgnored(finding.path)))
                    continue
                }
                provenByGate = .projectDependency
            } else if codexIdle, ScanPolicy.isReclaimableCodexStagingEntry(url, now: now()) {
                // Extra allow route: Codex staging leftovers, only while Codex and ChatGPT are not running.
            } else if let rejection = policyRejection(
                for: finding, url: url, projectRootPaths: projectRootPaths, gitStatuses: gitStatuses
            ) {
                // Refused either way; a version folder whose group shrank says why instead of "unsafe".
                let error: CleanupError
                if case .unsafePath = rejection, ScanPolicy.isShrunkVersionSiblingGroup(url) {
                    error = .versionKept(finding.path, reason: VersionSiblingRefusal.fewerNewerVersions.reason)
                } else {
                    error = rejection
                }
                skipped.append(CleanupSkippedItem(path: finding.path, error: error))
                continue
            } else if finding.category == .projectArtifacts, ScanPolicy.provesProjectArtifact(
                url, status: gitStatuses[url.path], home: homeDirectory) {
                // `policyRejection` lets this category through only as a project artifact.
                provenByGate = .projectArtifact
            }

            // Verify the file still exists.
            guard FileManager.default.fileExists(atPath: finding.path) else {
                skipped.append(CleanupSkippedItem(path: finding.path, error: .fileNotFound(finding.path)))
                continue
            }
            if ScanPolicy.hasSymbolicLinkComponent(atPath: finding.path) {
                skipped.append(CleanupSkippedItem(path: finding.path, error: .symbolicLinkBlocked(finding.path)))
                continue
            }

            // Checked before the content walk, which can take seconds, and again by the in-use gate after it.
            if let holder = await inUse.runningOwnerHolder(forPath: finding.path) {
                skipped.append(CleanupSkippedItem(path: finding.path, error: .inUse(finding.path, holder: holder)))
                continue
            }

            // Re-verify minimum age for categories that require it.
            // Wrong-platform binaries/dirs are exempted: a Windows installer in ~/Downloads
            // or a win32/ native tree is inert on macOS from day zero — age is irrelevant.
            // Reconstructible package caches use a short floor (active download safety).
            if !isProjectDependency, !ScanPolicy.isCleanableWrongPlatformPath(url),
               let minAge = ScanPolicy.minimumAgeSeconds(
                   forCleanupPath: url, category: finding.category, home: homeDirectory) {
                if ScanPolicy.isReconstructibleCachePath(url) {
                    // Reconstructible caches have no multi-day age gate (minAge may be 0).
                    if minAge > 0, !ScanPolicy.passesUnusedAge(for: url, minimumAgeSeconds: minAge, now: now()) {
                        skipped.append(CleanupSkippedItem(path: finding.path, error: .tooNew(finding.path)))
                        continue
                    }
                } else {
                    // Fail-closed: unreadable attributes / missing dates block cleanup —
                    // never assume the age gate is satisfied when age is unknowable.
                    let res = try? url.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey, .isDirectoryKey])
                    guard let date = res.flatMap({ ScanPolicy.projectArtifactAgeDate(for: url, values: $0) }) else {
                        skipped.append(CleanupSkippedItem(path: finding.path, error: .attributesUnreadable(finding.path)))
                        continue
                    }
                    if now().timeIntervalSince(date) < minAge {
                        skipped.append(CleanupSkippedItem(path: finding.path, error: .tooNew(finding.path)))
                        continue
                    }
                }
            }

            let route = deletesCachesPermanently
                ? ScanPolicy.deletionRoute(for: finding, home: homeDirectory) : .trash

            // Whole-folder trash takes every descendant. Policy only saw the finding path, so walk
            // for nested sensitive content (bounded; budget exhausted = refuse).
            let isDirectoryFinding = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            if isDirectoryFinding {
                // Without the Trash as a way back, a proof does not relax the names.
                let proof = route == .trash ? provenByGate : nil
                switch ScanPolicy.directorySensitiveContent(
                    under: url, home: homeDirectory, refusesReadErrors: route == .permanent || proof != nil, proof: proof
                ) {
                case .clear:
                    break
                case .found:
                    skipped.append(CleanupSkippedItem(path: finding.path, error: .holdsProtectedContent(finding.path)))
                    continue
                case .userWork(let work):
                    skipped.append(CleanupSkippedItem(path: finding.path, error: .holdsUserWork(finding.path, work)))
                    continue
                case .budgetExhausted:
                    skipped.append(CleanupSkippedItem(path: finding.path, error: .tooLargeToCheck(finding.path)))
                    continue
                case .unreadable:
                    skipped.append(CleanupSkippedItem(path: finding.path, error: .contentsUnreadable(finding.path)))
                    continue
                }
            }

            // Last gate before trashing, so the batch's single snapshot is only taken when needed.
            // A dependency folder is in use when anything inside its project is, e.g. a dev server's cwd.
            // Without a snapshot: permanent deletes, directories and persona paths fail closed — heuristics cannot
            // see open files under them (App Support is also covered inside InUseGate itself).
            let inUsePath = isProjectDependency ? url.deletingLastPathComponent().path : finding.path
            let failClosedWithoutSnapshot = isProjectDependency || isVersionSibling
                || isDirectoryFinding || route == .permanent || isPersonaPath(url)
            // A folder deleted for good gets its own listing: a build started since the last one would lose its cache.
            if let holder = await inUse.holder(
                forPath: inUsePath, failClosedWithoutSnapshot: failClosedWithoutSnapshot,
                takesFreshSnapshot: route == .permanent && isDirectoryFinding && !dryRun) {
                skipped.append(CleanupSkippedItem(path: finding.path, error: .inUse(finding.path, holder: holder)))
                continue
            }

            if dryRun {
                succeeded.append(CleanupItem(finding: finding, trashedPath: nil, route: route))
                continue
            }

            switch route {
            case .permanent:
                let item = CleanupItem(finding: finding, trashedPath: nil, route: .permanent)
                if isDirectoryFinding {
                    deletePermanently([item])
                } else {
                    pendingFiles.append(item)
                    if pendingFiles.count == Self.permanentFileGroupSize {
                        deletePendingFiles(holders: await inUse.holdersFailingClosed(for: pendingFiles.map(\.originalPath)))
                    }
                }
                continue
            case .trash:
                guard !ScanPolicy.hasSymbolicLinkComponent(atPath: finding.path) else {
                    skipped.append(CleanupSkippedItem(path: finding.path, error: .symbolicLinkBlocked(finding.path)))
                    continue
                }
                // The content walk can take minutes, long enough for a new backup to finish.
                if ScanPolicy.isDeviceBackupGuardedPath(url), let rejection = deviceBackupRejection(for: finding) {
                    skipped.append(CleanupSkippedItem(path: finding.path, error: rejection))
                    continue
                }
                do {
                    let trashURL = try trashItem(url)
                    succeeded.append(CleanupItem(finding: finding, trashedPath: trashURL?.path, route: .trash))
                } catch {
                    skipped.append(CleanupSkippedItem(path: finding.path, error: .trashFailed(finding.path, error)))
                    continue
                }
            }

            // Incremental persistence: bound how many trashed items a crash can drop from the record.
            if succeeded.count % Self.incrementalSaveInterval == 0 {
                do {
                    try store.save(makeTransaction(succeeded))
                } catch {
                    transactionSaveError = error.localizedDescription
                }
            }
        }

        deletePendingFiles(holders: await inUse.holdersFailingClosed(for: pendingFiles.map(\.originalPath)))

        readingAfter = volumeURL.flatMap { freeSpace.freeSpace(forVolumeContaining: $0) }
        let transaction = makeTransaction(succeeded)

        var resultTransaction: CleanupTransaction? = transaction
        // Dry runs are returned but never persisted, so History only lists real cleanups.
        if dryRun {
            transactionSaveError = nil
        } else if succeeded.isEmpty, unfinishedDeletions.isEmpty {
            // Nothing was removed — drop the empty placeholder record.
            try? store.delete(id: transactionID)
            resultTransaction = nil
        } else {
            do {
                try store.save(transaction)
                transactionSaveError = nil  // final save supersedes any incremental failure
            } catch {
                transactionSaveError = error.localizedDescription
            }
        }

        return CleanupResult(
            succeeded: succeeded,
            skipped: skipped,
            transaction: resultTransaction,
            transactionSaveError: transactionSaveError,
            inUseCheckUnavailable: await inUse.snapshotWasUnavailable
        )
    }

    // MARK: - Undo / Restore

    /// Restores all items from a previously recorded transaction by moving them
    /// out of the Trash back to their original locations.
    ///
    /// Items that could not be restored are reported in `failed`, each with a reason
    /// (undo honesty — callers must not present a failed restore as success).
    public func restore(
        transaction: CleanupTransaction
    ) async -> (restored: [String], failed: [(path: String, reason: String)]) {
        guard !transaction.isDryRun else {
            return ([], transaction.items.map { ($0.originalPath, "Dry-run transaction — nothing was trashed") })
        }

        var restored: [String] = []
        var failed: [(path: String, reason: String)] = []

        for item in transaction.items {
            do {
                try restoreFromTrash(item)
                restored.append(item.originalPath)
            } catch {
                failed.append((item.originalPath, error.localizedDescription))
            }
        }

        failed += transaction.unfinishedDeletions.map { ($0.originalPath, Self.permanentlyDeletedReason($0)) }
        return (restored, failed)
    }

    // MARK: - Single-item restore

    /// Restores one item from the Trash to its original path.
    /// Throws `CleanupError.restoreFailed` with the underlying reason on failure.
    public func restoreItem(_ item: CleanupItem) async throws {
        try restoreFromTrash(item)
    }

    /// Shared restore primitive — moves one trashed item back to its original path.
    private func restoreFromTrash(_ item: CleanupItem) throws {
        guard item.route == .trash else {
            throw CleanupError.restoreFailed(Self.permanentlyDeletedReason(item))
        }
        guard let trashedPath = item.trashedPath else {
            throw CleanupError.restoreFailed("No Trash location was recorded for \(item.originalPath)")
        }
        let trashURL = URL(fileURLWithPath: trashedPath)
        let destinationURL = URL(fileURLWithPath: item.originalPath)

        guard FileManager.default.fileExists(atPath: trashedPath) else {
            throw CleanupError.restoreFailed("Trash item no longer exists for \(item.originalPath)")
        }

        // Create parent directory if needed — a failure here surfaces via the move below.
        let parentDir = destinationURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)

        do {
            try FileManager.default.moveItem(at: trashURL, to: destinationURL)
        } catch {
            throw CleanupError.restoreFailed("\(item.originalPath): \(error.localizedDescription)")
        }
    }

    // MARK: - Private helpers

    private static func permanentlyDeletedReason(_ item: CleanupItem) -> String {
        "Deleted permanently: \(item.originalPath)"
    }

    /// Re-verifies the path is still safe by policy. Fail-closed variants: wrong-platform matches only
    /// inside the scanned trees; project artifacts need project-root evidence plus, for gated names, git evidence.
    private func policyRejection(
        for finding: ScanFinding,
        url: URL,
        projectRootPaths: [String],
        gitStatuses: [String: GitArtifactStatus]
    ) -> CleanupError? {
        let projectArtifactRejection: CleanupError? = {
            guard ScanPolicy.isReclaimableProjectArtifact(url, registeredRootPaths: projectRootPaths) else {
                return .unsafePath(finding.path)
            }
            return ScanPolicy.gitEvidenceAllows(artifact: url, status: gitStatuses[url.path])
                ? nil : .notGitIgnored(finding.path)
        }()
        // Mandatory for project artifacts: `/tmp/` is low-impact and would otherwise bypass git evidence.
        if finding.category == .projectArtifacts { return projectArtifactRejection }
        if ScanPolicy.isLowImpactPath(url) || isPersonaPath(url)
            || ScanPolicy.isCleanableXcodeFolder(url, home: homeDirectory)
            || ScanPolicy.isCleanableWrongPlatformPath(url) || ScanPolicy.isInstallerFile(url) {
            return nil
        }
        return projectArtifactRejection
    }

    /// Read from disk each time: a new backup lands in the same folder, and a newer one can be deleted in Finder.
    private func deviceBackupRejection(for finding: ScanFinding) -> CleanupError? {
        guard FileManager.default.fileExists(atPath: finding.path) else { return .fileNotFound(finding.path) }
        return ScanPolicy.deviceBackupRefusal(for: finding, home: homeDirectory, now: now())
            .map { .versionKept(finding.path, reason: $0.reason) }
    }

    /// Re-read per folder from its own volume, through the same seam the verified-reclaim readings use.
    private func dependencyTier(for url: URL) -> DiskPressureTier {
        DiskPressure.tier(for: freeSpace.freeSpace(forVolumeContaining: url.deletingLastPathComponent()))
    }

    /// Docker VM disks are refused inside `isCleanupPersonaPath`, whatever marker they match.
    private func isPersonaPath(_ url: URL) -> Bool {
        ScanPolicy.isCleanupPersonaPath(url)
    }
}
