import Foundation
import PareCore

/// Everything the Processes tab draws, assigned once per sample or user action.
struct ProcessScreenModel: Equatable {
    struct Search: Equatable {
        let matchCount: Int
        /// Branch memory of the matches, a match inside a match counted once.
        let footprintBytes: UInt64
    }

    let loadState: LoadState
    let health: SystemHealth
    let vitals: SystemVitalsReading?
    let history: VitalsHistory
    /// Of the whole tree, whatever the search shows.
    let processCount: Int
    let kinds: [ProcessKindTotal]
    let scale: ProcessBarScale
    let sort: ProcessSort
    /// Nil without a query.
    let search: Search?
    let rows: [ProcessRowModel]
    let selectedBytes: UInt64
    /// Something is ticked or a quit question is open, so every row shows its checkbox or lock.
    let isSelecting: Bool

    init(_ inputs: ProcessScreenInputs = ProcessScreenInputs()) {
        let tree = inputs.tree
        let found = inputs.searchResult
        let scale = ProcessBarScale(tree: tree, physicalBytes: inputs.vitals?.memoryTotalBytes)
        loadState = inputs.loadState
        health = SystemHealth.make(vitals: inputs.vitals, volume: inputs.volume, tree: tree, history: inputs.history)
        vitals = inputs.vitals
        history = inputs.history
        processCount = tree.processCount
        kinds = ProcessKindSummary.top(in: tree)
        self.scale = scale
        sort = inputs.sort
        search = found.map { Search(matchCount: $0.matches.count, footprintBytes: $0.matchedFootprintBytes) }
        rows = ProcessRow.flatten(found?.roots ?? inputs.ordered.roots, expanded: inputs.openRows(in: found)).map { row in
            ProcessRowModel(
                row,
                eligibility: inputs.eligibility[row.id],
                isSelected: inputs.selection.contains(row.id),
                isSearchContext: found?.opened.contains(row.id) ?? false,
                canOpenPaseo: inputs.canOpenPaseo,
                scale: scale,
                now: inputs.sampledAt
            )
        }
        selectedBytes = tree.branchFootprint(of: inputs.selection)
        isSelecting = !inputs.selection.isEmpty || inputs.quitRequest != nil || inputs.forceQuitRequest != nil
    }

    /// False when the health card would have no number to show.
    var hasReadings: Bool {
        vitals?.memoryUsedBytes != nil || vitals?.cpuPercent != nil || vitals?.swapUsedBytes != nil
    }

    /// "19 processes", or "3 of 51 · 351 MB" while searching.
    var countText: String {
        guard let search else { return "\(processCount) processes" }
        return "\(search.matchCount) of \(processCount) · \(ProcessFormat.memory(search.footprintBytes))"
    }
}
