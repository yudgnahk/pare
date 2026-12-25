import Foundation
import os
import PareCore

/// What was left open or lying around: disk images to eject, and commands of removed apps to look at.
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

    @Published private(set) var images: [DiskImageStatus] = []
    @Published private(set) var commands: [LeftoverCommand] = []
    @Published private(set) var ejecting: [OpenDiskImage] = []
    @Published private var results: [OpenDiskImage.ID: EjectResult] = [:]

    private let ejector: DiskImageEjector
    private let finder: LeftoverCommandFinder
    private var imageLoad: Task<Void, Never>?
    private var commandLoad: Task<Void, Never>?
    /// Asked before an eject; nil means go.
    var busyCheck: BusyCheck = { nil }

    init(ejector: DiskImageEjector = DiskImageEjector(), finder: LeftoverCommandFinder = LeftoverCommandFinder()) {
        self.ejector = ejector
        self.finder = finder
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
        loadCommands()
        // A row that is being ejected must stay to show how it ended.
        if ejecting.isEmpty { loadImages() }
    }

    private func loadCommands() {
        commandLoad?.cancel()
        commandLoad = Task { [finder] in
            let found = await Task.detached(priority: .userInitiated) { finder.find() }.value
            if !Task.isCancelled { commands = found }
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
            TaskAnnouncer.post(LeftBehindText.announcement(of: outcome, for: status.image))
        }
    }

    #if DEBUG
    /// Snapshot renderer and tests pin canned rows.
    func applySnapshot(images: [DiskImageStatus], commands: [LeftoverCommand], ejecting: [OpenDiskImage] = []) {
        self.images = images
        self.commands = commands
        self.ejecting = ejecting
    }
    #endif
}
