import Foundation
import os
import PareCore

/// What was left open or lying around: disk images to eject, and commands of removed apps to move to the Trash.
@MainActor
final class LeftBehindViewModel: ObservableObject {
    private static let logger = Logger(subsystem: "Pare", category: "maintenance")

    /// What the last click on Eject came to.
    enum EjectResult: Equatable {
        case finished(DiskImageEjectOutcome)
        /// Nothing ran, because this task was in Progress.
        case waiting(String)
    }

    enum RowState: Equatable {
        /// `note` says why the last click did nothing.
        case ready(note: String?)
        case ejecting
        case ejected
        case held(reason: String)
    }

    enum CommandState: Equatable {
        case listed(note: String?)
        case moving
        case trashed
        case stayed(reason: String)
    }

    @Published private(set) var images: [DiskImageStatus] = []
    @Published private(set) var commands: [LeftoverCommandStatus] = []
    @Published private(set) var ejecting: [OpenDiskImage] = []
    @Published private var results: [OpenDiskImage.ID: EjectResult] = [:]

    /// The commands the open question is about, as they were listed; nil without a question.
    @Published private(set) var pendingRemoval: [LeftoverCommandStatus]?
    @Published private(set) var removing: [LeftoverCommandStatus] = []
    /// Why the last click moved nothing.
    @Published private(set) var removalNote: String?
    @Published private var commandOutcomes: [LeftoverCommand.ID: LeftoverCommandOutcome] = [:]

    private let ejector: DiskImageEjector
    private let remover: LeftoverCommandRemover
    private var imageLoad: Task<Void, Never>?
    private var commandLoad: Task<Void, Never>?
    /// Asked before an eject or a removal; nil means go.
    var busyCheck: BusyCheck = { nil }
    var announce: @MainActor (String) -> Void = { TaskAnnouncer.post($0) }
    /// Told when a question opens here, because a page has one at a time.
    var onQuestion: () -> Void = {}

    init(ejector: DiskImageEjector = DiskImageEjector(), remover: LeftoverCommandRemover = LeftoverCommandRemover()) {
        self.ejector = ejector
        self.remover = remover
    }

    var isEmpty: Bool { images.isEmpty && commands.isEmpty }

    func state(of status: DiskImageStatus) -> RowState {
        guard !ejecting.contains(status.image) else { return .ejecting }
        switch results[status.id] {
        case .finished(.ejected): return .ejected
        case .finished(let outcome): return .held(reason: LeftBehindText.reason(for: outcome))
        case .waiting(let task): return .ready(note: TaskBusyText.waiting(for: task))
        case nil: return status.hold.map { .held(reason: LeftBehindText.reason(for: $0)) } ?? .ready(note: nil)
        }
    }

    // MARK: - Load

    func reload() {
        // A row that is being worked on must stay to show how it ended.
        if removing.isEmpty { loadCommands() }
        if ejecting.isEmpty { loadImages() }
    }

    private func loadCommands() {
        commandLoad?.cancel()
        commandLoad = Task { [remover] in
            let found = await remover.list()
            guard !Task.isCancelled else { return }
            // The question named the old list.
            if found != commands { cancelRemoval() }
            commands = found
            commandOutcomes = [:]
            removalNote = nil
        }
    }

    private func loadImages() {
        imageLoad?.cancel()
        imageLoad = Task { [ejector] in
            var found: [DiskImageStatus] = []
            do {
                found = try await ejector.openImages()
            } catch {
                Self.logger.error("\(error.localizedDescription, privacy: .public)")
            }
            guard !Task.isCancelled else { return }
            images = found
            results = [:]
        }
    }

    // MARK: - Eject

    func eject(_ status: DiskImageStatus) {
        guard case .ready = state(of: status) else { return }
        if let task = busyCheck() {
            results[status.id] = .waiting(task)
            return
        }
        // A list read before this click must not replace the row.
        imageLoad?.cancel()
        results[status.id] = nil
        ejecting += [status.image]
        Task {
            let outcome = await ejector.eject(status.image)
            results[status.id] = .finished(outcome)
            ejecting = ejecting.filter { $0 != status.image }
            announce(LeftBehindText.announcement(of: outcome, for: status.image))
        }
    }

    // MARK: - Remove commands

    /// What the button takes: everything Pare may move and has not tried since the list was read.
    var removable: [LeftoverCommandStatus] { commands.filter { $0.hold == nil && commandOutcomes[$0.id] == nil } }

    /// For the rows whose folder only an administrator may change.
    var terminalCommands: [String] { commands.compactMap(\.terminalCommand) }

    func state(of status: LeftoverCommandStatus) -> CommandState {
        guard !removing.contains(status) else { return .moving }
        switch commandOutcomes[status.id] {
        case .trashed: return .trashed
        case let outcome?: return .stayed(reason: LeftBehindText.reason(for: outcome))
        case nil: return .listed(note: LeftBehindText.note(for: status))
        }
    }

    func requestRemoval() {
        guard removing.isEmpty, !removable.isEmpty, !waitsForTask() else { return }
        onQuestion()
        pendingRemoval = removable
    }

    func cancelRemoval() {
        guard pendingRemoval != nil else { return }
        pendingRemoval = nil
    }

    /// Only from the open question, and only the rows it was about.
    func confirmRemoval() {
        guard let reviewed = pendingRemoval, removing.isEmpty else { return }
        pendingRemoval = nil
        guard !waitsForTask() else { return }
        // A list read before this click must not replace the rows.
        commandLoad?.cancel()
        removing = reviewed
        Task {
            let outcomes = await remover.remove(reviewed)
            commandOutcomes = commandOutcomes.merging(outcomes) { _, new in new }
            removing = []
            announce(LeftBehindText.announcement(of: reviewed.compactMap { outcomes[$0.id] }))
        }
    }

    private func waitsForTask() -> Bool {
        removalNote = busyCheck().map(TaskBusyText.waiting(for:))
        return removalNote != nil
    }

    #if DEBUG
    /// Snapshot renderer and tests pin canned rows.
    func applySnapshot(
        images: [DiskImageStatus], commands: [LeftoverCommandStatus], ejecting: [OpenDiskImage] = [],
        removing: [LeftoverCommandStatus] = [], outcomes: [LeftoverCommand.ID: LeftoverCommandOutcome] = [:]
    ) {
        self.images = images
        self.commands = commands
        self.ejecting = ejecting
        self.removing = removing
        commandOutcomes = outcomes
    }
    #endif
}
