import Foundation

/// How tight free space is; the tighter it is, the sooner idle projects' dependency folders are offered.
public enum DiskPressureTier: String, Sendable, CaseIterable {
    case comfortable, low, critical
}

// MARK: - Dependency folders of inactive projects
extension ScanPolicy {
    /// Days a project must be idle before its dependency folder is offered, per pressure tier.
    public static let projectDependencyInactiveDays: [DiskPressureTier: Int] = [
        .comfortable: 14, .low: 7, .critical: 3,
    ]
    /// Floor at every tier: nothing touched in the last 72 hours is ever offered.
    public static let projectDependencyMinimumInactiveSeconds: TimeInterval = 72 * 60 * 60
    /// Smaller folders (test fixtures, workspace symlink farms) are not worth a row.
    public static let projectDependencyMinimumBytes: Int64 = 1_000_000

    /// Low pressure below 15 % or 25 GB free; critical below 5 % or 10 GB, whichever hits first.
    public static let lowPressureFreeFraction = 0.15
    public static let lowPressureFreeBytes: Int64 = 25_000_000_000
    public static let criticalPressureFreeFraction = 0.05
    public static let criticalPressureFreeBytes: Int64 = 10_000_000_000

    /// Lockfiles that make a dependency folder exactly restorable, per folder name.
    public static let projectDependencyLockfiles: [String: [String]] = [
        "node_modules": ["pnpm-lock.yaml", "yarn.lock", "bun.lock", "bun.lockb", "package-lock.json"],
        "venv": ["uv.lock", "poetry.lock", "Pipfile.lock"],
        ".venv": ["uv.lock", "poetry.lock", "Pipfile.lock"],
        ".bundle": ["Gemfile.lock"],
    ]
    static let projectDependencyRestoreCommands: [String: String] = [
        "pnpm-lock.yaml": "pnpm install", "yarn.lock": "yarn install", "bun.lock": "bun install",
        "bun.lockb": "bun install", "package-lock.json": "npm ci", "uv.lock": "uv sync",
        "poetry.lock": "poetry install", "Pipfile.lock": "pipenv install", "Gemfile.lock": "bundle install",
    ]
    /// `FETCH_HEAD` is left out: IDE auto-fetch rewrites it, so it says nothing about editing the project.
    static let projectActivityGitMarkers = ["index", "logs/HEAD"]
    /// Entries and seconds the activity walk may spend per project; a project too big to read counts as active.
    public static let projectActivityEntryBudget = 20_000
    public static let projectActivityTimeBudget: TimeInterval = 2
    /// Cap on all activity walks of one cleanup batch; dependency folders left unchecked are skipped.
    public static let projectActivityBatchTimeBudget: TimeInterval = 30
    static let projectActivityDeadlineCheckInterval = 256

    public static func diskPressureTier(freeBytes: Int64, totalBytes: Int64) -> DiskPressureTier {
        // Unknown capacity gets the strictest threshold.
        guard totalBytes > 0 else { return .comfortable }
        let fraction = Double(freeBytes) / Double(totalBytes)
        if fraction < criticalPressureFreeFraction || freeBytes < criticalPressureFreeBytes { return .critical }
        if fraction < lowPressureFreeFraction || freeBytes < lowPressureFreeBytes { return .low }
        return .comfortable
    }

    public static func projectDependencyInactivitySeconds(for tier: DiskPressureTier) -> TimeInterval {
        let days = projectDependencyInactiveDays[tier] ?? projectDependencyInactiveDays[.comfortable] ?? 14
        return max(TimeInterval(days) * .day, projectDependencyMinimumInactiveSeconds)
    }

    /// The lockfile next to `dependency` that matches its kind, or nil.
    public static func projectDependencyLockfile(
        for dependency: URL,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> String? {
        let project = dependency.deletingLastPathComponent().path
        return projectDependencyLockfiles[dependency.lastPathComponent.lowercased()]?
            .first { fileExists(project + "/" + $0) }
    }

    public static func projectDependencyRestoreCommand(lockfile: String) -> String? {
        projectDependencyRestoreCommands[lockfile]
    }

    private static let restoreNoteStart = "restore with `"

    /// How a dependency finding's reason names its restore command.
    public static func projectDependencyRestoreNote(command: String) -> String { "\(restoreNoteStart)\(command)`" }

    /// The known restore command a finding's reason names, read back so that nobody looks for the lockfile again.
    public static func projectDependencyRestoreCommand(inReason reason: String) -> String? {
        guard let start = reason.range(of: restoreNoteStart)?.upperBound,
              let end = reason[start...].firstIndex(of: "`") else { return nil }
        let command = String(reason[start..<end])
        return projectDependencyRestoreCommands.values.contains(command) ? command : nil
    }

    /// Newest mtime among the project's git markers and files, skipping dependency and build folders.
    /// Nil when unknown, unreadable or out of budget, which callers treat as active.
    public static func projectActivityDate(
        projectRoot: URL,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        entryBudget: Int = projectActivityEntryBudget,
        timeBudget: TimeInterval = projectActivityTimeBudget,
        deadline overall: Date? = nil,
        now: () -> Date = { Date() }
    ) -> Date? {
        let deadline = min(now().addingTimeInterval(timeBudget), overall ?? .distantFuture)
        guard now() < deadline else { return nil }
        var markerDates: [Date] = []
        if let gitDir = gitDirectory(enclosing: projectRoot, homeDirectory: homeDirectory) {
            markerDates = projectActivityGitMarkers.compactMap { modificationDate(of: gitDir.appending(path: $0)) }
        }
        let walk = newestFileModification(
            under: projectRoot, entryBudget: entryBudget, deadline: deadline, now: now
        )
        guard case .finished(let newestFile) = walk else { return nil }
        return (markerDates + [newestFile].compactMap { $0 }).max()
    }

    private enum ActivityWalk {
        case finished(Date?)
        case gaveUp
    }

    /// Directory mtimes are ignored: creating a folder (or a tool touching one) is not editing the project.
    private static func newestFileModification(
        under root: URL, entryBudget: Int, deadline: Date, now: () -> Date
    ) -> ActivityWalk {
        let reader = BulkDirectoryReader()
        var pending = [root.path]
        var newest: Date?
        var visited = 0
        while let folder = pending.popLast() {
            let outcome = reader.read(path: folder) { entry in
                visited += 1
                if visited > entryBudget || Task.isCancelled
                    || (visited % projectActivityDeadlineCheckInterval == 0 && now() >= deadline) {
                    return false
                }
                if entry.kind == .directory {
                    let name = entry.nameString
                    if !entry.isMountPoint, !isSkippedByActivityWalk(name.lowercased()) { pending.append(folder + "/" + name) }
                } else if entry.kind == .regularFile, entry.modificationDate > newest ?? .distantPast,
                          !projectActivityIgnoredFiles.contains(entry.nameString.lowercased()) {
                    newest = entry.modificationDate
                }
                return true
            }
            guard case .finished(hadErrors: false) = outcome else { return .gaveUp }
        }
        return now() >= deadline ? .gaveUp : .finished(newest)
    }

    private static let projectActivityIgnoredFiles: Set<String> = [".git", ".ds_store"]

    private static func isSkippedByActivityWalk(_ lowercasedName: String) -> Bool {
        lowercasedName == ".git" || isProjectDependencyDirectory(lowercasedName)
            || projectArtifactDirectoryNames.contains(lowercasedName)
    }

    /// Scan and cleanup gate: directly under a project in a confirmed root, matching lockfile, idle for the tier.
    /// Fails closed: activity that is unknown or not read before `activityDeadline` is never idle.
    public static func isReclaimableProjectDependency(
        _ url: URL,
        registeredRootPaths: [String],
        tier: DiskPressureTier,
        now: Date,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        activityDeadline: Date? = nil,
        clock: () -> Date = { Date() }
    ) -> Bool {
        reclaimableProjectDependencyActivity(
            url, registeredRootPaths: registeredRootPaths, tier: tier, now: now, homeDirectory: homeDirectory,
            activityDeadline: activityDeadline, clock: clock
        ) != nil
    }

    /// What the gate found out about a dependency folder; only `.idle` lets it go.
    enum ProjectDependencyVerdict: Equatable {
        case idle(Date)
        case active
        /// The walk ran out of time or entries, or could not read the project.
        case activityUnknown
        case refused
    }

    /// The project's last activity when `isReclaimableProjectDependency` holds, so callers walk the project once.
    public static func reclaimableProjectDependencyActivity(
        _ url: URL,
        registeredRootPaths: [String],
        tier: DiskPressureTier,
        now: Date,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        activityDeadline: Date? = nil,
        clock: () -> Date = { Date() }
    ) -> Date? {
        let verdict = projectDependencyVerdict(
            url, registeredRootPaths: registeredRootPaths, tier: tier, now: now, homeDirectory: homeDirectory,
            activityDeadline: activityDeadline, clock: clock
        )
        guard case .idle(let activity) = verdict else { return nil }
        return activity
    }

    static func projectDependencyVerdict(
        _ url: URL,
        registeredRootPaths: [String],
        tier: DiskPressureTier,
        now: Date,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        activityDeadline: Date? = nil,
        clock: () -> Date = { Date() }
    ) -> ProjectDependencyVerdict {
        guard isProjectDependencyDirectory(url.lastPathComponent), !isInsideLibraryOrAppBundle(url) else { return .refused }
        let project = url.deletingLastPathComponent()
        guard project.path != "/", !isEqualToOrDescendant(candidate: homeDirectory, root: project) else { return .refused }
        let underRoot = registeredRootPaths.contains { rootPath in
            !rootPath.isEmpty && isEqualToOrDescendant(candidate: project, root: URL(fileURLWithPath: rootPath))
        }
        guard underRoot, projectDependencyLockfile(for: url) != nil else { return .refused }
        guard let activity = projectActivityDate(
            projectRoot: project, homeDirectory: homeDirectory, deadline: activityDeadline, now: clock
        ) else { return .activityUnknown }
        return now.timeIntervalSince(activity) >= projectDependencyInactivitySeconds(for: tier) ? .idle(activity) : .active
    }

    /// App data and bundled runtimes keep their own `node_modules`/`venv`; a manual root can reach both.
    /// Case-insensitive, like the default APFS volume, so `~/library/…` is caught too.
    public static func isInsideLibraryOrAppBundle(_ url: URL) -> Bool {
        url.standardizedFileURL.pathComponents.contains { component in
            let lower = component.lowercased()
            return lower == "library" || lower.hasSuffix(".app")
        }
    }

    /// A tracked or unignored dependency folder may be vendored on purpose; no answer fails closed.
    public static func gitEvidenceAllows(dependency url: URL, status: GitArtifactStatus?) -> Bool {
        status == .ignoredUntracked || status == .notInRepository
    }

    /// The git directory for `projectRoot`: its own `.git`, a worktree's `gitdir:` target, or the nearest
    /// enclosing repo's. Stops at the home directory so a dotfile repo never counts.
    static func gitDirectory(enclosing projectRoot: URL, homeDirectory: URL) -> URL? {
        let fm = FileManager.default
        var directory = projectRoot
        for _ in 0..<projectRootEvidenceMaxAncestors {
            if directory.path == "/" || directory.standardizedFileURL.path == homeDirectory.standardizedFileURL.path {
                return nil
            }
            let dotGit = directory.appending(path: ".git")
            var isDirectory: ObjCBool = false
            if fm.fileExists(atPath: dotGit.path, isDirectory: &isDirectory) {
                return isDirectory.boolValue ? dotGit : worktreeGitDirectory(dotGitFile: dotGit)
            }
            directory = directory.deletingLastPathComponent()
        }
        return nil
    }

    private static func worktreeGitDirectory(dotGitFile: URL) -> URL? {
        guard let text = try? String(contentsOf: dotGitFile, encoding: .utf8),
              let line = text.split(whereSeparator: \.isNewline).first, line.hasPrefix("gitdir:") else { return nil }
        let target = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
        guard !target.isEmpty else { return nil }
        return target.hasPrefix("/")
            ? URL(fileURLWithPath: target)
            : dotGitFile.deletingLastPathComponent().appending(path: target).standardizedFileURL
    }

    private static func modificationDate(of url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }
}

/// Live disk-pressure tier of the volume holding `volume`; unreadable capacity gives the strictest tier.
public enum DiskPressure {
    public static func current(
        volume: URL = FileManager.default.homeDirectoryForCurrentUser,
        freeSpace: any VolumeFreeSpaceProviding = SystemVolumeFreeSpace()
    ) -> DiskPressureTier {
        tier(for: freeSpace.freeSpace(forVolumeContaining: volume))
    }

    /// Finder's figure (purgeable included) when known, as the free-space header shows it.
    public static func tier(for reading: VolumeFreeSpace?) -> DiskPressureTier {
        guard let free = reading?.bestKnownBytes,
              let total = reading?.totalBytes else { return .comfortable }
        return ScanPolicy.diskPressureTier(freeBytes: free, totalBytes: total)
    }
}
