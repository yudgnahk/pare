import Foundation
import PareCore

// MARK: - `brew cleanup` on the task screen

extension HomebrewManagerViewModel {
    /// Opens the Review and asks Homebrew what it would remove.
    func requestCleanup() {
        guard !refusesWhileTaskShows(), !isOperationRunning, !isUpdatingList else { return }
        cleanup = BrewCleanupTask()
        loadCleanupPreview()
    }

    /// The preview before it is cancelled, so its answer never arrives late.
    private func loadCleanupPreview() {
        cleanupPreview?.cancel()
        let action = cleanupAction
        cleanupPreview = Task { [weak self] in
            let step: BrewCleanupTask.Step
            do {
                let preview = try await action.preview()
                step = preview.isEmpty ? .nothingToClean : .ready(preview)
            } catch {
                step = .failed(BrewCleanupText.previewFailed(error))
            }
            guard !Task.isCancelled, let self, let task = self.cleanup, task.phase == .review else { return }
            self.cleanup = task.showing(step)
        }
    }

    /// Coming back asks again: the list on screen may be old. The question closes until the new list is there.
    func refreshCleanupReview() {
        guard let task = cleanup, task.phase == .review, task.step != .previewing else { return }
        cleanup = task.showing(.previewing)
        loadCleanupPreview()
    }

    func armCleanupConfirm(_ isArmed: Bool) {
        guard let task = cleanup else { return }
        let next = task.armed(isArmed)
        if next != task { cleanup = next }
    }

    /// Only from the armed footer: Homebrew deletes outside the Trash.
    func confirmCleanup() {
        guard let task = cleanup, task.isConfirmArmed, let reviewed = task.preview else { return }
        // Refused at the last moment: the Review stays and says what it waits for.
        guard taskRunWaitsFor == nil else { return cleanup = task.armed(false) }
        clearLog()
        cleanup = task.started()
        cleanupRun = Task { await runCleanup(of: reviewed) }
    }

    /// Stops a running `brew cleanup`; whatever Homebrew already deleted stays deleted.
    func stopCleanup() {
        guard let task = cleanup, task.phase == .progress, !task.isStopping else { return }
        cleanup = task.stopping()
        cleanupRun?.cancel()
    }

    private func runCleanup(of reviewed: BrewCleanupPreview) async {
        let step: BrewCleanupTask.Step
        do {
            let actedOn = try await cleanupAction.run(confirming: reviewed) { [weak self] line in
                Task { @MainActor in self?.appendLog(line) }
            }
            step = .finished(freedBytes: actedOn.totalBytes)
        } catch BrewCleanupError.nothingToClean {
            step = .nothingToClean
        } catch BrewCleanupError.listChanged(let fresh) {
            cleanupRun = nil
            cleanup = cleanup?.backToReview(with: fresh)
            return
        } catch {
            let hasExited = await activity.waitForCommands(seconds: Self.stopTimeoutSeconds)
            step = hasExited ? BrewCleanupText.end(of: error) : .stillRunning
        }
        flushLogNow()
        cleanupRun = nil
        cleanup = cleanup?.ended(step)
    }

    /// Cancel of the Review stops a preview that still runs; Done reads Homebrew again. A run in Progress stays.
    func closeCleanup() {
        guard let task = cleanup, task.phase != .progress else { return }
        cleanupPreview?.cancel()
        cleanupPreview = nil
        cleanup = nil
        clearLog()
        if task.isStarted { load() }
    }
}
