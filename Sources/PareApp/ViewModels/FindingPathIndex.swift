import PareCore

/// Findings by path, as the list, the tray and a clean look them up.
enum FindingPathIndex {
    /// A note can sit on the same path as a row that may be cleaned; the note must not hide that row.
    static func make(_ findings: [ScanFinding]) -> [String: ScanFinding] {
        Dictionary(findings.map { ($0.path, $0) }, uniquingKeysWith: { earlier, later in
            later.category == .diagnostics && earlier.category != .diagnostics ? earlier : later
        })
    }
}
