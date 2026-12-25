import Foundation

/// Uninstalls one app; `AppUninstaller` in production.
public protocol AppUninstalling: Sendable {
    func uninstall(app: InstalledApp, leftovers: [AppLeftover], otherCopyPaths: [String]) async throws -> AppUninstallResult
    func cleanLeftovers(ofRemoved app: InstalledApp, leftovers: [AppLeftover], otherCopyPaths: [String]) async throws -> AppUninstallResult
}

extension AppUninstalling {
    public func cleanLeftovers(
        ofRemoved app: InstalledApp, leftovers: [AppLeftover], otherCopyPaths: [String]
    ) async throws -> AppUninstallResult {
        throw AppUninstallError.appMissing(app.name)
    }
}

extension AppUninstaller: AppUninstalling {}

public struct AppUninstallRequest: Sendable {
    public let app: InstalledApp
    /// The Review showed the app as gone, so only its leftovers are cleaned.
    public let isBundleGone: Bool
    public let leftovers: [AppLeftover]
    /// Listed leftovers that stay, for the result only.
    public let unticked: [AppLeftover]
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
    /// Why the app was refused, for offering the way out.
    public let refusal: AppUninstallError?
    /// The run was stopped before this app, so none of its checks ran.
    public let wasStopped: Bool
    private let unticked: [AppLeftover]

    public init(
        app: InstalledApp, status: Status, refusal: AppUninstallError? = nil, unticked: [AppLeftover] = [],
        wasStopped: Bool = false
    ) {
        self.refusal = refusal
        self.wasStopped = wasStopped
        self.app = app
        self.status = status
        self.unticked = unticked
    }

    public var id: String { app.id }

    public var result: AppUninstallResult? {
        if case .finished(let result) = status { return result }
        return nil
    }

    public var isAppRemoved: Bool { result.map { $0.bundleWasGone || $0.trashed.contains(app.path) } ?? false }

    /// Ticked leftovers that stayed, each with its reason.
    public var notRemoved: [AppUninstallSkip] {
        guard let result else { return [] }
        return (result.skipped + result.failed).filter { $0.path != app.path && $0.reason != AppUninstaller.goneReason }
    }

    /// Every listed leftover that stayed, ticked or not. An app that stayed keeps all its files, so its unticked ones don't count.
    public var kept: [AppUninstallSkip] {
        guard isAppRemoved else { return notRemoved }
        let folder = result?.emptiedFolder.map { AppUninstallSkip(path: $0, reason: AppUninstaller.emptyFolderReason) }
        return notRemoved + unticked.map { AppUninstallSkip(path: $0.path, reason: $0.note ?? "Kept by your choice") }
            + [folder].compactMap { $0 }
    }

    /// Everything ticked is gone; what the user left unticked is no problem.
    public var isClean: Bool { isAppRemoved && notRemoved.isEmpty && result?.undoSaveError == nil }

    public var message: String {
        switch status {
        case .refused(let reason):
            return reason
        case .finished(let result):
            guard isAppRemoved else { return result.failed.first?.reason ?? "Could not be moved to Trash" }
            let notes = [
                kept.isEmpty ? nil : "\(kept.count) item\(kept.count == 1 ? "" : "s") kept",
                result.undoSaveError == nil ? nil : "Undo could not be fully saved",
            ].compactMap { $0 }
            return ([Self.headline(result)] + notes).joined(separator: " · ")
        }
    }
}

extension AppUninstallOutcome {
    private static func headline(_ result: AppUninstallResult) -> String {
        guard result.bundleWasGone else { return "Moved to Trash" }
        return result.trashed.isEmpty ? "No leftovers moved" : "Leftovers moved to Trash"
    }
}

public struct UninstallSummary: Sendable, Equatable {
    public let appCount: Int
    public let trashedItems: Int
    public let problems: Int
    public let keptItems: Int
    public let undoSaved: Bool

    public init(_ outcomes: [AppUninstallOutcome]) {
        appCount = outcomes.count
        trashedItems = outcomes.reduce(0) { $0 + ($1.result?.trashed.count ?? 0) }
        problems = outcomes.reduce(0) { $0 + $1.notRemoved.count + ($1.isAppRemoved ? 0 : 1) }
        keptItems = outcomes.reduce(0) { $0 + $1.kept.count }
        undoSaved = outcomes.allSatisfy { $0.result?.undoSaveError == nil }
    }

    /// A single uninstall that left nothing behind needs no result list.
    public var needsReport: Bool { appCount > 1 || problems > 0 || keptItems > 0 || !undoSaved }

    /// Line under the title of the Result.
    public var undoLine: String {
        guard trashedItems > 0 else { return "Nothing was removed" }
        return undoSaved ? "Undo in History" : "Undo could not be fully saved"
    }
}

/// Uninstalls apps one after another; a refused app never stops the rest.
public struct UninstallBatchRunner: Sendable {
    private let uninstaller: any AppUninstalling

    public init(uninstaller: any AppUninstalling = AppUninstaller()) {
        self.uninstaller = uninstaller
    }

    public static let stoppedReason = "Stopped before this app. Nothing was removed."

    /// `shouldContinue` is asked before each app only: an app that has started always finishes.
    public func run(
        _ requests: [AppUninstallRequest],
        onOutcome: @Sendable (AppUninstallOutcome) async -> Void = { _ in },
        shouldContinue: @Sendable () -> Bool = { true }
    ) async -> [AppUninstallOutcome] {
        var outcomes: [AppUninstallOutcome] = []
        for request in requests {
            let outcome = shouldContinue() ? await outcome(of: request) : Self.stopped(request)
            outcomes.append(outcome)
            await onOutcome(outcome)
        }
        return outcomes
    }

    private static func stopped(_ request: AppUninstallRequest) -> AppUninstallOutcome {
        AppUninstallOutcome(
            app: request.app, status: .refused(stoppedReason), unticked: request.unticked, wasStopped: true
        )
    }

    private func outcome(of request: AppUninstallRequest) async -> AppUninstallOutcome {
        do {
            let result = request.isBundleGone
                ? try await uninstaller.cleanLeftovers(
                    ofRemoved: request.app, leftovers: request.leftovers, otherCopyPaths: request.otherCopyPaths
                )
                : try await uninstaller.uninstall(
                    app: request.app, leftovers: request.leftovers, otherCopyPaths: request.otherCopyPaths
                )
            return AppUninstallOutcome(app: request.app, status: .finished(result), unticked: request.unticked)
        } catch {
            return AppUninstallOutcome(
                app: request.app, status: .refused(error.localizedDescription),
                refusal: error as? AppUninstallError, unticked: request.unticked
            )
        }
    }
}
