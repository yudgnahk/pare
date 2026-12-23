import Foundation

/// One result-card line for items kept because their browser or Xcode was running, so the user knows what to quit.
public enum RunningAppSkipSummary {

    private static let quittable = ScanPolicy.browserStores.map { (name: $0.name, holder: $0.openHolder) }
        + [(name: "Xcode", holder: XcodeActivity.appRunning.openHolder)]

    /// The app behind a holder `message` names, without its "quit it first" part.
    static func appName(forHolder holder: String) -> String? {
        quittable.first { $0.holder == holder }?.name ?? (holder == XcodeActivity.buildRunning.openHolder ? "an Xcode build" : nil)
    }

    /// Whether `message` already accounts for this item.
    public static func covers(_ item: CleanupSkippedItem) -> Bool {
        guard case .inUse(_, let holder) = item.error else { return false }
        return appName(forHolder: holder) != nil
    }

    public static func message(for skipped: [CleanupSkippedItem]) -> String? {
        let holders = skipped.compactMap { item -> String? in
            guard case .inUse(_, let holder) = item.error else { return nil }
            return holder
        }
        let apps = quittable.filter { holders.contains($0.holder) }
        let build = XcodeActivity.buildRunning.openHolder
        let steps = (apps.isEmpty ? [] : ["quit " + apps.map(\.name).joined(separator: " and ")])
            + (holders.contains(build) ? ["let the Xcode build finish"] : [])
        guard !steps.isEmpty else { return nil }
        let explained = Set(apps.map(\.holder) + [build])
        let count = holders.filter(explained.contains).count
        let amount = count == skipped.count ? "\(count)" : "\(count) of \(skipped.count)"
        return "\(amount) item\(skipped.count == 1 ? "" : "s") skipped: \(steps.joined(separator: " and ")) first."
    }
}
