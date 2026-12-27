import Foundation
import PareCore

/// What the last sample and the user decided; `ProcessScreenModel` is drawn from it.
struct ProcessScreenInputs {
    var loadState: LoadState = .idle
    var vitals: SystemVitalsReading?
    var history = VitalsHistory()
    var volume: VolumeUsage?
    var sampledAt = Date()
    var canOpenPaseo = false

    /// The whole latest tree, unfiltered: the only one a quit check may read.
    private(set) var tree: ProcessTree = .empty
    private(set) var eligibility: [ProcessID: ProcessQuitEligibility] = [:]
    /// The same processes in screen order, for display only.
    private(set) var ordered: ProcessTree = .empty
    private(set) var macOS: MacOSProcessSplit = .empty
    /// The processes `macOS` leaves, in an order of their own because some moved up a level.
    private(set) var listed: ProcessTree = .empty
    /// The user's choice, for the session.
    private(set) var showsMacOS = false
    private(set) var sort: ProcessSort = .memory
    private(set) var query = ""
    /// Processes another page asked to show; never together with a query.
    private(set) var focus: ProcessFocus?
    private(set) var kinds: [ProcessKindTotal] = []
    private(set) var copies = ManyCopiesDisclosure()
    /// Apps the health card offers to tick, in chip order.
    private(set) var suggested: [ProcessID] = []

    var expanded: Set<ProcessID> = []
    /// Rows the user opened or closed while the list is filtered; `expanded` comes back untouched after it.
    private var searchToggled: Set<ProcessID> = []

    var selection: Set<ProcessID> = []
    var quitRequest: ProcessQuitRequest?
    var forceQuitRequest: ProcessQuitRequest?
    var quitting: ProcessQuitProgress?
    /// Under an open force-quit question it already holds what the first quit did.
    var quitResult: ProcessQuitResult?

    var isSearching: Bool { query.contains { !$0.isWhitespace } }
    var isFiltered: Bool { isSearching || focus != nil }
    /// A search or a focus looks through macOS's processes too.
    var hidesMacOS: Bool { !isFiltered && !showsMacOS }

    /// Nil when the whole list is shown.
    var searchResult: ProcessSearchResult? {
        if let focus { return ProcessSearch.picking(focus.ids(in: ordered), in: ordered) }
        return isSearching ? ProcessSearch.filter(ordered, query: query) : nil
    }

    var health: SystemHealth {
        SystemHealth.make(vitals: vitals, volume: volume, tree: tree, history: history)
    }

    var copiesMatter: Bool { ManyCopiesDisclosure.matters(health: health, kinds: kinds) }

    func openRows(in found: ProcessSearchResult?) -> Set<ProcessID> {
        found.map { $0.opened.symmetricDifference(searchToggled) } ?? expanded
    }

    func toggling(_ id: ProcessID) -> ProcessScreenInputs {
        var next = self
        if isFiltered {
            next.searchToggled = searchToggled.symmetricDifference([id])
        } else {
            next.expanded = expanded.symmetricDifference([id])
        }
        return next
    }

    /// Ends a focus: the user asked for something else.
    func searching(_ query: String) -> ProcessScreenInputs {
        var next = self
        next.query = query
        next.focus = nil
        next.searchToggled = []
        return next
    }

    func focusing(on focus: ProcessFocus) -> ProcessScreenInputs {
        var next = searching("")
        next.focus = focus
        return next
    }

    /// Changes only which rows are drawn, never what is ticked or may be quit.
    func togglingMacOS() -> ProcessScreenInputs {
        var next = self
        next.showsMacOS.toggle()
        return next
    }

    func togglingCopies() -> ProcessScreenInputs {
        var next = self
        next.copies = copies.toggled(whileItMatters: copiesMatter)
        return next
    }

    /// The user asked for this order, so it applies at once, frozen or not.
    func sorted(by sort: ProcessSort) -> ProcessScreenInputs {
        var next = self
        next.sort = sort
        next.arrange(keepingOrder: false)
        return next
    }

    /// Both lists are kept in order, so showing or hiding macOS never reorders the other rows.
    private mutating func arrange(keepingOrder: Bool) {
        ordered = ProcessTreeSorter.sorted(tree, by: sort, keeping: keepingOrder ? ordered.places : nil)
        listed = ProcessTreeSorter.sorted(ProcessTree(roots: macOS.roots), by: sort, keeping: keepingOrder ? listed.places : nil)
    }

    /// A new sample: drops what left the tree and every tick or quit target that is no longer allowed.
    func taking(
        _ tree: ProcessTree, eligibility: [ProcessID: ProcessQuitEligibility], keepingOrder: Bool
    ) -> ProcessScreenInputs {
        var next = self
        next.tree = tree
        // The chips stand above the rows: another line of them would move every row, like the order.
        if !keepingOrder || self.tree.roots.isEmpty { next.kinds = ProcessKindSummary.top(in: tree) }
        next.focus = focus?.checked()
        next.eligibility = eligibility
        next.macOS = MacOSProcessSplit(tree, eligibility: eligibility)
        next.arrange(keepingOrder: keepingOrder)
        next.expanded = expanded.filter { eligibility[$0] != nil }
        next.searchToggled = searchToggled.filter { eligibility[$0] != nil }
        next.selection = selection.filter { eligibility[$0] == .allowed }
        // Opening moves the rows down, so never while the user is aiming at one.
        if !keepingOrder { next.copies = copies.sampled(matters: next.copiesMatter) }
        // A result keeps the card as it was too; the first list is never held.
        let isHeld = !self.tree.roots.isEmpty && (keepingOrder || quitting != nil || quitResult != nil)
        next.suggested = next.suggestions(isHeld: isHeld)
        return next.droppingLostTargets()
    }

    /// Held chips are never added to or reordered, but one that may no longer be quit leaves at once.
    private func suggestions(isHeld: Bool) -> [ProcessID] {
        if isHeld { return QuitSuggestions.held(suggested, in: tree, eligibility: eligibility) }
        return health.isAboutMemory ? QuitSuggestions.pick(in: tree, eligibility: eligibility) : []
    }
}

extension ProcessTree {
    /// Parents before their children, in tree order.
    func forEachNode(_ visit: (ProcessNode) -> Void) {
        func walk(_ nodes: [ProcessNode]) {
            for node in nodes {
                visit(node)
                walk(node.children)
            }
        }
        walk(roots)
    }

    /// Position of every process, top to bottom.
    var places: [ProcessID: Int] {
        var places: [ProcessID: Int] = [:]
        forEachNode { places[$0.id] = places.count }
        return places
    }

    /// Branch memory of `ids`, counting one inside another once.
    func branchFootprint(of ids: Set<ProcessID>) -> UInt64 { branchTotal(of: ids, \.branchFootprintBytes) }

    func branchResident(of ids: Set<ProcessID>) -> UInt64 { branchTotal(of: ids, \.branchResidentBytes) }

    private func branchTotal(of ids: Set<ProcessID>, _ bytes: KeyPath<ProcessNode, UInt64>) -> UInt64 {
        func total(_ nodes: [ProcessNode]) -> UInt64 {
            nodes.reduce(0) { sum, node in
                sum + (ids.contains(node.id) ? node[keyPath: bytes] : total(node.children))
            }
        }
        return ids.isEmpty ? 0 : total(roots)
    }

    func node(_ id: ProcessID) -> ProcessNode? {
        func find(_ nodes: [ProcessNode]) -> ProcessNode? {
            for node in nodes {
                if node.id == id { return node }
                if let found = find(node.children) { return found }
            }
            return nil
        }
        return find(roots)
    }
}
