import Foundation

public enum ProcessSort: Sendable, Equatable {
    case memory, cpu
}

/// Reorders the siblings of every level by branch value; no process is added, dropped or moved to another parent.
public enum ProcessTreeSorter {
    /// Processes listed in `order` keep their place; new ones follow them on their level, sorted.
    public static func sorted(_ tree: ProcessTree, by sort: ProcessSort, keeping order: [ProcessID: Int]? = nil) -> ProcessTree {
        ProcessTree(roots: level(tree.roots, by: sort, keeping: order ?? [:]))
    }

    private static func level(_ nodes: [ProcessNode], by sort: ProcessSort, keeping order: [ProcessID: Int]) -> [ProcessNode] {
        nodes
            .map { $0.replacingChildren(level($0.children, by: sort, keeping: order)) }
            .sorted { lhs, rhs in
                switch (order[lhs.id], order[rhs.id]) {
                case let (left?, right?) where left != right: return left < right
                case (_?, nil): return true
                case (nil, _?): return false
                default: return precedes(lhs, rhs, by: sort)
                }
            }
    }

    private static func precedes(_ lhs: ProcessNode, _ rhs: ProcessNode, by sort: ProcessSort) -> Bool {
        if sort == .cpu {
            // A branch with no reading yet goes last, so a list with none is in memory order.
            let left = lhs.branchCPUPercent ?? -1, right = rhs.branchCPUPercent ?? -1
            if left != right { return left > right }
        }
        let left = ProcessTreeBuilder.sortKey(lhs.branchFootprintBytes)
        let right = ProcessTreeBuilder.sortKey(rhs.branchFootprintBytes)
        if left != right { return left > right }
        return lhs.id < rhs.id
    }
}

extension ProcessNode {
    /// The same process with other children; branch totals keep describing the whole subtree.
    func replacingChildren(_ children: [ProcessNode]) -> ProcessNode {
        ProcessNode(
            id: id,
            name: name,
            executableName: executableName,
            executablePath: executablePath,
            footprintBytes: footprintBytes,
            residentBytes: residentBytes,
            cpuPercent: cpuPercent,
            branchFootprintBytes: branchFootprintBytes,
            branchResidentBytes: branchResidentBytes,
            branchCPUPercent: branchCPUPercent,
            descendantCount: descendantCount,
            branchQuietSeconds: branchQuietSeconds,
            paseoAgent: paseoAgent,
            children: children
        )
    }
}
