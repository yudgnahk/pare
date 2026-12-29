import Foundation
import PareCore

/// Words of the adopt Review; pure, so each verdict can be tested.
struct BrewAdoptReviewText: Equatable {
    typealias Pending = HomebrewManagerViewModel.PendingConfirmation

    struct Row: Equatable, Identifiable {
        /// The cask token.
        let id: String
        let name: String
        let appPath: String
        /// What Homebrew says about the app; nil until it has answered.
        let line: String?
        /// Homebrew may replace or refuse the app, or is too old to adopt safely.
        let isWarning: Bool
        let isChecking: Bool
    }

    static let takesOverTitle = "Homebrew takes over"
    static let staysTitle = "Stays as it is"
    static let checking = "Checking with Homebrew…"
    static let nothingAdoptable = "Nothing here can be adopted."
    static let primaryTitle = "Adopt Apps"

    let title: String
    /// Nil once Homebrew has said that it takes none of them.
    let facts: String?
    let takesOver: [Row]
    let stays: [Row]
    /// Empty until Homebrew has answered: before that nobody knows what will run.
    let commands: [[String]]
    let isChecking: Bool
    let canConfirm: Bool

    /// Nil for every action that is not an adopt.
    init?(_ pending: Pending) {
        guard pending.action == .adoptApps else { return nil }
        let rows = pending.candidates.map { Self.row(of: $0, verdict: pending.verdicts?[$0.caskToken], isChecking: pending.isChecking) }
        // Until Homebrew answers, every app is what the user asked it to take over.
        let adoptable = Set(pending.candidates.filter { pending.verdicts?[$0.caskToken]?.canAdopt != false }.map(\.caskToken))
        takesOver = rows.filter { adoptable.contains($0.id) }
        stays = rows.filter { !adoptable.contains($0.id) }
        title = "Adopt " + Self.subject(takesOver.isEmpty ? rows : takesOver)
        facts = pending.isChecking || pending.canConfirm ? pending.facts.joined(separator: " ") : nil
        commands = pending.verdicts == nil ? [] : pending.commands
        isChecking = pending.isChecking
        canConfirm = pending.canConfirm
    }

    /// "Adopting 3 apps": the same words while it runs.
    var runningTitle: String { "Adopting " + title.dropFirst("Adopt ".count) }

    /// Why the primary is off.
    var note: String? {
        if isChecking { return Self.checking }
        return canConfirm ? nil : Self.nothingAdoptable
    }

    private static func subject(_ rows: [Row]) -> String {
        rows.count == 1 ? rows[0].name : "\(rows.count) apps"
    }

    private static func row(of candidate: MigrationCandidate, verdict: AdoptVerdict?, isChecking: Bool) -> Row {
        Row(
            id: candidate.caskToken, name: candidate.appName, appPath: candidate.currentPath,
            line: verdict?.line, isWarning: verdict.map(isWarning) ?? false, isChecking: isChecking
        )
    }

    private static func isWarning(_ verdict: AdoptVerdict) -> Bool {
        switch verdict {
        case .sameVersion, .skipped: return false
        case .mayReplace, .nameOnly, .mayRefuse, .oldHomebrew: return true
        }
    }
}
