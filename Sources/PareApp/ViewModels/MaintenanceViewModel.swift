import Foundation
import PareCore

@MainActor
final class MaintenanceViewModel: ObservableObject {

    enum ActionState: Equatable {
        case idle
        case running
        case success
        /// Stopped; macOS starts it again when something asks for it.
        case stopped(String)
        /// The action ran but left something out.
        case partlyDone(String)
        case nothingDone(String)
        case failed(String)

        var isRunning: Bool { self == .running }

        /// The badge on the card; empty before the first run.
        var title: String {
            switch self {
            case .idle: return ""
            case .running: return "Running…"
            case .success: return "Done"
            case .stopped: return "Stopped"
            case .partlyDone: return "Partly done"
            case .nothingDone: return "Nothing done"
            case .failed: return "Failed"
            }
        }

        /// Why a run did less than its title says; failures explain themselves in the log.
        var reason: String? {
            switch self {
            case .stopped(let reason), .partlyDone(let reason), .nothingDone(let reason): return reason
            case .idle, .running, .success, .failed: return nil
            }
        }

        /// "Restart Finder: Failed. The reason."; nil while nothing has ended.
        func announcement(for title: String) -> String? {
            switch self {
            case .idle, .running: return nil
            case .success: return "\(title): \(self.title)."
            case .stopped(let why), .partlyDone(let why), .nothingDone(let why), .failed(let why):
                return "\(title): \(self.title). \(why)"
            }
        }

        init(outcome: MaintenanceOutcome) {
            switch outcome {
            case .done: self = .success
            case .stopped(let reason): self = .stopped(reason)
            case .partlyDone(let reason): self = .partlyDone(reason)
            case .nothingDone(let reason): self = .nothingDone(reason)
            }
        }
    }

    @Published private(set) var states: [String: ActionState] = [:]
    @Published private(set) var logs: [String: [String]] = [:]
    @Published private(set) var dockerEndpoint: LocalDockerEndpoint?
    /// The action whose card asks its question; only one at a time.
    @Published private(set) var pendingConfirmation: MaintenanceAction?
    /// Mirrors the question of the commands list, because the page draws and closes both kinds.
    @Published private var isAskingAboutCommands = false

    /// The lists below the cards; they publish on their own.
    let leftBehind: LeftBehindViewModel
    private let runner: MaintenanceRunner
    private var runningTasks: [String: Task<Void, Never>] = [:]
    /// Asked before an action runs; nil means go.
    var busyCheck: BusyCheck = { nil }
    var announce: @MainActor (String) -> Void = { TaskAnnouncer.post($0) }

    init(runner: MaintenanceRunner = .shared, leftBehind: LeftBehindViewModel? = nil) {
        self.runner = runner
        self.leftBehind = leftBehind ?? LeftBehindViewModel()
        self.leftBehind.$pendingRemoval.map { $0 != nil }.removeDuplicates().assign(to: &$isAskingAboutCommands)
        self.leftBehind.onQuestion = { [weak self] in self?.pendingConfirmation = nil }
    }

    static let commandsQuestionID = "left-behind-commands"

    /// What the page scrolls to; nil without an open question.
    var openQuestionID: String? {
        pendingConfirmation?.id ?? (isAskingAboutCommands ? Self.commandsQuestionID : nil)
    }

    /// Headings whose actions are all hidden go with them.
    var visibleSections: [MaintenanceSection] {
        MaintenanceCatalog.sections
            .map { section in
                MaintenanceSection(
                    title: section.title, actions: section.actions.filter { !$0.isDocker || dockerEndpoint != nil }
                )
            }
            .filter { !$0.actions.isEmpty }
    }

    var visibleActions: [MaintenanceAction] {
        visibleSections.flatMap(\.actions)
    }

    func state(for action: MaintenanceAction) -> ActionState {
        states[action.id] ?? .idle
    }

    func log(for action: MaintenanceAction) -> [String] {
        logs[action.id] ?? []
    }

    /// What the user agrees to: what it deletes or stops, then the exact command and where it runs.
    func confirmationLines(for action: MaintenanceAction) -> [String] {
        guard let confirmation = action.confirmation else { return [] }
        guard let command = confirmation.command else { return [confirmation.message] }
        let target = action.isDocker ? dockerEndpoint.map { " on Docker context `\($0.context)`" } ?? "" : ""
        return [confirmation.message, "Runs `\(command)`\(target)."]
    }

    // MARK: - Lifecycle

    func onAppear() {
        #if DEBUG
        guard !isSnapshotPinned else { return }
        #endif
        Task { showDocker(await runner.localDockerEndpoint()) }
        leftBehind.reload()
    }

    /// An open Docker question named the old context, so it closes when the context changed.
    private func showDocker(_ endpoint: LocalDockerEndpoint?) {
        if endpoint != dockerEndpoint, pendingConfirmation?.isDocker == true { cancelPending() }
        dockerEndpoint = endpoint
    }

    // MARK: - Run

    /// Actions with a confirmation wait for `confirm(_:)`; the rest run now.
    func requestRun(_ action: MaintenanceAction) {
        guard state(for: action) != .running else { return }
        guard action.confirmation != nil, busyCheck() == nil else {
            runAction(action)
            return
        }
        leftBehind.cancelRemoval()
        pendingConfirmation = action
    }

    /// Only from the open question; asks again whether something else runs by now.
    func confirm(_ action: MaintenanceAction) {
        guard pendingConfirmation == action else { return }
        pendingConfirmation = nil
        runAction(action)
    }

    func cancelPending() {
        leftBehind.cancelRemoval()
        guard pendingConfirmation != nil else { return }
        pendingConfirmation = nil
    }

    private func runAction(_ action: MaintenanceAction) {
        guard state(for: action) != .running else { return }
        if let running = busyCheck() {
            end(action, as: .nothingDone(TaskBusyText.waiting(for: running)))
            return
        }
        states[action.id] = .running
        logs[action.id] = []

        let endpoint = action.isDocker ? dockerEndpoint : nil
        runningTasks[action.id] = Task {
            do {
                // Only the runner may say "done": a stream that just ends did not finish.
                var finalState = ActionState.failed("Stopped before it finished.")
                for try await event in runner.run(action: action, docker: endpoint) {
                    switch event {
                    case .output(let line): logs[action.id, default: []].append(line)
                    case .finished(let outcome): finalState = ActionState(outcome: outcome)
                    }
                }
                end(action, as: finalState)
            } catch {
                logs[action.id, default: []].append("✗ \(error.localizedDescription)")
                end(action, as: .failed(error.localizedDescription))
            }
            runningTasks.removeValue(forKey: action.id)
        }
    }

    /// The card only draws how a run ended, so VoiceOver is told once.
    private func end(_ action: MaintenanceAction, as state: ActionState) {
        states[action.id] = state
        state.announcement(for: action.title).map(announce)
    }

    #if DEBUG
    private var isSnapshotPinned = false

    /// Snapshot renderer pins canned results so appearing never asks the real docker.
    func applySnapshot(states: [String: ActionState] = [:], docker: LocalDockerEndpoint? = nil) {
        isSnapshotPinned = true
        self.states = states
        dockerEndpoint = docker
    }
    #endif
}
