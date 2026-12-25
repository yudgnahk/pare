import Foundation

/// The "grew since last scan" text: the few largest names on screen, all of them in the tooltip.
public struct GrowthLine: Equatable, Sendable {
    public static let maxNames = 3

    /// One grown path; `id` joins the paths of one owner into one name.
    public struct Item: Equatable, Sendable {
        public let id: String
        public let name: String
        public let grewBy: Int64
        public let isNew: Bool

        public init(id: String, name: String, grewBy: Int64, isNew: Bool) {
            self.id = id
            self.name = name
            self.grewBy = grewBy
            self.isNew = isNew
        }
    }

    public let text: String
    /// Every name, one per line.
    public let details: String

    /// Nil when nothing grew.
    public init?(items: [Item]) {
        let parts = Self.merged(items).map { item in
            let size = ScanReportPresenter.formatBytes(item.grewBy)
            return "\(item.name) " + (item.isNew ? "new \(size)" : "+\(size)")
        }
        guard !parts.isEmpty else { return nil }
        let rest = parts.count - Self.maxNames
        text = "Grew since last scan: " + parts.prefix(Self.maxNames).joined(separator: ", ")
            + (rest > 0 ? " and \(rest) more" : "")
        details = parts.joined(separator: "\n")
    }

    /// Largest first; new only when all of an owner's paths are.
    private static func merged(_ items: [Item]) -> [Item] {
        Dictionary(grouping: items, by: \.id)
            .map { id, members in
                Item(
                    id: id, name: members[0].name, grewBy: members.reduce(0) { $0 + $1.grewBy },
                    isNew: members.allSatisfy(\.isNew)
                )
            }
            .sorted { $0.grewBy != $1.grewBy ? $0.grewBy > $1.grewBy : $0.id < $1.id }
    }
}
