import Foundation

/// Uninstalls one app; `AppUninstaller` in production.
public protocol AppUninstalling: Sendable {
    func uninstall(app: InstalledApp, leftovers: [AppLeftover], otherCopyPaths: [String]) async throws -> AppUninstallResult
}

extension AppUninstaller: AppUninstalling {}

public struct AppUninstallRequest: Sendable {
    public let app: InstalledApp
    public let leftovers: [AppLeftover]
    public let otherCopyPaths: [String]
}

/// What happened to one app of a batch.
public struct AppUninstallOutcome: Identifiable, Sendable {
    public enum Status: Sendable {
        case finished(AppUninstallResult)
        case refused(String)
    }

    public let app: InstalledApp
    public let status: Status

    public init(app: InstalledApp, status: Status) {
        self.app = app
        self.status = status
    }

    public var id: String { app.id }

    public var result: AppUninstallResult? {
        if case .finished(let result) = status { return result }
        return nil
    }

    public var isAppRemoved: Bool { result?.trashed.contains(app.path) ?? false }

    /// Ticked leftovers that stayed, each with its reason.
    public var kept: [AppUninstallSkip] {
        guard let result else { return [] }
        return (result.skipped + result.failed).filter { $0.path != app.path }
    }

    public var isClean: Bool { isAppRemoved && kept.isEmpty && result?.undoSaveError == nil }

    public var message: String {
        switch status {
        case .refused(let reason):
            return reason
        case .finished(let result):
            guard isAppRemoved else { return result.failed.first?.reason ?? "Could not be moved to Trash" }
            if result.undoSaveError != nil { return "Moved to Trash, but Undo could not be saved" }
            return kept.isEmpty ? "Moved to Trash" : "Moved to Trash · \(kept.count) kept"
        }
    }
}

/// Totals for one finished batch.
public struct UninstallSummary: Sendable, Equatable {
    public let appCount: Int
    public let trashedItems: Int
    public let problems: Int
    public let undoSaved: Bool

    public init(_ outcomes: [AppUninstallOutcome]) {
        appCount = outcomes.count
        trashedItems = outcomes.reduce(0) { $0 + ($1.result?.trashed.count ?? 0) }
        problems = outcomes.reduce(0) { $0 + $1.kept.count + ($1.isAppRemoved ? 0 : 1) }
        undoSaved = outcomes.allSatisfy { $0.result?.undoSaveError == nil }
    }

    /// A single clean uninstall needs no result list.
    public var needsReport: Bool { appCount > 1 || problems > 0 || !undoSaved }
}

/// Uninstalls apps one after another; a refused app never stops the rest.
public struct UninstallBatchRunner: Sendable {
    private let uninstaller: any AppUninstalling

    public init(uninstaller: any AppUninstalling = AppUninstaller()) {
        self.uninstaller = uninstaller
    }

    public func run(
        _ requests: [AppUninstallRequest],
        onOutcome: @Sendable (AppUninstallOutcome) async -> Void = { _ in }
    ) async -> [AppUninstallOutcome] {
        var outcomes: [AppUninstallOutcome] = []
        for request in requests {
            let outcome = AppUninstallOutcome(app: request.app, status: await status(of: request))
            outcomes.append(outcome)
            await onOutcome(outcome)
        }
        return outcomes
    }

    private func status(of request: AppUninstallRequest) async -> AppUninstallOutcome.Status {
        do {
            return .finished(try await uninstaller.uninstall(
                app: request.app, leftovers: request.leftovers, otherCopyPaths: request.otherCopyPaths
            ))
        } catch {
            return .refused(error.localizedDescription)
        }
    }
}
