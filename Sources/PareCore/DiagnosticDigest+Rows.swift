import Foundation

extension DiagnosticDigest {
    /// One diagnostic finding with the annotations the digest reads.
    struct Entry {
        let finding: ScanFinding
        let brief: DiagnosticBrief?
        let holder: DeletedFilesHolder?
        let button: DiagnosticAction?
        let action: String?

        init(_ finding: ScanFinding) {
            var brief: DiagnosticBrief?
            var holder: DeletedFilesHolder?
            var button: DiagnosticAction?
            var action: String?
            for annotation in finding.annotations {
                switch annotation {
                case .brief(let value): brief = brief ?? value
                case .deletedFilesHolder(let value): holder = holder ?? value
                case .noteAction(let value): button = button ?? value
                case .explainOnly(let value): action = action ?? value
                case .workingSet, .regrew, .onlyDeviceBackup, .onlyEncryptedDeviceBackup, .holdsReportOnly: break
                }
            }
            self.finding = finding
            self.brief = brief
            self.holder = holder
            self.button = button
            self.action = action
        }

        /// A finding without a brief is shown with the problems, so it is never hidden in a fold.
        var tier: DiagnosticTier { holder == nil ? (brief?.kind.tier ?? .fixNow) : .fixNow }
    }

    static func detailRows(_ entries: [Entry]) -> [Row] {
        let holders = entries.filter { $0.holder != nil }
        return entries.filter { $0.holder == nil }.map(row(for:)) + (holderRow(for: holders).map { [$0] } ?? [])
    }

    /// As `detailRows`, with the findings of one kind folded into one row.
    static func summaryRows(_ entries: [Entry]) -> [Row] {
        let holders = entries.filter { $0.holder != nil }
        let others = entries.filter { $0.holder == nil }
        let unbriefed = others.filter { $0.brief == nil }.map(row(for:))
        let byKind = Dictionary(grouping: others.filter { $0.brief != nil }) { $0.brief?.kind }
        let folded = byKind.compactMap { kind, members in kind.map { foldedRow(kind: $0, members: members) } }
        return unbriefed + folded + (holderRow(for: holders).map { [$0] } ?? [])
    }

    static func makeGroups(_ entries: [Entry]) -> [Group] {
        Dictionary(grouping: entries) { $0.brief?.kind }
            .compactMap { kind, members -> Group? in
                guard let kind, let title = kind.groupTitle else { return nil }
                let bytes = members.reduce(0) { $0 + $1.finding.sizeBytes }
                let isComplete = members.allSatisfy(\.finding.isSizeComplete)
                return Group(
                    kind: kind, title: title, fact: sizeText(bytes, isComplete: isComplete),
                    sizeBytes: bytes, isSizeComplete: isComplete, rows: sorted(members.map(row(for:)))
                )
            }
            .sorted { ($1.sizeBytes, $0.kind.order) < ($0.sizeBytes, $1.kind.order) }
    }

    /// "N large items only you can remove", with the groups' total.
    static func foldedRow(for groups: [Group]) -> Row? {
        let count = groups.reduce(0) { $0 + $1.rows.count }
        guard count > 0 else { return nil }
        let bytes = groups.reduce(0) { $0 + $1.sizeBytes }
        let isComplete = groups.allSatisfy(\.isSizeComplete)
        return Row(
            id: "yours-to-remove", kind: nil, tier: .yoursToRemove,
            title: count == 1 ? "1 large item only you can remove" : "\(count) large items only you can remove",
            fact: sizeText(bytes, isComplete: isComplete), secondLine: nil, tag: nil, button: nil, opensDetail: true,
            detail: groups.map { "\($0.title) · \($0.rows.count)" }.joined(separator: ", "),
            sizeBytes: bytes, isSizeComplete: isComplete, count: count
        )
    }

    private static func row(for entry: Entry) -> Row {
        let finding = entry.finding
        guard let brief = entry.brief else { return unbriefedRow(for: entry) }
        return Row(
            id: "\(brief.kind.rawValue):\(finding.path)", kind: brief.kind, tier: brief.kind.tier,
            title: brief.title, fact: brief.fact, secondLine: brief.secondLine ?? entry.action, tag: brief.tag,
            button: entry.button, opensDetail: false, detail: finding.reason,
            sizeBytes: finding.sizeBytes, isSizeComplete: finding.isSizeComplete, count: 1
        )
    }

    /// Today's headline: the reason up to its dash, without a closing period.
    private static func unbriefedRow(for entry: Entry) -> Row {
        let finding = entry.finding
        let headline = finding.reason.components(separatedBy: " — ").first ?? finding.reason
        let hasSize = finding.sizeBytes > 0 || !finding.isSizeComplete
        return Row(
            id: "note:\(finding.path)", kind: nil, tier: .fixNow,
            title: headline.hasSuffix(".") ? String(headline.dropLast()) : headline,
            fact: hasSize ? sizeText(finding.sizeBytes, isComplete: finding.isSizeComplete) : nil,
            secondLine: entry.action, tag: nil, button: entry.button, opensDetail: false, detail: finding.reason,
            sizeBytes: finding.sizeBytes, isSizeComplete: finding.isSizeComplete, count: 1
        )
    }

    private static func foldedRow(kind: DiagnosticKind, members: [Entry]) -> Row {
        let rows = sorted(members.map(row(for:)))
        guard rows.count > 1, let largest = rows.first else { return rows[0] }
        let bytes = rows.reduce(0) { $0 + $1.sizeBytes }
        let isComplete = rows.allSatisfy(\.isSizeComplete)
        return Row(
            id: "fold:\(kind.rawValue)", kind: kind, tier: kind.tier,
            title: kind.foldedTitle(count: rows.count) ?? largest.title,
            fact: bytes > 0 || !isComplete ? sizeText(bytes, isComplete: isComplete) : nil,
            secondLine: nil, tag: nil, button: largest.button, opensDetail: false,
            detail: rows.map(\.detail).joined(separator: "\n"),
            sizeBytes: bytes, isSizeComplete: isComplete, count: rows.count
        )
    }
}
