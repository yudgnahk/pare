import Foundation

/// One result-card line for items kept because their browser was running, so the user knows what to quit.
public enum BrowserSkipSummary {

    public static func message(for skipped: [CleanupSkippedItem]) -> String? {
        let holders = skipped.compactMap { item -> String? in
            guard case .inUse(_, let holder) = item.error else { return nil }
            return holder
        }
        let stores = ScanPolicy.browserStores.filter { holders.contains($0.openHolder) }
        guard !stores.isEmpty else { return nil }
        let openHolders = Set(stores.map(\.openHolder))
        let count = holders.filter(openHolders.contains).count
        let amount = count == skipped.count ? "\(count)" : "\(count) of \(skipped.count)"
        let names = stores.map(\.name).joined(separator: " and ")
        return "\(amount) item\(skipped.count == 1 ? "" : "s") skipped: quit \(names) first."
    }
}
