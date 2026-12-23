import Foundation
import PareCore

/// Outcome of checking whether a Disk Analyzer entry may enter the cleanup review tray.
enum DiskReviewResolution {
    /// Entry matches or contains one or more scan findings; these are what get reviewed.
    case covered([ScanFinding])
    /// Entry sits inside a single larger finding; that finding, not the entry, should be reviewed.
    case insideFinding(ScanFinding)
    /// Everything inside the entry may be the user's only copy; those are added one by one, never through a parent.
    case holdsOnlyCopies
    /// A scan ran, but nothing at this path is a review candidate.
    case notCandidate
    /// No Smart Scan findings are available yet.
    case noScan
}

/// Maps a Disk Analyzer path onto the latest Smart Scan findings so only scan-covered
/// items can reach the cleanup review tray.
enum DiskReviewResolver {

    /// A possible only copy counts as covered only for its own entry. `.advanced` findings are excluded up front so they can never surface as covered or as
    /// the blocking finding for `.insideFinding` — CleanupEngine hard-blocks their deletion anyway.
    /// `isCaseSensitive` answers for the entry's volume; injected so tests need no case-sensitive volume.
    static func resolve(
        entryPath: String,
        findings: [ScanFinding],
        isCaseSensitive: (String) -> Bool = ScanPolicy.volumeSupportsCaseSensitiveNames(atPath:)
    ) -> DiskReviewResolution {
        guard !findings.isEmpty else { return .noScan }

        let candidates = findings.filter { $0.riskLevel != .advanced }
        let caseSensitive = isCaseSensitive(entryPath)

        let covering = candidates.filter { finding in
            contains(finding.path, root: entryPath, caseSensitive: caseSensitive)
        }
        if !covering.isEmpty {
            let addable = covering.filter { !isOnlyCopyBelow($0, entryPath: entryPath, caseSensitive: caseSensitive) }
            return addable.isEmpty ? .holdsOnlyCopies : .covered(addable)
        }

        if let container = candidates
            .filter({ contains(entryPath, root: $0.path, caseSensitive: caseSensitive) })
            .max(by: { componentCount($0.path) < componentCount($1.path) }) {
            return .insideFinding(container)
        }

        return .notCandidate
    }

    /// Paths of the possible only copies that adding `entryPath` leaves out.
    static func onlyCopiesLeftOut(
        entryPath: String,
        findings: [ScanFinding],
        isCaseSensitive: (String) -> Bool = ScanPolicy.volumeSupportsCaseSensitiveNames(atPath:)
    ) -> Set<String> {
        let caseSensitive = isCaseSensitive(entryPath)
        return Set(findings.filter {
            $0.riskLevel != .advanced && isOnlyCopyBelow($0, entryPath: entryPath, caseSensitive: caseSensitive)
        }.map(\.path))
    }

    private static func isOnlyCopyBelow(_ finding: ScanFinding, entryPath: String, caseSensitive: Bool) -> Bool {
        finding.mayBeOnlyCopy
            && contains(finding.path, root: entryPath, caseSensitive: caseSensitive)
            && !contains(entryPath, root: finding.path, caseSensitive: caseSensitive)
    }

    private static func contains(_ candidate: String, root: String, caseSensitive: Bool) -> Bool {
        ScanPolicy.isCanonicallyEqualToOrDescendant(
            candidate: URL(fileURLWithPath: candidate),
            root: URL(fileURLWithPath: root),
            caseSensitive: caseSensitive
        )
    }

    private static func componentCount(_ path: String) -> Int {
        ScanPolicy.canonicalPathURL(URL(fileURLWithPath: path)).pathComponents.count
    }
}
