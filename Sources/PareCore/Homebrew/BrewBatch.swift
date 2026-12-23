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
            return !state.outdated.contains { $0.name == target.token && $0.isFormula == target.isFormula }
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
    public let wasStopped: Bool
    public let isVerified: Bool

    /// - Parameters:
    ///   - exitedCleanly: Targets whose command exited 0; only used when `after` could not be read.
    public init(
        kind: BrewBatchKind, targets: [BrewTarget], exitedCleanly: Set<BrewTarget>,
        outdatedBefore: [BrewOutdatedPackage], after: BrewState?, wasStopped: Bool
    ) {
        let isDone = { (target: BrewTarget) in after.map { kind.isDone(target, in: $0) } ?? exitedCleanly.contains(target) }
        self.kind = kind
        done = targets.filter(isDone)
        notDone = targets.filter { !isDone($0) }
        self.wasStopped = wasStopped
        isVerified = after != nil
        alsoDone = kind == .upgrade && after != nil
            ? outdatedBefore.map(\.target).filter { !targets.contains($0) && isDone($0) }
            : []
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
