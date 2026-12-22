import Foundation
import PareCore

/// What a clean deletes for good and what it moves to the Trash, before or after it ran.
struct CleanupRouteTotals: Equatable, Sendable {
    struct Part: Equatable, Sendable {
        let count: Int
        let bytes: Int64
        /// False when some size is a lower bound because sizing stopped at its deadline.
        let isSizeComplete: Bool

        static let zero = Part(count: 0, bytes: 0)

        init(count: Int, bytes: Int64, isSizeComplete: Bool = true) {
            self.count = count
            self.bytes = bytes
            self.isSizeComplete = isSizeComplete
        }

        /// Counts decide, not bytes: an unsized item must never be deleted without being mentioned.
        var isEmpty: Bool { count == 0 }

        func adding(bytes added: Int64, isSizeComplete complete: Bool = true) -> Part {
            Part(count: count + 1, bytes: bytes + added, isSizeComplete: isSizeComplete && complete)
        }
    }

    enum Kind: Equatable, Sendable {
        case empty, permanentOnly, trashOnly, mixed
    }

    let permanent: Part
    let trash: Part

    static let empty = CleanupRouteTotals(permanent: .zero, trash: .zero)

    init(permanent: Part, trash: Part) {
        self.permanent = permanent
        self.trash = trash
    }

    init(findings: [ScanFinding], route: (ScanFinding) -> DeletionRoute) {
        self = findings.reduce(.empty) { totals, finding in
            totals.adding(route(finding), bytes: finding.sizeBytes, isSizeComplete: finding.isSizeComplete)
        }
    }

    init(items: [CleanupItem]) {
        self = items.reduce(.empty) { $0.adding($1.route, bytes: $1.sizeBytes) }
    }

    var kind: Kind {
        switch (permanent.isEmpty, trash.isEmpty) {
        case (true, true): return .empty
        case (false, true): return .permanentOnly
        case (true, false): return .trashOnly
        case (false, false): return .mixed
        }
    }

    var count: Int { permanent.count + trash.count }
    var bytes: Int64 { permanent.bytes + trash.bytes }

    private func adding(_ route: DeletionRoute, bytes: Int64, isSizeComplete: Bool = true) -> CleanupRouteTotals {
        switch route {
        case .permanent:
            return .init(permanent: permanent.adding(bytes: bytes, isSizeComplete: isSizeComplete), trash: trash)
        case .trash:
            return .init(permanent: permanent, trash: trash.adding(bytes: bytes, isSizeComplete: isSizeComplete))
        }
    }
}
