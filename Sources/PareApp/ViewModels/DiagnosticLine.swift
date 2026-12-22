import Foundation
import PareCore

/// One explain-only diagnostic as a display line; never selectable and never part of a reclaimable total.
struct DiagnosticLine: Identifiable, Equatable {
    let id: String
    let headline: String
    let action: String
    let sizeBytes: Int64
    /// The rule's full reason, for the tooltip.
    var detail = ""
    /// The one place the line's button opens; nil = no button.
    var button: DiagnosticAction?

    /// Diagnostics with an explain-only action, largest first; deleted-files holders fold into one line.
    static func lines(from findings: [ScanFinding]) -> [DiagnosticLine] {
        DiagnosticNote.notes(from: findings)
            .compactMap(line(from:))
            .sorted { $0.sizeBytes != $1.sizeBytes ? $0.sizeBytes > $1.sizeBytes : $0.id < $1.id }
    }

    private static func line(from note: DiagnosticNote) -> DiagnosticLine? {
        guard let action = note.action else { return nil }
        let headline = note.headline.hasSuffix(".") ? String(note.headline.dropLast()) : note.headline
        return DiagnosticLine(
            id: note.id, headline: headline, action: action, sizeBytes: note.sizeBytes, detail: note.detail, button: note.button
        )
    }
}
