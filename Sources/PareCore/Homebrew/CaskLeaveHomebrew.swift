import Foundation
import AppKit

/// Errors raised while detaching a cask from Homebrew without deleting the app.
public enum CaskLeaveError: Error, LocalizedError, Equatable {
    case cannotKeepApp(token: String)
    case appsRunning([String])
    /// Homebrew would end this app with a signal; it can be another copy.
    case quitFirst(String)
    case stageFailed(path: String, message: String)
    case uninstallFailed(message: String)
    case restoreFailed(path: String, message: String)

    public var errorDescription: String? {
        switch self {
        case .cannotKeepApp(let token):
            return "Pare can't find everything \(token) installed, so leaving Homebrew could delete it. Nothing was changed."
        case .appsRunning(let names):
            let list = names.joined(separator: ", ")
            return "Quit \(list) before leaving Homebrew, or choose Force Quit."
        case .quitFirst(let name):
            return "Quit \(name) first."
        case .stageFailed(let path, let message):
            return "Could not stage \(path): \(message)"
        case .uninstallFailed(let message):
            return "Homebrew uninstall failed: \(message)"
        case .restoreFailed(let path, let message):
            return "Could not restore \(path): \(message)"
        }
    }
}

/// Result of a successful leave operation.
public struct CaskLeaveResult: Sendable, Equatable {
    public let token: String
    /// Absolute paths of `.app` bundles that were preserved on disk.
    public let preservedAppPaths: [String]
    public let messages: [String]

    public init(token: String, preservedAppPaths: [String], messages: [String]) {
        self.token = token
        self.preservedAppPaths = preservedAppPaths
        self.messages = messages
    }
}

/// Detaches a Homebrew cask while keeping its installed application(s).
///
/// Inverse of `brew install --cask --adopt`:
/// 1. Stage each installed `.app` aside
/// 2. `brew uninstall --cask <token>` (never `--zap`)
/// 3. Restore the app(s) to their original paths
///
/// Refuses unless every app of the cask was found, because `brew uninstall` deletes what is not staged.
public struct CaskLeaveHomebrew {

    public static let defaultApplicationSearchPaths: [String] = [
        "/Applications",
        "\(NSHomeDirectory())/Applications"
    ]

    /// macOS empties the temporary folder; after a crash this may hold the only copy of an app.
    public static let stagingFolder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Pare/leaving", isDirectory: true)

    public typealias UninstallRunner = @Sendable (String) async throws -> Void
    public typealias RunningAppsProvider = @Sendable () -> [String]

    private let applicationSearchPaths: [String]
    private let fileManager: FileManager
    private let uninstall: UninstallRunner
    private let runningAppPaths: RunningAppsProvider
    private let runningApps: any RunningAppsProviding
    private let stagingParent: URL

    /// Production initializer — uses `BrewRunner` and `NSWorkspace`.
    public init(
        applicationSearchPaths: [String] = CaskLeaveHomebrew.defaultApplicationSearchPaths,
        fileManager: FileManager = .default
    ) {
        self.applicationSearchPaths = applicationSearchPaths
        self.fileManager = fileManager
        self.stagingParent = Self.stagingFolder
        self.uninstall = { token in
            _ = try await BrewRunner.shared.run(["uninstall", "--cask", token])
        }
        self.runningAppPaths = {
            NSWorkspace.shared.runningApplications.compactMap { app in
                app.bundleURL?.path
            }
        }
        self.runningApps = WorkspaceRunningAppsProvider()
    }

    /// Testable initializer with injectable dependencies.
    public init(
        applicationSearchPaths: [String],
        fileManager: FileManager,
        uninstall: @escaping UninstallRunner,
        runningAppPaths: @escaping RunningAppsProvider,
        runningApps: any RunningAppsProviding = WorkspaceRunningAppsProvider()
    ) {
        self.applicationSearchPaths = applicationSearchPaths
        self.fileManager = fileManager
        self.stagingParent = fileManager.temporaryDirectory
        self.uninstall = uninstall
        self.runningAppPaths = runningAppPaths
        self.runningApps = runningApps
    }

    // MARK: - Path helpers (pure / testable)

    /// Resolves absolute paths for cask app artifacts under the search roots.
    public static func resolveInstalledAppPaths(
        appNames: [String],
        searchPaths: [String],
        fileManager: FileManager = .default
    ) -> [URL] {
        var found: [URL] = []
        var seen = Set<String>()
        for name in appNames {
            let normalized = name.hasSuffix(".app") ? name : "\(name).app"
            for root in searchPaths {
                let url = URL(fileURLWithPath: root).appendingPathComponent(normalized)
                let path = url.path
                guard fileManager.fileExists(atPath: path), !seen.contains(path) else { continue }
                seen.insert(path)
                found.append(url)
            }
        }
        return found
    }

    /// Apps a crash or a failed restore left in the staging folder, which has one folder per cask and one in it per app.
    public static func strandedApps(in folder: URL = stagingFolder) -> [URL] {
        let list = { (url: URL) in (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? [] }
        return list(folder).flatMap(list).flatMap(list)
            .filter { $0.pathExtension == "app" }
            .sorted { $0.path < $1.path }
    }

    /// Whether any resolved app path is currently running.
    public static func runningApps(
        among appPaths: [URL],
        runningPaths: [String]
    ) -> [String] {
        let targets = Set(appPaths.map { $0.standardizedFileURL.path })
        var names: [String] = []
        for path in runningPaths {
            let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
            if targets.contains(standardized) {
                names.append(URL(fileURLWithPath: path).lastPathComponent)
            }
        }
        return names.sorted()
    }

    /// Copies each app into `stagingRoot`, returning original → staged pairs.
    public static func stageApps(
        appPaths: [URL],
        stagingRoot: URL,
        fileManager: FileManager = .default
    ) throws -> [(original: URL, staged: URL)] {
        try fileManager.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
        var pairs: [(original: URL, staged: URL)] = []
        for (index, original) in appPaths.enumerated() {
            // One folder each: the same app name can exist in two places.
            let folder = stagingRoot.appendingPathComponent(String(index), isDirectory: true)
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            let staged = folder.appendingPathComponent(original.lastPathComponent)
            do {
                try fileManager.copyItem(at: original, to: staged)
            } catch {
                throw CaskLeaveError.stageFailed(
                    path: original.path,
                    message: error.localizedDescription
                )
            }
            pairs.append((original, staged))
        }
        return pairs
    }

    /// Moves staged apps back to their original paths; tries every app before throwing all failures.
    public static func restoreApps(
        pairs: [(original: URL, staged: URL)],
        fileManager: FileManager = .default
    ) throws {
        var failures: [(path: String, message: String)] = []
        for (original, staged) in pairs {
            do {
                try restore(original: original, staged: staged, fileManager: fileManager)
            } catch {
                failures.append((original.path, "\(error.localizedDescription) A copy is at \(staged.path)."))
            }
        }
        guard failures.isEmpty else {
            throw CaskLeaveError.restoreFailed(
                path: failures.map(\.path).joined(separator: ", "), message: failures.map(\.message).joined(separator: " ")
            )
        }
    }

    /// Whatever is still at `original` goes aside first and comes back if the staged copy can't take its place.
    private static func restore(original: URL, staged: URL, fileManager: FileManager) throws {
        let aside = staged.deletingLastPathComponent().appendingPathComponent("replaced", isDirectory: true)
        let hadOriginal = fileManager.fileExists(atPath: original.path)
        if hadOriginal {
            try fileManager.moveItem(at: original, to: aside)
        } else {
            try fileManager.createDirectory(at: original.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        do {
            try fileManager.moveItem(at: staged, to: original)
        } catch {
            if hadOriginal { try? fileManager.moveItem(at: aside, to: original) }
            throw error
        }
    }

    /// Every app `brew uninstall` would delete, or an error when one can't be found.
    private func appsToKeep(of cask: BrewCask) throws -> [URL] {
        let refusal = CaskLeaveError.cannotKeepApp(token: cask.token)
        guard cask.canLeaveHomebrew, !cask.installedAppNames.isEmpty else { throw refusal }
        let found: [URL]
        if cask.installedAppPaths.isEmpty {
            let perName = cask.installedAppNames.map {
                Self.resolveInstalledAppPaths(appNames: [$0], searchPaths: applicationSearchPaths, fileManager: fileManager)
            }
            guard perName.allSatisfy({ !$0.isEmpty }) else { throw refusal }
            found = perName.flatMap { $0 }
        } else {
            found = cask.installedAppPaths.map { URL(fileURLWithPath: $0) }
        }
        guard found.allSatisfy({ fileManager.fileExists(atPath: $0.path) && !ScanPolicy.isSymbolicLink(atPath: $0.path) }) else {
            throw refusal
        }
        return found
    }

    // MARK: - Leave

    /// Detach `cask` from Homebrew while preserving installed apps.
    ///
    /// - Parameters:
    ///   - cask: Cask inventory row.
    ///   - forceQuitRunning: When true, terminates running apps that match staged paths before leave.
    ///   - onProgress: Human-readable log lines for the operation sheet.
    public func leave(
        cask: BrewCask,
        forceQuitRunning: Bool = false,
        onProgress: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> CaskLeaveResult {
        var messages: [String] = []

        let appPaths = try appsToKeep(of: cask)

        let running = Self.runningApps(
            among: appPaths,
            runningPaths: runningAppPaths()
        )
        if !running.isEmpty {
            if forceQuitRunning {
                onProgress("Force-quitting: \(running.joined(separator: ", "))…")
                await Self.quitApps(at: appPaths)
                try Task.checkCancellation()
                // Re-check after quit attempt.
                let stillRunning = Self.runningApps(
                    among: appPaths,
                    runningPaths: runningAppPaths()
                )
                if !stillRunning.isEmpty {
                    throw CaskLeaveError.appsRunning(stillRunning)
                }
                messages.append("Force-quit: \(running.joined(separator: ", "))")
            } else {
                throw CaskLeaveError.appsRunning(running)
            }
        }

        let stagingRoot = stagingParent
            .appendingPathComponent("pare-leave-\(cask.token)-\(UUID().uuidString)", isDirectory: true)

        onProgress("Staging \(appPaths.count) app(s) for \(cask.token)…")
        let pairs: [(original: URL, staged: URL)]
        do {
            pairs = try Self.stageApps(
                appPaths: appPaths,
                stagingRoot: stagingRoot,
                fileManager: fileManager
            )
        } catch let error as CaskLeaveError {
            try? fileManager.removeItem(at: stagingRoot)
            throw error
        }

        for pair in pairs {
            onProgress("Staged \(pair.original.lastPathComponent)")
            messages.append("Staged \(pair.original.path)")
        }

        guard !Task.isCancelled else {
            try? fileManager.removeItem(at: stagingRoot)
            throw CancellationError()
        }

        // Opened while Pare copied, or another copy: nothing has moved yet, so only the copies go.
        if cask.sendsSignals, let app = cask.appToQuit(among: runningApps.runningApps()) {
            try? fileManager.removeItem(at: stagingRoot)
            throw CaskLeaveError.quitFirst(app.name)
        }

        onProgress("Running brew uninstall --cask \(cask.token) (no zap)…")
        do {
            try await uninstall(cask.token)
            messages.append("brew uninstall --cask \(cask.token)")
        } catch {
            // Attempt to restore from stage even if uninstall failed.
            onProgress("Uninstall failed — restoring staged apps…")
            do {
                try Self.restoreApps(pairs: pairs, fileManager: fileManager)
            } catch CaskLeaveError.restoreFailed(let path, let message) {
                // The staged copies stay: they may be all that is left.
                throw CaskLeaveError.restoreFailed(path: path, message: "\(message) Homebrew: \(error.localizedDescription)")
            }
            try? fileManager.removeItem(at: stagingRoot)
            throw CaskLeaveError.uninstallFailed(message: error.localizedDescription)
        }

        onProgress("Restoring app(s) to original locations…")
        do {
            try Self.restoreApps(pairs: pairs, fileManager: fileManager)
        } catch let error as CaskLeaveError {
            // Keep stagingRoot — it may be the only remaining copy of the app.
            onProgress("Restore failed. Staged copy kept at: \(stagingRoot.path)")
            throw error
        }

        try? fileManager.removeItem(at: stagingRoot)

        let preserved = pairs.map(\.original.path)
        for path in preserved {
            onProgress("Preserved \(path)")
            messages.append("Preserved \(path)")
        }
        onProgress("Left Homebrew: \(cask.token). App remains installed.")
        messages.append("Left Homebrew: \(cask.token)")

        return CaskLeaveResult(
            token: cask.token,
            preservedAppPaths: preserved,
            messages: messages
        )
    }

    // MARK: - Private

    @MainActor
    private static func quitApps(at paths: [URL]) async {
        let targets = Set(paths.map { $0.standardizedFileURL.path })
        let apps = NSWorkspace.shared.runningApplications.filter { app in
            guard let path = app.bundleURL?.standardizedFileURL.path else { return false }
            return targets.contains(path)
        }
        for app in apps {
            app.terminate()
        }
        // Brief wait for graceful quit.
        try? await Task.sleep(nanoseconds: 800_000_000)
        guard !Task.isCancelled else { return }
        for app in apps where !app.isTerminated {
            app.forceTerminate()
        }
        try? await Task.sleep(nanoseconds: 300_000_000)
    }
}
