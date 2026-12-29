import Combine
import Foundation
import PareCore

/// What "Needs your attention" draws from one scan: the digest, and which `Open <app>` buttons have an app to open.
struct AttentionContent: Equatable {
    static let empty = AttentionContent(digest: DiagnosticDigest.make(from: []), missingApps: [])

    let digest: DiagnosticDigest
    /// Bundle IDs of `openApp` buttons whose app is not installed; looked up once per scan.
    let missingApps: Set<String>

    static func make(from findings: [ScanFinding], isInstalled: (String) -> Bool) -> AttentionContent {
        let digest = DiagnosticDigest.make(from: findings)
        let rows = digest.rows + digest.fixNow + digest.groups.flatMap(\.rows)
        let bundleIDs = Set(rows.compactMap { row -> String? in
            if case .openApp(let bundleID, _) = row.button { return bundleID }
            return nil
        })
        return AttentionContent(digest: digest, missingApps: bundleIDs.filter { !isInstalled($0) })
    }

    /// The row's button; nil when it would open an app that is not there.
    func button(for row: DiagnosticDigest.Row) -> DiagnosticAction? {
        if case .openApp(let bundleID, _) = row.button, missingApps.contains(bundleID) { return nil }
        return row.button
    }

    /// One line under the detail screen's title; nil when nothing is listed.
    var facts: String? {
        let count = digest.itemCount
        guard count > 0 else { return nil }
        return "\(count == 1 ? "1 item" : "\(count) items") · Pare changes nothing here"
    }

    /// VoiceOver name of the header link.
    var showAllLabel: String? {
        digest.showAllCount.map { "Show all \($0) items needing attention" }
    }

    /// The group that starts open: the largest.
    var defaultOpenGroupID: String? { digest.groups.first?.id }

    /// Groups shown open: the user's choice, or the largest when none of it is left after a newer scan.
    func openGroupIDs(chosen: Set<String>?) -> Set<String> {
        let ids = Set(digest.groups.map(\.id))
        if let chosen, chosen.isEmpty || !chosen.isDisjoint(with: ids) { return chosen.intersection(ids) }
        return Set([defaultOpenGroupID].compactMap { $0 })
    }

    /// The full reasons and the advice, so nothing the short row leaves out is lost.
    static func tooltip(for row: DiagnosticDigest.Row) -> String {
        guard let second = row.secondLine, !row.detail.contains(second) else { return row.detail }
        return row.detail.isEmpty ? second : "\(row.detail)\n\(second)"
    }

    /// The command a row offers to copy, shown beside it so the user reads it first.
    static func command(of row: DiagnosticDigest.Row) -> String? {
        if case .copyCommand(let command) = row.button { return command }
        return nil
    }

    /// The command as its own line; nil when the second line already spells it out.
    static func commandLine(of row: DiagnosticDigest.Row) -> String? {
        command(of: row).flatMap { row.secondLine?.contains("`\($0)`") == true ? nil : $0 }
    }

    /// "Restart 4 apps to free space, 1.1 GB".
    static func spokenLabel(for row: DiagnosticDigest.Row) -> String {
        [row.title, row.tag, row.fact].compactMap { $0 }.joined(separator: ", ")
    }
}

/// Which `Copy Command` button reads "Copied" right now.
@MainActor
final class AttentionCopyFeedback: ObservableObject {
    static let shownSeconds: Double = 2
    static let announcement = "Command copied"

    @Published private(set) var copiedRowID: String?
    private let shownNanoseconds: UInt64
    private let announce: @MainActor (String) -> Void
    private var reset: Task<Void, Never>?

    init(seconds: Double = AttentionCopyFeedback.shownSeconds, announce: @escaping @MainActor (String) -> Void = { TaskAnnouncer.post($0) }) {
        shownNanoseconds = UInt64(seconds * 1_000_000_000)
        self.announce = announce
    }

    func show(rowID: String) {
        reset?.cancel()
        copiedRowID = rowID
        announce(Self.announcement)
        reset = Task { [weak self, shownNanoseconds] in
            try? await Task.sleep(nanoseconds: shownNanoseconds)
            guard !Task.isCancelled else { return }
            self?.copiedRowID = nil
        }
    }
}
