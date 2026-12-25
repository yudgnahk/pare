import SwiftUI
import PareCore

/// Previews `brew cleanup -n`, then runs `brew cleanup` after an explicit confirmation.
@MainActor
final class HomebrewCleanupModel: ObservableObject {
    enum Phase: Equatable {
        case previewing
        case ready(BrewCleanupPreview)
        case nothingToClean
        case failed(String)
        case running
        case finished(String)
    }

    @Published private(set) var phase: Phase = .previewing
    @Published private(set) var log: [String] = []

    private let action: BrewCleanupAction
    private let activity: HomebrewActivity
    private var cleanUpTask: Task<Void, Never>?
    private let busyCheck: BusyCheck

    init(
        action: BrewCleanupAction = BrewCleanupAction(), activity: HomebrewActivity = .shared,
        busyCheck: @escaping BusyCheck = { nil }
    ) {
        self.action = action
        self.activity = activity
        self.busyCheck = busyCheck
    }

    func loadPreview() async {
        phase = .previewing
        do {
            let preview = try await action.preview()
            phase = preview.isEmpty ? .nothingToClean : .ready(preview)
        } catch {
            phase = .failed("Could not preview Homebrew cleanup: \(error.localizedDescription)")
        }
    }

    /// Called only from the confirmation dialog.
    func startCleanUp() {
        guard phase != .running, busyCheck() == nil else { return }
        cleanUpTask = Task { await cleanUp() }
    }

    /// Stops a running `brew cleanup`; whatever Homebrew already deleted stays deleted.
    func cancelCleanUp() {
        cleanUpTask?.cancel()
    }

    func cleanUp() async {
        // Checked again: a task may have started while the question was open.
        guard busyCheck() == nil else { return }
        phase = .running
        log = []
        defer { cleanUpTask = nil }
        do {
            let actedOn = try await action.run(confirmed: true) { [weak self] line in
                Task { @MainActor in self?.log.append(line) }
            }
            phase = .finished("Homebrew cleanup finished — about \(ScanReportPresenter.formatBytes(actedOn.totalBytes)) freed.")
        } catch BrewCleanupError.nothingToClean {
            phase = .nothingToClean
        } catch {
            let hasExited = await activity.waitForCommands(seconds: Self.stopTimeoutSeconds)
            phase = .failed(hasExited ? Self.message(for: error) : "Homebrew has not stopped yet. It may still be working.")
        }
    }

    private static let stopTimeoutSeconds: TimeInterval = 15

    private static func message(for error: Error) -> String {
        error is CancellationError
            ? "Stopped. What Homebrew already removed is gone; the rest is untouched."
            : "Homebrew cleanup failed: \(error.localizedDescription)"
    }
}

struct HomebrewCleanupSheet: View {
    @StateObject var model: HomebrewCleanupModel
    /// The task in Progress `brew cleanup` has to wait for.
    var busyLabel: String? = nil
    let onDone: () -> Void
    @State private var confirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Old Versions & Downloads")
                .font(.title3.weight(.semibold))
                .foregroundStyle(AppTheme.textPrimary)
                .help("brew cleanup removes outdated versions and old cached downloads.")
            content
                .frame(minHeight: 180, maxHeight: 320)
            footer
        }
        .padding(20)
        .frame(width: 560)
        .interactiveDismissDisabled(model.phase == .running)
        .task { await model.loadPreview() }
        .confirmationDialog("Clean up with Homebrew?", isPresented: $confirming) {
            Button("Clean Up", role: .destructive) { model.startCleanUp() }
            // Return cancels: deleting outside the Trash must always be a deliberate click.
            Button("Cancel", role: .cancel) {}
                .keyboardShortcut(.defaultAction)
        } message: {
            if case .ready(let preview) = model.phase {
                Text("Deletes \(preview.items.count) item(s) (~\(ScanReportPresenter.formatBytes(preview.totalBytes))). Not via the Trash.")
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .previewing:
            ProgressView("Asking Homebrew what it would remove…").frame(maxWidth: .infinity, maxHeight: .infinity)
        case .ready(let preview):
            List(preview.items, id: \.path) { item in
                HStack {
                    Text(item.path).font(.caption.monospaced()).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(ScanReportPresenter.formatBytes(item.bytes)).font(.caption).foregroundStyle(AppTheme.textSecondary)
                }
            }
        case .nothingToClean:
            message("Homebrew has nothing to clean up.", color: AppTheme.textSecondary)
        case .failed(let text):
            message(text, color: AppTheme.warning)
        case .running, .finished:
            ScrollView {
                Text(model.log.joined(separator: "\n"))
                    .font(.caption.monospaced())
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var footer: some View {
        HStack {
            if case .ready(let preview) = model.phase {
                Text("Total: about \(ScanReportPresenter.formatBytes(preview.totalBytes))")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
            } else if case .finished(let summary) = model.phase {
                Text(summary).font(.callout).foregroundStyle(AppTheme.accent)
            }
            if let busyLabel, model.phase != .running { TaskWaitingNote(runningTask: busyLabel) }
            Spacer()
            if model.phase == .running {
                ProgressView().controlSize(.small)
                SecondaryActionButton(title: "Stop", isEnabled: true) { model.cancelCleanUp() }
            } else {
                SecondaryActionButton(title: "Done", isEnabled: true) { onDone() }
            }
            if case .ready = model.phase {
                PrimaryActionButton(
                    title: "Clean Up with Homebrew", systemImage: "sparkles", style: .compact, tint: .review,
                    isEnabled: busyLabel == nil
                ) {
                    confirming = true
                }
            }
        }
    }

    private func message(_ text: String, color: Color) -> some View {
        Text(text).font(.callout).foregroundStyle(color).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#if DEBUG
struct HomebrewCleanupSheet_Previews: PreviewProvider {
    static var previews: some View {
        HomebrewCleanupSheet(model: HomebrewCleanupModel(), onDone: {})
    }
}
#endif
