import Foundation

/// What Homebrew still says about an app that is gone.
public enum CaskRecordState: Sendable, Equatable {
    /// Homebrew doesn't list it.
    case none
    /// Only the record is left, and removing it can't delete anything else.
    case removable(token: String)
    /// Listed, but `brew uninstall` could delete more than the record.
    case listed(token: String)
}

public enum CaskRecordError: Error, LocalizedError, Equatable {
    case changed
    case stillListed

    public var errorDescription: String? {
        switch self {
        case .changed: return "Something changed, so Homebrew's record stays."
        case .stillListed: return "Homebrew did not remove its record."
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
    private let readCasks: @Sendable () async throws -> [BrewCask]

    public init(runner: BrewRunner = .shared, readCasks: (@Sendable () async throws -> [BrewCask])? = nil) {
        self.runner = runner
        self.readCasks = readCasks ?? { try await BrewInventory(runner: runner).scan().casks }
    }

    public func state(forRemovedApp path: String) async throws -> CaskRecordState {
        guard let cask = try await readCasks().first(where: { Self.cask($0, installed: path) }) else { return .none }
        let isOnlyARecord = cask.isOrphaned && !cask.hasReturned && !cask.removesLaunchItems
            && EntryPresence(path: path) == .missing
        return isOnlyARecord ? .removable(token: cask.token) : .listed(token: cask.token)
    }

    public func removeRecord(token: String, forRemovedApp path: String) async throws {
        guard try await state(forRemovedApp: path) == .removable(token: token) else { throw CaskRecordError.changed }
        // The read above takes a second or two, long enough for Undo to bring the app back.
        guard EntryPresence(path: path) == .missing else { throw CaskRecordError.changed }
        _ = try await runner.run(["uninstall", "--cask", token])
        if try await readCasks().contains(where: { $0.token == token }) { throw CaskRecordError.stillListed }
    }

    /// Without paths from Homebrew only the name can match, and such a cask is never `isOrphaned`.
    private static func cask(_ cask: BrewCask, installed path: String) -> Bool {
        guard cask.installedAppPaths.isEmpty else {
            return cask.installedAppPaths.contains { $0.caseInsensitiveCompare(path) == .orderedSame }
        }
        return cask.installedAppNames.contains((path as NSString).lastPathComponent)
    }
}
