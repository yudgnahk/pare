import Foundation

/// Collapses symlink-blocked skip rows into one line when a single symlinked ancestor (e.g. home) caused them.
public enum SymlinkSkipSummary {

    /// One line for the symlink-blocked skips sharing one symlinked ancestor (at least two), or nil.
    public static func message(
        for skipped: [CleanupSkippedItem],
        hasSymbolicLinkComponent: (String) -> Bool = ScanPolicy.hasSymbolicLinkComponent(atPath:)
    ) -> String? {
        let linked = skipped.filter(covers)
        guard let ancestor = sharedSymlinkedAncestor(
            of: linked.map(\.path),
            hasSymbolicLinkComponent: hasSymbolicLinkComponent
        ) else { return nil }
        let reason = "\(ancestor) is a symbolic link, and Pare never trashes through one."
        if linked.count == skipped.count {
            return "All \(skipped.count) items skipped: \(reason)"
        }
        return "\(linked.count) of \(skipped.count) items skipped: \(reason)"
    }

    /// Shallowest prefix shared by all `paths` that contains a symbolic link; needs at least two paths.
    static func sharedSymlinkedAncestor(
        of paths: [String],
        hasSymbolicLinkComponent: (String) -> Bool
    ) -> String? {
        guard paths.count >= 2 else { return nil }
        let componentLists = paths.map { URL(fileURLWithPath: $0).standardizedFileURL.pathComponents }
        guard let first = componentLists.first else { return nil }
        var prefix = URL(fileURLWithPath: "/")
        for (index, component) in first.enumerated() where index > 0 {
            guard componentLists.allSatisfy({ $0.count > index && $0[index] == component }) else { return nil }
            prefix = prefix.appendingPathComponent(component)
            if hasSymbolicLinkComponent(prefix.path) { return prefix.path }
        }
        return nil
    }

    /// Whether a non-nil `message` already accounts for this item.
    public static func covers(_ item: CleanupSkippedItem) -> Bool {
        if case .symbolicLinkBlocked = item.error { return true }
        return false
    }
}
