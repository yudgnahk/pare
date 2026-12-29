import Foundation
import PareCore

/// A heavy app the health card offers to tick, with what is known about it, never advice.
struct QuitSuggestion: Identifiable, Equatable, Sendable {
    let id: ProcessID
    let name: String
    let icon: ProcessIconSource
    /// "quiet 47 min" or "CPU 6.6%"; nil before CPU is measured.
    let evidence: String?
    let memoryText: String
    let isSelected: Bool

    init(_ node: ProcessNode, isSelected: Bool) {
        id = node.id
        name = node.name
        icon = .make(name: node.name, executablePath: node.executablePath, parentPath: nil)
        evidence = ProcessFormat.quiet(node.branchQuietSeconds)
            ?? node.branchCPUPercent.map { "CPU " + ProcessFormat.cpu($0) }
        memoryText = ProcessFormat.memory(node.branchFootprintBytes)
        self.isSelected = isSelected
    }
}

/// Which top-level apps are worth offering when memory is short.
enum QuitSuggestions {
    static let limit = 3
    static let minFootprintBytes: UInt64 = 500 << 20

    /// Quiet ones first, longest first, then the heaviest. `eligibility` is the published one: missing means no.
    static func pick(in tree: ProcessTree, eligibility: [ProcessID: ProcessQuitEligibility]) -> [ProcessID] {
        let apps = tree.roots.filter { node in
            eligibility[node.id] == .allowed && node.branchFootprintBytes >= minFootprintBytes
                && node.executablePath.flatMap(ProcessQuitPolicy.outermostAppPath) != nil
        }
        let ranked = apps.sorted { lhs, rhs in
            let (left, right) = (quietSeconds(lhs), quietSeconds(rhs))
            if left != right { return left > right }
            if lhs.branchFootprintBytes != rhs.branchFootprintBytes { return lhs.branchFootprintBytes > rhs.branchFootprintBytes }
            return lhs.id < rhs.id
        }
        return ranked.prefix(limit).map(\.id)
    }

    /// The offered ones that are still running at the top level and may still be quit, in the same order.
    static func held(
        _ ids: [ProcessID], in tree: ProcessTree, eligibility: [ProcessID: ProcessQuitEligibility]
    ) -> [ProcessID] {
        let roots = Set(tree.roots.map(\.id))
        return ids.filter { roots.contains($0) && eligibility[$0] == .allowed }
    }

    /// Zero until the quiet time is long enough to be shown.
    private static func quietSeconds(_ node: ProcessNode) -> Double {
        guard let seconds = node.branchQuietSeconds, seconds >= ProcessFormat.minQuietSeconds else { return 0 }
        return seconds
    }
}
