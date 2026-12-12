import Foundation
import PareCore

@MainActor
final class MaintenanceViewModel: ObservableObject {

    enum ActionState: Equatable {
        case idle
        case running
        case success
        case failed(String)

        var isRunning: Bool { self == .running }
        var isIdle: Bool { self == .idle }
    }

    @Published private(set) var states: [String: ActionState] = [:]
    @Published private(set) var logs: [String: [String]] = [:]
    @Published private(set) var dockerEndpoint: LocalDockerEndpoint?
    @Published var pendingConfirmation: MaintenanceAction?

    private let runner: MaintenanceRunner
    private var runningTasks: [String: Task<Void, Never>] = [:]

    init(runner: MaintenanceRunner = .shared) {
        self.runner = runner
    }

    var visibleActions: [MaintenanceAction] {
        MaintenanceCatalog.all.filter { !$0.isDocker || dockerEndpoint != nil }
    }

    func state(for action: MaintenanceAction) -> ActionState {
        states[action.id] ?? .idle
    }

    func log(for action: MaintenanceAction) -> [String] {
        logs[action.id] ?? []
    }

    func confirmationMessage(for action: MaintenanceAction) -> String {
        let target = action.isDocker ? dockerEndpoint.map { " on Docker context `\($0.context)`" } ?? "" : ""
        return "Runs `\(action.confirmationCommand ?? "")`\(target). Deleted items skip the Trash and can't be restored."
    }

    // MARK: - Lifecycle

    func onAppear() {
        Task { dockerEndpoint = await runner.localDockerEndpoint() }
    }

    // MARK: - Run

    /// Actions with a confirmation command wait for `confirmPending()`; the rest run now.
    func requestRun(_ action: MaintenanceAction) {
        guard action.confirmationCommand != nil else {
            runAction(action)
            return
        }
        pendingConfirmation = action
    }

    func confirmPending() {
        guard let action = pendingConfirmation else { return }
        confirm(action)
    }

    /// Takes the presented action so a dismissal clearing `pendingConfirmation` first cannot drop the run.
    func confirm(_ action: MaintenanceAction) {
        pendingConfirmation = nil
        runAction(action)
    }

    func cancelPending() {
        pendingConfirmation = nil
    }

    func runAction(_ action: MaintenanceAction) {
        guard state(for: action) != .running else { return }
        states[action.id] = .running
        logs[action.id] = []

        let endpoint = action.isDocker ? dockerEndpoint : nil
        runningTasks[action.id] = Task {
            do {
                for try await line in runner.run(action: action, docker: endpoint) {
                    logs[action.id, default: []].append(line)
                }
                states[action.id] = .success
            } catch {
                logs[action.id, default: []].append("✗ \(error.localizedDescription)")
                states[action.id] = .failed(error.localizedDescription)
            }
            runningTasks.removeValue(forKey: action.id)
        }
    }
}
