import Foundation
import PareCore

/// What a Quit or Force Quit question is about to act on.
struct ProcessQuitRequest: Identifiable, Equatable {
    struct Target: Equatable {
        let id: ProcessID
        let name: String
    }

    let id: UUID
    let targets: [Target]
    /// Branch memory of the targets, counting a ticked child of a ticked parent once.
    let memoryBytes: UInt64
    /// The same branches' resident memory; it also counts shared pages, so it can exceed `memoryBytes`.
    let residentBytes: UInt64
    /// A target has processes under it, which its memory counts.
    let hasChildren: Bool

    /// Pass `id` to change an open question without asking it again.
    init(id: UUID = UUID(), targets: [Target], memoryBytes: UInt64, residentBytes: UInt64, hasChildren: Bool = false) {
        self.id = id
        self.targets = targets
        self.memoryBytes = memoryBytes
        self.residentBytes = residentBytes
        self.hasChildren = hasChildren
    }
}

/// An answered question while its processes are closing.
struct ProcessQuitProgress: Equatable {
    let targets: [ProcessQuitRequest.Target]
    let isForced: Bool

    /// How long the processes get to close before they count as still running.
    var waitSeconds: UInt64 { isForced ? 2 : 5 }
}

/// Why a process the user agreed to quit is not gone.
enum ProcessQuitProblem: Equatable {
    case stillRunning
    case changed
    case blocked(ProcessQuitBlock)
    case notAskedFirst
    case refusedByMacOS
    /// It left before the question was answered, so nothing was sent to it.
    case leftBefore

    func text(for name: String) -> String {
        switch self {
        case .stillRunning: return "\(name) is still running."
        case .changed: return "\(name) changed while you decided. Check it again."
        case .blocked(let block): return "\(name): \(block.reason)"
        case .notAskedFirst: return "\(name) was not asked to quit first."
        case .refusedByMacOS: return "macOS refused to quit \(name)."
        case .leftBefore: return "\(name) is no longer running."
        }
    }

    /// Nil when the process was signalled or is already gone.
    init?(_ outcome: ProcessQuitOutcome) {
        switch outcome {
        case .signalled, .gone: return nil
        case .changed: self = .changed
        case .blocked(let block): self = .blocked(block)
        case .notAskedFirst: self = .notAskedFirst
        case .failed: self = .refusedByMacOS
        }
    }

    /// Nil when the process may still be quit; a missing eligibility means it left the tree.
    init?(losing eligibility: ProcessQuitEligibility?) {
        switch eligibility {
        case .allowed: return nil
        case .blocked(let block): self = .blocked(block)
        case .viaPaseo: self = .blocked(.paseo)
        case nil: self = .leftBefore
        }
    }
}

/// How the last answered question ended, one entry per process; a force quit updates the entries of the quit before it.
struct ProcessQuitResult: Equatable {
    struct Entry: Equatable {
        let target: ProcessQuitRequest.Target
        /// Nil: it quit.
        let problem: ProcessQuitProblem?
    }

    private(set) var entries: [Entry] = []
    /// Measured by the Memory meter; nil when it did not drop.
    private(set) var freedBytes: UInt64?
    /// Why nothing was sent at all.
    private(set) var refusal: String?

    var quitNames: [String] { entries.filter { $0.problem == nil }.map(\.target.name) }

    var problems: [String] {
        [refusal].compactMap { $0 } + entries.compactMap { entry in entry.problem?.text(for: entry.target.name) }
    }

    func adding(_ new: [Entry], freedBytes freed: UInt64? = nil) -> ProcessQuitResult {
        let ids = Set(new.map(\.target.id))
        var next = self
        next.entries = entries.filter { !ids.contains($0.target.id) } + new
        next.refusal = nil
        if let freed, new.contains(where: { $0.problem == nil }) { next.freedBytes = (freedBytes ?? 0) + freed }
        return next
    }

    func refused(_ reason: String) -> ProcessQuitResult {
        var next = self
        next.refusal = reason
        return next
    }

    /// A process without an outcome counts as still running: never report a quit nobody confirmed.
    static func entries(
        _ targets: [ProcessQuitRequest.Target], outcomes: [ProcessID: ProcessQuitOutcome], survivors: Set<ProcessID>
    ) -> [Entry] {
        targets.map { target in
            guard let outcome = outcomes[target.id], !survivors.contains(target.id) else {
                return Entry(target: target, problem: .stillRunning)
            }
            return Entry(target: target, problem: ProcessQuitProblem(outcome))
        }
    }

    /// The drop of the Memory meter between two readings; nil when unread or not a drop.
    static func freed(from before: UInt64?, to after: UInt64?) -> UInt64? {
        guard let before, let after, before > after else { return nil }
        return before - after
    }
}
