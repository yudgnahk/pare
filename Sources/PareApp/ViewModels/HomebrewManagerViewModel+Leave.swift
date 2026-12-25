import Foundation
import PareCore

/// The second question of a leave: these apps did not quit when asked.
struct ForceQuitQuestion {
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

    /// Begin Leave Homebrew flow — shows confirmation sheet.
    func requestLeaveHomebrew(cask: BrewCask) {
        guard !refusesWhileTaskShows(), !isOperationRunning, !isUpdatingList else { return }
        leaveQuitsApp = false
        leaveConfirmCask = cask
    }

    func cancelLeaveHomebrew() {
        leaveConfirmCask = nil
        leaveQuitsApp = false
    }

    /// Waits for the user's answer; stopping the operation answers no.
    func askForceQuit(of names: [String]) async -> Bool {
        await withTaskCancellationHandler {
            await withCheckedContinuation { reply in
                guard !Task.isCancelled else { return reply.resume(returning: false) }
                forceQuitQuestion = ForceQuitQuestion(names: names, reply: reply)
            }
        } onCancel: {
            Task { @MainActor in self.answerForceQuit(false) }
        }
    }

    func answerForceQuit(_ isConfirmed: Bool) {
        guard let question = forceQuitQuestion else { return }
        forceQuitQuestion = nil
        question.reply.resume(returning: isConfirmed)
    }
}

// MARK: - Leaving

extension HomebrewManagerViewModel {
    /// Detach cask from Homebrew while keeping the app on disk (no zap).
    func confirmLeaveHomebrew() {
        guard let cask = leaveConfirmCask, busyCheck() == nil, taskRun == nil else { return }
        let quitsApp = leaveQuitsApp
        cancelLeaveHomebrew()

        startOperation(label: "Leaving Homebrew: \(cask.token)…", holdsApp: true) { [self] in
            await leave(cask, quitsApp: quitsApp)
        }
    }

    private func leave(_ cask: BrewCask, quitsApp: Bool) async {
        do {
            let result = try await makeLeaver().leave(
                cask: cask, quitRunning: quitsApp, confirmForceQuit: { [self] in await askForceQuit(of: $0) }
            ) { [self] line in
                Task { @MainActor in self.appendLog(line) }
            }
            casks.removeAll { $0.token == result.token }
            operationSummary = ["\(result.token) left Homebrew. The app stays."]
            operationState = .succeeded
        } catch {
            appendLog(error.localizedDescription)
            // A failed restore is the one case where the app is not back in its place.
            if Task.isCancelled, !Self.isRestoreFailure(error) {
                operationSummary = ["Stopped. The app stays installed."]
                operationState = .stopped
            } else if case .forceQuitDeclined = error as? CaskLeaveError {
                operationSummary = [error.localizedDescription]
                operationState = .stopped
            } else {
                operationState = .failed(error.localizedDescription)
            }
        }
        flushLogNow()
        finishedReload = .everything
    }

    private static func isRestoreFailure(_ error: Error) -> Bool {
        if case .restoreFailed = error as? CaskLeaveError { return true }
        return false
    }
}
