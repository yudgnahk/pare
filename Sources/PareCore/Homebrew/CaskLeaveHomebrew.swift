import Foundation

/// Errors raised while detaching a cask from Homebrew without deleting the app.
public enum CaskLeaveError: Error, LocalizedError, Equatable {
    case cannotKeepApp(token: String)
    /// Homebrew has another version or other apps under this token than the list showed.
    case caskChanged(token: String)
    case cannotReadCask(token: String)
    case appsRunning([String])
    /// The user chose not to force quit these.
    case forceQuitDeclined([String])
    /// Survived the force quit, or opened again.
    case stillOpen([String])
    /// Homebrew would end this app with a signal; it can be another copy.
    case quitFirst(String)
    /// These programs run from the apps right before `brew uninstall`: an app opened during the copy, or a helper that stays.
    case partsRunning([String])
    /// The process list could not be read, so nobody knows whether these apps are open.
    case cannotCheckOpen([String])
    case stageFailed(path: String, message: String)
    case uninstallFailed(message: String)
    case restoreFailed(path: String, message: String)

    public var errorDescription: String? {
        switch self {
        case .cannotKeepApp(let token):
            return "Pare can't find everything \(token) installed, so leaving Homebrew could delete it. Nothing was changed."
        case .caskChanged(let token):
            return "Homebrew changed \(token) after Pare listed it. Pare left everything as it is. Close this and try again."
        case .cannotReadCask(let token):
            return "Pare could not ask Homebrew about \(token) again. Nothing was changed."
        case .appsRunning(let names):
            let list = names.joined(separator: ", ")
            return "Quit \(list) before leaving Homebrew, or let Pare quit it."
        case .forceQuitDeclined(let names), .stillOpen(let names):
            return "\(names.joined(separator: ", ")) \(names.count == 1 ? "is" : "are") still open. Nothing was changed."
        case .quitFirst(let name):
            return "Quit \(name) first."
        case .partsRunning(let names):
            let them = names.count == 1 ? "it" : "them"
            return "Still running from the app: \(names.joined(separator: ", ")). Quit \(them) and try again. Nothing was changed."
        case .cannotCheckOpen(let names):
            let verb = names.count == 1 ? "is" : "are"
            return "Pare could not check whether \(names.joined(separator: ", ")) \(verb) open. Nothing was changed."
        case .stageFailed(let path, let message):
            return "Could not stage \(path): \(message)"
        case .uninstallFailed(let message):
            return "Homebrew uninstall failed: \(message)"
        case .restoreFailed(let path, let message):
            return "Could not restore \(path): \(message)"
        }
    }
}

public struct CaskLeaveResult: Sendable, Equatable {
    public let token: String
    public let preservedAppPaths: [String]
    public let messages: [String]

    public init(token: String, preservedAppPaths: [String], messages: [String]) {
        self.token = token
        self.preservedAppPaths = preservedAppPaths
        self.messages = messages
    }
}

/// Detaches a cask but keeps its apps: stage them, `brew uninstall --cask` (never `--zap`), restore them.
/// Refuses unless every app of the cask was found, because `brew uninstall` deletes what is not staged.
public struct CaskLeaveHomebrew {

    public static let defaultApplicationSearchPaths: [String] = [
        "/Applications",
        "\(NSHomeDirectory())/Applications"
    ]

    /// macOS empties the temporary folder; after a crash this may hold the only copy of an app.
    public static let stagingFolder = PareStorage.homeDirectory.appending(path: "leaving", directoryHint: .isDirectory)

    public typealias UninstallRunner = @Sendable (String) async throws -> Void
    /// Gets the names of the apps that did not quit; true only when the user agrees to lose their unsaved changes.
    public typealias ForceQuitPrompt = @Sendable ([String]) async -> Bool
    public typealias Sleep = @Sendable (UInt64) async throws -> Void

    private let applicationSearchPaths: [String]
    private let fileManager: FileManager
    private let uninstall: UninstallRunner
    let runningApps: any RunningAppsProviding
    /// The second look before `brew uninstall`; unlike the app list it can say "unknown".
    let runningExecutables: any RunningExecutablesProviding
    let quitter: any OpenAppQuitting
    let sleep: Sleep
    let records: CaskRecordReader
    private let stagingParent: URL

    /// Production initializer — uses `BrewRunner` and `NSWorkspace`.
    public init(
        applicationSearchPaths: [String] = CaskLeaveHomebrew.defaultApplicationSearchPaths,
        fileManager: FileManager = .default,
        quitter: any OpenAppQuitting
    ) {
        self.applicationSearchPaths = applicationSearchPaths
        self.fileManager = fileManager
        self.stagingParent = Self.stagingFolder
        self.uninstall = { token in
            _ = try await BrewRunner.shared.run(["uninstall", "--cask", token])
        }
        self.runningApps = WorkspaceRunningAppsProvider()
        self.runningExecutables = LibprocRunningExecutablesProvider()
        self.quitter = quitter
        self.sleep = { try await Task.sleep(nanoseconds: $0) }
        self.records = .live
    }

    /// Testable initializer with injectable dependencies; without `runningExecutables` the app list is asked twice.
    public init(
        applicationSearchPaths: [String],
        fileManager: FileManager,
        uninstall: @escaping UninstallRunner,
        records: CaskRecordReader,
        runningApps: any RunningAppsProviding,
        runningExecutables: (any RunningExecutablesProviding)? = nil,
        quitter: any OpenAppQuitting,
        sleep: @escaping Sleep = { try await Task.sleep(nanoseconds: $0) }
    ) {
        self.applicationSearchPaths = applicationSearchPaths
        self.fileManager = fileManager
        self.stagingParent = fileManager.temporaryDirectory
        self.uninstall = uninstall
        self.records = records
        self.runningApps = runningApps
        self.runningExecutables = runningExecutables ?? OpenAppExecutables(apps: runningApps)
        self.quitter = quitter
        self.sleep = sleep
    }

    // MARK: - Path helpers (pure / testable)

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

    /// Detaches `cask` from Homebrew; `quitRunning` asks its open apps to quit first, otherwise they refuse it.
    public func leave(
        cask: BrewCask,
        quitRunning: Bool = false,
        confirmForceQuit: @escaping ForceQuitPrompt = { _ in false },
        onProgress: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> CaskLeaveResult {
        var messages: [String] = []

        let appPaths = try appsToKeep(of: cask)

        if quitRunning {
            messages += try await quitOpenApps(at: appPaths, confirmForceQuit: confirmForceQuit, onProgress: onProgress)
        } else {
            let running = Self.runningApps(among: appPaths, runningPaths: runningApps.runningApps().compactMap { $0.bundleURL?.path })
            guard running.isEmpty else { throw CaskLeaveError.appsRunning(running) }
        }

        onProgress("Asking Homebrew about \(cask.token) again…")
        let record = try await confirmRecord(of: cask)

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
        if record.cask.sendsSignals, let app = record.cask.appToQuit(among: runningApps.runningApps()) {
            try? fileManager.removeItem(at: stagingRoot)
            throw CaskLeaveError.quitFirst(app.name)
        }
        // Looked at again by path: `brew uninstall` would delete the app under whatever runs from it.
        let openRefusal = await refusalBeforeUninstall(of: appPaths)
        if let refusal = openRefusal ?? refusalForChange(since: record) {
            try? fileManager.removeItem(at: stagingRoot)
            throw refusal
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
}
