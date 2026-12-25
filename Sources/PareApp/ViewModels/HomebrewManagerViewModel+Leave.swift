import Foundation
import PareCore

/// The second question of a leave: these apps did not quit when asked.
struct ForceQuitQuestion {
    let id: UUID
    let names: [String]
    fileprivate let reply: CheckedContinuation<Bool, Never>

    var title: String { "\(names.joined(separator: ", ")) didn't quit" }
    var message: String { "Force quit \(names.count == 1 ? "it" : "them")? Unsaved changes will be lost." }
}

extension HomebrewManagerViewModel {
    /// Asks an app normally or not at all.
    nonisolated static func leaver() -> CaskLeaveHomebrew {
        let signaller = AppProcessSignaller(signalsUnaskableApps: false)
        return CaskLeaveHomebrew(quitter: BundleProcessQuitter(quitter: ProcessQuitter(signaller: signaller)))
    }

    /// Opens the Review of a leave on the task screen.
    func requestLeaveHomebrew(cask: BrewCask) {
        guard !refusesWhileTaskShows(), !isOperationRunning, !isUpdatingList else { return }
        // An upgrade's sheet, asking or showing its report, still owns the operation state.
        guard pendingConfirmation == nil, !showOperationSheet else { return }
        leaving = BrewLeaveTask(cask: cask)
    }

    /// Cancel of the Review; a leave that has started is not its to end.
    func cancelLeaveHomebrew() {
        guard leaving?.isStarted == false else { return }
        leaving = nil
    }

    func setLeaveQuitsApp(_ quitsApp: Bool) {
        guard var review = leaving, !review.isStarted, review.quitsApp != quitsApp else { return }
        review.quitsApp = quitsApp
        leaving = review
    }

    /// Waits for the user's answer; stopping the operation answers no.
    func askForceQuit(of names: [String]) async -> Bool {
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { reply in
                guard !Task.isCancelled else { return reply.resume(returning: false) }
                forceQuitQuestion = ForceQuitQuestion(id: id, names: names, reply: reply)
            }
        } onCancel: {
            Task { @MainActor in self.answerForceQuit(false, to: id) }
        }
    }

    /// Only the first answer to the question that is open counts.
    func answerForceQuit(_ isConfirmed: Bool, to id: UUID) {
        guard let question = forceQuitQuestion, question.id == id else { return }
        forceQuitQuestion = nil
        question.reply.resume(returning: isConfirmed)
    }
}

// MARK: - Leaving

extension HomebrewManagerViewModel {
    /// Detach cask from Homebrew while keeping the app on disk (no zap).
    func confirmLeaveHomebrew() {
        guard let review = leaving, !review.isStarted, taskRun == nil, pendingConfirmation == nil,
              taskRunWaitsFor == nil else { return }
        let copiesBefore = Set(strandedApps())
        startOperation(label: BrewLeaveText.runningTitle(review.cask) + "…", holdsApp: true) { [self] in
            await leave(review.cask, quitsApp: review.quitsApp, copiesBefore: copiesBefore)
        }
        // A start refused at the last moment keeps the Review, which says what it waits for.
        guard isOperationRunning else { return }
        leaving = review.started()
    }

    private func leave(_ cask: BrewCask, quitsApp: Bool, copiesBefore: Set<URL>) async {
        let end: (summary: [String], state: OperationState)
        do {
            let result = try await makeLeaver().leave(
                cask: cask, quitRunning: quitsApp, confirmForceQuit: { [self] in await askForceQuit(of: $0) }
            ) { [self] line in
                Task { @MainActor in self.appendLog(line) }
            }
            casks = casks.filter { $0.token != result.token }
            end = ([BrewLeaveText.left(result.token)], .succeeded)
        } catch {
            appendLog(error.localizedDescription)
            end = Self.end(of: error, wasStopped: Task.isCancelled)
        }
        flushLogNow()
        finishedReload = .everything
        // Before the state: a Result never shows without the copy it has to name.
        leaving = leaving?.keeping(strandedApps().filter { !copiesBefore.contains($0) })
        operationSummary = end.summary
        operationState = end.state
    }

    private static func end(of error: Error, wasStopped: Bool) -> (summary: [String], state: OperationState) {
        // A failed restore is the one case where the app is not back in its place.
        if wasStopped, !isRestoreFailure(error) { return ([BrewLeaveText.stopped], .stopped) }
        if case .forceQuitDeclined = error as? CaskLeaveError { return ([error.localizedDescription], .stopped) }
        return ([], .failed(error.localizedDescription))
    }

    private static func isRestoreFailure(_ error: Error) -> Bool {
        if case .restoreFailed = error as? CaskLeaveError { return true }
        return false
    }
}
