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
        guard !isOperationRunning, !isUpdatingList else { return }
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
