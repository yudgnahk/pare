import Foundation

/// What Homebrew still says about an app that is gone.
public enum CaskRecordState: Sendable, Equatable {
    /// Homebrew doesn't list it.
    case none
    /// Only the record is left, and removing it deletes no other file.
    case removable(token: String, removesLoginItem: Bool = false)
    /// Listed, but `brew uninstall` could delete more than the record.
    case listed(token: String)
}

public enum CaskRecordError: Error, LocalizedError, Equatable {
    case changed
    case stillListed
    /// Homebrew would close this app, which is another copy or another product.
    case appRunning(String)

    public var errorDescription: String? {
        switch self {
        case .changed: return "Something changed, so Homebrew's record stays."
        case .stillListed: return "Homebrew did not remove its record."
        case .appRunning(let name): return "Quit \(name) first."
        }
    }
}

public protocol CaskRecordCleaning: Sendable {
    func state(forRemovedApp path: String) async throws -> CaskRecordState
    /// Reads everything again right before acting; throws when more than the record would go.
    func removeRecord(token: String, forRemovedApp path: String) async throws
}

/// Removes the record of a cask whose apps are all gone, by the install receipt and the disk.
public struct CaskRecordCleaner: CaskRecordCleaning {
    private let runner: BrewRunner
    private let runningApps: any RunningAppsProviding
    private let activity: HomebrewActivity
    private let readCasks: @Sendable () async throws -> [BrewCask]

    public init(
        runner: BrewRunner = .shared, runningApps: any RunningAppsProviding = WorkspaceRunningAppsProvider(),
        activity: HomebrewActivity = .shared,
        readCasks: (@Sendable () async throws -> [BrewCask])? = nil
    ) {
        self.runner = runner
        self.runningApps = runningApps
        self.activity = activity
        self.readCasks = readCasks ?? { try await BrewInventory(runner: runner).scan().casks }
    }

    public func state(forRemovedApp path: String) async throws -> CaskRecordState {
        guard let cask = try await listedCask(forRemovedApp: path) else { return .none }
        return Self.isOnlyARecord(cask, of: path)
            ? .removable(token: cask.token, removesLoginItem: cask.removesLoginItems) : .listed(token: cask.token)
    }

    public func removeRecord(token: String, forRemovedApp path: String) async throws {
        let listed = try await listedCask(forRemovedApp: path)
        // From here on no Restore may bring the app back before Homebrew is done.
        let operation = activity.beginOperation {}
        defer { activity.end(operation) }
        // Checked after that read, which takes long enough for Undo to bring the app back.
        guard let cask = listed, cask.token == token, Self.isOnlyARecord(cask, of: path) else { throw CaskRecordError.changed }
        if let app = cask.appToQuit(among: runningApps.runningApps()) { throw CaskRecordError.appRunning(app.name) }
        _ = try await runner.run(["uninstall", "--cask", token])
        if try await readCasks().contains(where: { $0.token == token }) { throw CaskRecordError.stillListed }
    }

    private func listedCask(forRemovedApp path: String) async throws -> BrewCask? {
        try await readCasks().first { Self.cask($0, installed: path) }
    }

    private static func isOnlyARecord(_ cask: BrewCask, of path: String) -> Bool {
        cask.removesOnlyRecord && EntryPresence(path: path) == .missing
    }

    /// Without paths from Homebrew only the name can match, and such a cask is never `isOrphaned`.
    private static func cask(_ cask: BrewCask, installed path: String) -> Bool {
        guard cask.installedAppPaths.isEmpty else {
            return cask.installedAppPaths.contains { $0.caseInsensitiveCompare(path) == .orderedSame }
        }
        return cask.installedAppNames.contains((path as NSString).lastPathComponent)
    }
}
