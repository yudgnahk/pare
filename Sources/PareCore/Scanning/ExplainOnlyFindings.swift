import Foundation

/// One row an explain-only rule could show, before the list is cut to the largest few.
struct ExplainOnlyCandidate {
    let url: URL
    let bytes: Int64
    var lastUsed: Date?
    /// First half of the reason; `action` follows it after a dash.
    let headline: String
    let action: String
    var isSizeComplete = true
    var brief: DiagnosticBrief?
    var button: DiagnosticAction?
}

enum ExplainOnlyFindings {
    /// Findings for the `limit` largest candidates, equal sizes by path; the last one says how many were left out.
    static func largest(_ candidates: [ExplainOnlyCandidate], limit: Int, rule: some ScanRule) -> [ScanFinding] {
        let sorted = candidates.sorted { ($0.bytes, $1.url.path) > ($1.bytes, $0.url.path) }
        let shown = sorted.prefix(limit)
        let hidden = sorted.count - shown.count
        return shown.enumerated().map { index, entry in
            let more = hidden > 0 && index == shown.count - 1 ? " (+\(hidden) more)" : ""
            return ScanFinding(
                category: rule.category,
                riskLevel: rule.riskLevel,
                reason: "\(entry.headline)\(more) — \(entry.action)",
                path: entry.url.path,
                sizeBytes: entry.bytes,
                lastUsed: entry.lastUsed,
                confidence: rule.confidence,
                annotations: [.explainOnly(action: entry.action)]
                    + (entry.button.map { [.noteAction($0)] } ?? []) + (entry.brief.map { [.brief($0)] } ?? []),
                isSizeComplete: entry.isSizeComplete
            )
        }
    }
}
