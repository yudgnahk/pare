import Foundation

/// What a search leaves on screen; for display only, because quit checks need the whole tree.
public struct ProcessSearchResult: Sendable, Equatable {
    /// Matches and their ancestors, in the order they had; a match keeps its whole subtree.
    public let roots: [ProcessNode]
    public let matches: Set<ProcessID>
    /// Ancestors to show opened.
    public let opened: Set<ProcessID>
    /// Branch memory of the matches, a match inside a match counted once.
    public let matchedFootprintBytes: UInt64
}

/// Finds processes by name, executable name or Paseo project; arguments are not kept, so they cannot be searched.
public enum ProcessSearch {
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

    private static func matches(_ node: ProcessNode, words: [String]) -> Bool {
        let fields = [node.name, node.executableName, node.paseoAgent?.projectName].compactMap { $0 }
        return words.allSatisfy { word in
            fields.contains { $0.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }
}
