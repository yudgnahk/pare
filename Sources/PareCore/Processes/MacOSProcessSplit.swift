import Foundation

/// What macOS's own processes use together, each counted once by its own numbers.
public struct MacOSProcessUsage: Sendable, Equatable {
    public struct Busy: Sendable, Equatable {
        public let name: String
        public let cpuPercent: Double

        public init(name: String, cpuPercent: Double) {
            self.name = name
            self.cpuPercent = cpuPercent
        }
    }

    public let processCount: Int
    public let footprintBytes: UInt64
    /// Nil until a second sample.
    public let cpuPercent: Double?
    /// The busiest one from `ProcessHolders.minCPUPercent`.
    public let busiest: Busy?

    public init(processCount: Int, footprintBytes: UInt64, cpuPercent: Double?, busiest: Busy?) {
        self.processCount = processCount
        self.footprintBytes = footprintBytes
        self.cpuPercent = cpuPercent
        self.busiest = busiest
    }

    init(_ nodes: [ProcessNode]) {
        let busy = nodes.compactMap { node in
            node.cpuPercent.flatMap { $0 >= ProcessHolders.minCPUPercent ? (id: node.id, name: node.name, cpu: $0) : nil }
        }
        self.init(
            processCount: nodes.count,
            footprintBytes: nodes.reduce(0) { $0 + $1.footprintBytes },
            cpuPercent: ProcessCPUUsage.sum(nodes.map(\.cpuPercent)),
            busiest: busy.max { ($0.cpu, $1.id) < ($1.cpu, $0.id) }.map { Busy(name: $0.name, cpuPercent: $0.cpu) }
        )
    }
}

/// The process list without macOS's own processes; for display only, because quit checks need the whole tree.
public struct MacOSProcessSplit: Sendable, Equatable {
    /// Everything else, under its nearest ancestor that is left or at the top; totals still describe the whole branch.
    public let roots: [ProcessNode]
    public let usage: MacOSProcessUsage
    /// Per process in `roots`: how many macOS processes its branch counts, when there are any.
    public let hiddenBelow: [ProcessID: Int]

    public static let empty = MacOSProcessSplit(.empty, eligibility: [:])

    /// Only what the quit policy calls part of macOS leaves, and not Apple's apps; an unknown or unjudged process stays.
    public init(_ tree: ProcessTree, eligibility: [ProcessID: ProcessQuitEligibility]) {
        var found = Found()
        roots = tree.roots.flatMap { Self.lift($0, eligibility: eligibility, found: &found).kept }
        usage = MacOSProcessUsage(found.macOS)
        hiddenBelow = found.hiddenBelow
    }

    private struct Found {
        var macOS: [ProcessNode] = []
        var hiddenBelow: [ProcessID: Int] = [:]
    }

    /// The node itself, or what is left under it when it is part of macOS.
    private static func lift(
        _ node: ProcessNode, eligibility: [ProcessID: ProcessQuitEligibility], found: inout Found
    ) -> (kept: [ProcessNode], hidden: Int) {
        var kept: [ProcessNode] = []
        var hidden = 0
        for child in node.children {
            let below = lift(child, eligibility: eligibility, found: &found)
            kept += below.kept
            hidden += below.hidden
        }
        if eligibility[node.id] == .blocked(.systemProcess), !ProcessPolicy.isBundledApp(path: node.executablePath ?? "") {
            found.macOS.append(node)
            return (kept, hidden + 1)
        }
        guard hidden > 0 else { return ([node], 0) }
        found.hiddenBelow[node.id] = hidden
        return ([node.replacingChildren(kept)], hidden)
    }
}
