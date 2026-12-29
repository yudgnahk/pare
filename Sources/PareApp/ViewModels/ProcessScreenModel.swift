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
    /// Without the macOS processes the list hides, so it agrees with the rows.
    let listedCount: Int
    let kinds: [ProcessKindTotal]
    let showsCopies: Bool
    /// Empty unless memory is short.
    let suggestions: [QuitSuggestion]
    let scale: ProcessBarScale
    let sort: ProcessSort
    /// Nil when the whole list is shown.
    let search: Search?
    /// What another page asked to show, in one line; nil without such a request.
    let focusText: String?
    /// Why a filtered list has no rows.
    let emptyText: String?
    let rows: [ProcessRowModel]
    /// Nil while the list is filtered, because a filter finds macOS's processes too.
    let macOSLine: ProcessMacOSLine?
    let selectedBytes: UInt64
    /// Something is ticked or a quit question is open, so every row shows its checkbox or lock.
    let isSelecting: Bool
    /// Nil hides the floating bar.
    let quitBar: ProcessQuitBarModel.State?
    /// The row with the keyboard focus in each window whose list has it.
    private(set) var focusedRows: [UUID: ProcessID] = [:]
    /// The windows whose keyboard is on the macOS line.
    private(set) var focusedMacOSLines: Set<UUID> = []

    init(_ inputs: ProcessScreenInputs = ProcessScreenInputs()) {
        let tree = inputs.tree
        let found = inputs.searchResult
        let scale = ProcessBarScale(tree: tree, physicalBytes: inputs.vitals?.memoryTotalBytes)
        loadState = inputs.loadState
        health = inputs.health
        vitals = inputs.vitals
        history = inputs.history
        processCount = tree.processCount
        kinds = inputs.kinds
        showsCopies = inputs.copies.isOpen
        suggestions = inputs.suggested.compactMap { id in
            tree.roots.first { $0.id == id }.map { QuitSuggestion($0, isSelected: inputs.selection.contains(id)) }
        }
        self.scale = scale
        sort = inputs.sort
        search = found.map { Search(matchCount: $0.matches.count, footprintBytes: $0.matchedFootprintBytes) }
        focusText = inputs.focus?.line(found: found?.matches.count ?? 0)
        emptyText = inputs.emptyText(for: found)
        let hidesMacOS = inputs.hidesMacOS
        listedCount = tree.processCount - (hidesMacOS ? inputs.macOS.usage.processCount : 0)
        macOSLine = inputs.isFiltered ? nil : ProcessMacOSLine(inputs.macOS.usage, isShown: inputs.showsMacOS)
        let quitTargets = inputs.quitTargets
        let roots = found?.roots ?? (hidesMacOS ? inputs.listed : inputs.ordered).roots
        rows = ProcessRow.flatten(roots, expanded: inputs.openRows(in: found)).map { row in
            ProcessRowModel(
                row,
                eligibility: inputs.eligibility[row.id],
                isSelected: inputs.selection.contains(row.id),
                isQuitTarget: quitTargets.contains(row.id),
                isSearchContext: found.map { $0.opened.contains(row.id) && !$0.matches.contains(row.id) } ?? false,
                canOpenPaseo: inputs.canOpenPaseo,
                hiddenBelow: hidesMacOS ? inputs.macOS.hiddenBelow[row.id] ?? 0 : 0,
                scale: scale,
                now: inputs.sampledAt
            )
        }
        selectedBytes = tree.branchFootprint(of: inputs.selection)
        isSelecting = !inputs.selection.isEmpty || inputs.isAsking
        quitBar = inputs.quitBar
    }

    /// Formats nothing again: only the rings change.
    func ringing(_ focus: [UUID: ProcessRowFocus]) -> ProcessScreenModel {
        var next = self
        next.focusedRows = focus.compactMapValues { focus in
            focus.isActive && !focus.isOnMacOSLine ? rows.first { $0.id == focus.row }?.id : nil
        }
        next.focusedMacOSLines = Set(focus.filter { macOSLine != nil && $0.value.isActive && $0.value.isOnMacOSLine }.keys)
        return next
    }

    /// False when the health card would have no number to show.
    var hasReadings: Bool {
        vitals?.memoryUsedBytes != nil || vitals?.cpuPercent != nil || vitals?.swapUsedBytes != nil
    }

    /// "19 processes" as listed, or "3 of 51 · 351 MB" while the list is filtered.
    var countText: String {
        guard let search else { return ProcessFormat.processes(listedCount) }
        let count = "\(search.matchCount) of \(processCount)"
        return search.matchCount == 0 ? count : count + " · " + ProcessFormat.memory(search.footprintBytes)
    }
}

private extension ProcessScreenInputs {
    func emptyText(for found: ProcessSearchResult?) -> String? {
        guard let found, found.matches.isEmpty else { return nil }
        if let focus { return focus.emptyText(found: 0) }
        return "No process named “\(query.trimmingCharacters(in: .whitespacesAndNewlines))”."
    }
}
