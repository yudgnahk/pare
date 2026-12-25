import PareCore

// MARK: - Adopt: the check behind its Review

extension HomebrewManagerViewModel {
    /// Opens the Review at once; its button waits until Homebrew has said what it would do with each app.
    func requestAdopt(_ candidates: [MigrationCandidate]) {
        guard !candidates.isEmpty, !refusesWhileTaskShows(), !isOperationRunning, !isUpdatingList else { return }
        pendingConfirmation = PendingConfirmation(adopting: candidates)
        checkAdopt()
    }

    /// Asks Homebrew about the waiting Review; the check before it is cancelled, so its answer never arrives late.
    func checkAdopt() {
        adoptCheck?.cancel()
        guard let pending = pendingConfirmation, !pending.candidates.isEmpty else { return }
        let checker = AdoptChecker(runner: runner)
        adoptCheck = Task {
            let verdicts = await checker.verdicts(for: pending.candidates)
            // A cancelled check answers "Update Homebrew first." for every app, which is not true.
            guard !Task.isCancelled, pendingConfirmation?.id == pending.id else { return }
            pendingConfirmation?.resolve(verdicts)
        }
    }
}
