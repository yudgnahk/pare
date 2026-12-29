import Foundation

extension DiagnosticDigest {
    /// Apps named in the folded row's second line before "+N".
    static let maxNamedApps = 4

    /// Every deleted-files holder as one row: apps are named, macOS processes are left to a restart.
    static func holderRow(for entries: [Entry]) -> Row? {
        guard !entries.isEmpty else { return nil }
        let apps = entries.filter { $0.holder?.isSystem == false }
        let systemBytes = entries.filter { $0.holder?.isSystem == true }.reduce(0) { $0 + $1.finding.sizeBytes }
        let detail = entries.map(\.finding.reason).joined(separator: "\n")
        guard !apps.isEmpty else {
            return holderRow(
                title: "Restart your Mac to free space", bytes: systemBytes,
                secondLine: "macOS holds deleted files open.", button: nil, detail: detail, count: entries.count
            )
        }
        let names = apps.compactMap(\.holder?.displayName).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        let named = names.prefix(maxNamedApps).joined(separator: ", ")
        let rest = names.count > maxNamedApps ? " +\(names.count - maxNamedApps)" : ""
        let verb = names.count == 1 ? "holds" : "hold"
        let restart = systemBytes > 0 ? " \(ScanReportPresenter.formatBytes(systemBytes)) more needs a Mac restart." : ""
        return holderRow(
            title: names.count == 1 ? "Restart \(named) to free space" : "Restart \(names.count) apps to free space",
            bytes: apps.reduce(0) { $0 + $1.finding.sizeBytes },
            secondLine: "\(named)\(rest) \(verb) deleted files.\(restart)",
            button: .showProcesses(pids: Array(Set(apps.flatMap { $0.holder?.pids ?? [] })).sorted()),
            detail: detail, count: entries.count
        )
    }

    private static func holderRow(
        title: String, bytes: Int64, secondLine: String, button: DiagnosticAction?, detail: String, count: Int
    ) -> Row {
        Row(
            id: "deleted-files-holders", kind: .deletedOpenFiles, tier: .fixNow, title: title,
            fact: ScanReportPresenter.formatBytes(bytes), secondLine: secondLine, tag: nil, button: button,
            opensDetail: false, detail: detail, sizeBytes: bytes, isSizeComplete: true, count: count
        )
    }
}
