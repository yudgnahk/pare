import Foundation
import PareCore

/// One line saying why some items stayed, with those items behind it.
struct SkipReasonLine: Identifiable, Equatable, Sendable {
    let text: String
    let count: Int
    /// The first few; `count` has the full number.
    let items: [CleanupSkipGroup.Item]

    var id: String { text }
    var hiddenCount: Int { max(0, count - items.count) }
    /// Under the listed items; nil when all of them are listed.
    var moreText: String? { hiddenCount > 0 ? "and \(hiddenCount) more" : nil }

    init(text: String, count: Int, items: [CleanupSkipGroup.Item]) {
        self.text = text
        self.count = count
        self.items = items
    }

    init(group: CleanupSkipGroup) {
        self.init(text: group.line, count: group.count, items: group.items)
    }

    /// Right after a clean: an item the "quit Chrome first" or symbolic-link line explains is not counted again below it.
    static func lines(after skipped: [CleanupSkippedItem]) -> [SkipReasonLine] {
        // An unfinished delete has its own line on the card.
        let stayed = skipped.filter { CleanupSkipReason($0.error) != nil }
        let quitFirst = RunningAppSkipSummary.message(for: stayed).map { text in
            line(text, for: stayed.filter(RunningAppSkipSummary.covers))
        }
        let linked = SymlinkSkipSummary.message(for: stayed).map { text in
            line(text, for: stayed.filter(SymlinkSkipSummary.covers))
        }
        let rest = stayed.filter { item in
            !(quitFirst != nil && RunningAppSkipSummary.covers(item)) && !(linked != nil && SymlinkSkipSummary.covers(item))
        }
        return [quitFirst, linked].compactMap { $0 } + CleanupSkipGroup.groups(for: rest).map(SkipReasonLine.init(group:))
    }

    private static func line(_ text: String, for items: [CleanupSkippedItem]) -> SkipReasonLine {
        SkipReasonLine(
            text: text, count: items.count, items: items.prefix(CleanupSkipGroup.itemLimit).map { .init(path: $0.path) }
        )
    }
}
