import Foundation

/// What a search or a pick leaves on screen; for display only, because quit checks need the whole tree.
public struct ProcessSearchResult: Sendable, Equatable {
    /// Matches and their ancestors, in the order they had.
    public let roots: [ProcessNode]
    public let matches: Set<ProcessID>
    /// Rows to show opened so every match can be seen.
    public let opened: Set<ProcessID>
    /// Branch memory of the matches, a match inside a match counted once.
    public let matchedFootprintBytes: UInt64
}

/// Finds processes by name, executable name or Paseo project; arguments are not kept, so they cannot be searched.
public enum ProcessSearch {
    /// Only `ids` and their ancestors; a picked process with others under it is opened too, so none is hidden.
    public static func picking(_ ids: Set<ProcessID>, in tree: ProcessTree) -> ProcessSearchResult {
        var found = Found()
        let roots = tree.roots.compactMap { pick($0, ids: ids, insideMatch: false, found: &found) }
        return ProcessSearchResult(roots: roots, matches: found.matches, opened: found.opened, matchedFootprintBytes: found.bytes)
    }

    /// Matches keep their whole subtree, closed.
    public static func filter(_ tree: ProcessTree, query: String) -> ProcessSearchResult {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else {
            return ProcessSearchResult(roots: tree.roots, matches: [], opened: [], matchedFootprintBytes: 0)
        }
        var found = Found()
        let roots = tree.roots.compactMap { visit($0, words: words, insideMatch: false, found: &found) }
        return ProcessSearchResult(roots: roots, matches: found.matches, opened: found.opened, matchedFootprintBytes: found.bytes)
    }

    private struct Found {
        var matches: Set<ProcessID> = []
        var opened: Set<ProcessID> = []
        var bytes: UInt64 = 0
    }

    /// The node as shown, or nil when neither it nor anything under it matches.
    private static func visit(_ node: ProcessNode, words: [String], insideMatch: Bool, found: inout Found) -> ProcessNode? {
        let isMatch = matches(node, words: words)
        if isMatch {
            found.matches.insert(node.id)
            if !insideMatch { found.bytes += node.branchFootprintBytes }
        }
        let kept = node.children.compactMap { visit($0, words: words, insideMatch: insideMatch || isMatch, found: &found) }
        if isMatch { return node }
        guard !kept.isEmpty else { return nil }
        if !insideMatch { found.opened.insert(node.id) }
        return node.replacingChildren(kept)
    }

    private static func pick(_ node: ProcessNode, ids: Set<ProcessID>, insideMatch: Bool, found: inout Found) -> ProcessNode? {
        let isMatch = ids.contains(node.id)
        if isMatch {
            found.matches.insert(node.id)
            if !insideMatch { found.bytes += node.branchFootprintBytes }
        }
        let kept = node.children.compactMap { pick($0, ids: ids, insideMatch: insideMatch || isMatch, found: &found) }
        guard !kept.isEmpty else { return isMatch ? node : nil }
        found.opened.insert(node.id)
        return node.replacingChildren(kept)
    }

    private static func matches(_ node: ProcessNode, words: [String]) -> Bool {
        let fields = [node.name, node.executableName, node.paseoAgent?.projectName].compactMap { $0 }
        return words.allSatisfy { word in
            fields.contains { $0.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }
}
