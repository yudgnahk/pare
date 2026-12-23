import Foundation

/// One package a brew command names.
public struct BrewTarget: Sendable, Hashable {
    /// What the user sees; an app name when adopting.
    public let name: String
    public let token: String
    public let isFormula: Bool

    public init(name: String? = nil, token: String, isFormula: Bool) {
        self.name = name ?? token
        self.token = token
        self.isFormula = isFormula
    }
}

/// One brew command and the packages it acts on.
public struct BrewStep: Sendable, Equatable {
    public let arguments: [String]
    public let targets: [BrewTarget]

    public init(arguments: [String], targets: [BrewTarget]) {
        self.arguments = arguments
        self.targets = targets
    }

    public var command: [String] { arguments + targets.map(\.token) }

    /// The same command for the packages that are left, or nil when none is.
    public func limited(to remaining: Set<BrewTarget>) -> BrewStep? {
        let left = targets.filter(remaining.contains)
        return left.isEmpty ? nil : BrewStep(arguments: arguments, targets: left)
    }
}

/// sudo's complaint when a cask needs admin rights and there is no terminal to ask in.
public enum BrewPasswordFailure {
    public static func isShown(in line: String) -> Bool {
        line.contains("sudo:")
            && ["a password is required", "a terminal is required"].contains { line.contains($0) }
    }
}

public enum BrewBatchKind: Sendable, Equatable {
    case uninstall, upgrade, adopt

    var pastTense: String {
        switch self {
        case .uninstall: return "uninstalled"
        case .upgrade: return "upgraded"
        case .adopt: return "adopted"
        }
    }

    func isDone(_ target: BrewTarget, in state: BrewState) -> Bool {
        switch self {
        case .uninstall:
            return target.isFormula
                ? !state.formulae.contains { $0.name == target.token }
                : !state.casks.contains { $0.token == target.token }
        case .upgrade:
            // Homebrew also stops calling a cask outdated when its app is gone.
            return !state.outdated.contains { $0.name == target.token && $0.isFormula == target.isFormula }
                && (target.isFormula || state.casks.contains { $0.token == target.token })
        case .adopt:
            return state.casks.contains { $0.token == target.token }
        }
    }
}

/// What a batch really changed, read back from Homebrew instead of trusting exit codes.
public struct BrewBatchReport: Sendable, Equatable {
    public enum Outcome: Sendable, Equatable {
        case succeeded, partiallySucceeded, failed, stopped
    }

    public let kind: BrewBatchKind
    public let done: [BrewTarget]
    public let notDone: [BrewTarget]
    /// Outdated packages Homebrew upgraded along with the ones it was asked for.
    public let alsoDone: [BrewTarget]
    /// Casks the upgrade left without a working app.
    public let repairs: [CaskRepair]
    /// Casks that had no app before the upgrade either.
    public let goneBefore: [BrewTarget]
    /// Casks Homebrew calls current although their apps are the same files as before.
    public let alreadyNewest: [BrewTarget]
    public let wasStopped: Bool
    public let isVerified: Bool

    /// - Parameters:
    ///   - exitedCleanly: Targets whose command exited 0; only used when `after` could not be read.
    ///   - casksBefore: The casks as listed before the batch.
    ///   - appChanges: By cask token, what happened to its apps on disk; casks without known apps are left out.
    public init(
        kind: BrewBatchKind, targets: [BrewTarget], exitedCleanly: Set<BrewTarget>,
        outdatedBefore: [BrewOutdatedPackage], casksBefore: [BrewCask] = [], appChanges: [String: CaskAppChange] = [:],
        after: BrewState?, wasStopped: Bool
    ) {
        let changes = kind == .upgrade ? appChanges : [:]
        let repairs = kind == .upgrade
            ? Self.repairs(targets, before: casksBefore, after: after?.casks ?? casksBefore, changes: changes) : []
        let broken = Set(repairs.map(\.token))
        let orphaned = Set(casksBefore.filter { $0.isOrphaned && !$0.hasReturned }.map(\.token)).intersection(broken)
        let saysDone = { (target: BrewTarget) in
            (target.isFormula || !broken.contains(target.token))
                && (after.map { kind.isDone(target, in: $0) } ?? exitedCleanly.contains(target))
        }
        let isUntouched = { (target: BrewTarget) in !target.isFormula && changes[target.token] == .untouched }
        let isDone = { (target: BrewTarget) in saysDone(target) && !isUntouched(target) }
        self.repairs = repairs.filter { !orphaned.contains($0.token) }
        goneBefore = targets.filter { !$0.isFormula && orphaned.contains($0.token) }
        alreadyNewest = targets.filter { saysDone($0) && isUntouched($0) }
        self.kind = kind
        done = targets.filter(isDone)
        notDone = targets.filter { !isDone($0) }
        self.wasStopped = wasStopped
        isVerified = after != nil
        alsoDone = kind == .upgrade && after != nil
            ? outdatedBefore.map(\.target).filter { !targets.contains($0) && isDone($0) }
            : []
    }

    private static func repairs(
        _ targets: [BrewTarget], before: [BrewCask], after: [BrewCask], changes: [String: CaskAppChange]
    ) -> [CaskRepair] {
        targets.filter { !$0.isFormula }.compactMap { target in
            let known = before.first { $0.token == target.token }?.upgradeLeftovers ?? []
            let cask = after.first { $0.token == target.token }
            if let repair = cask.flatMap({ CaskRepair(cask: $0, leftoversBefore: known) }) { return repair }
            guard case .missing(let names) = changes[target.token] else { return nil }
            return CaskRepair(token: target.token, missing: names)
        }
    }

    public var outcome: Outcome {
        if notDone.isEmpty { return .succeeded }
        if wasStopped { return .stopped }
        return done.isEmpty ? .failed : .partiallySucceeded
    }

    /// One short line per fact.
    public var lines: [String] {
        let verb = kind.pastTense
        var lines = [(outcome == .stopped ? "Stopped. " : "") + headline]
        if !done.isEmpty, !notDone.isEmpty { lines.append("Not \(verb): \(Self.list(notDone)).") }
        if !alreadyNewest.isEmpty { lines.append("Homebrew has no newer version of \(Self.list(alreadyNewest)) yet.") }
        if !goneBefore.isEmpty { lines.append("App already gone: \(Self.list(goneBefore)). Use Clean up in Casks.") }
        if !alsoDone.isEmpty { lines.append("Also \(verb): \(Self.list(alsoDone)).") }
        if !isVerified { lines.append("Pare could not check the result.") }
        return lines
    }

    private var headline: String {
        let total = done.count + notDone.count
        if done.isEmpty { return "Nothing was \(kind.pastTense)." }
        if total == 1 { return "\(kind.pastTense.capitalized) \(done[0].name)." }
        return "\(kind.pastTense.capitalized) \(notDone.isEmpty ? "\(total)" : "\(done.count) of \(total)")."
    }

    private static func list(_ targets: [BrewTarget], limit: Int = 5) -> String {
        let shown = targets.prefix(limit).map(\.name).joined(separator: ", ")
        return targets.count > limit ? "\(shown) and \(targets.count - limit) more" : shown
    }
}
