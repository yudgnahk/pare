import SwiftUI
import PareCore

/// Floating bar for ticked processes; Quit always opens a confirmation sheet first.
struct ProcessQuitBar: View {
    @ObservedObject var viewModel: ProcessMonitorViewModel

    @Environment(\.pareDisplayScale) private var scale
    @Environment(\.runningTaskLabel) private var runningTask

    private var count: Int { viewModel.selection.count }

    var body: some View {
        HStack(spacing: AppTheme.Spacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.title(count: count, memoryBytes: viewModel.memory(of: viewModel.selection),
                                isQuitting: viewModel.isQuitting, message: viewModel.quitMessage))
                    .font(scale.font(14, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .monospacedDigit()
                    .lineLimit(1)
                if let message = Self.subtitle(count: count, isQuitting: viewModel.isQuitting, message: viewModel.quitMessage) {
                    Text(message)
                        .font(scale.font(11, weight: .medium))
                        .foregroundStyle(AppTheme.textTertiary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: AppTheme.Spacing.sm)
            if count > 0 {
                SecondaryActionButton(title: "Clear", isEnabled: !viewModel.isQuitting) { viewModel.clearSelection() }
            } else if viewModel.quitMessage != nil, !viewModel.isQuitting {
                SecondaryActionButton(title: "Done") { viewModel.quitMessage = nil }
            }
            if count > 0 || viewModel.isQuitting {
                PrimaryActionButton(
                    title: "Quit…",
                    systemImage: "xmark.circle",
                    isLoading: viewModel.isQuitting,
                    style: .compact,
                    tint: .warning,
                    isEnabled: count > 0 && !viewModel.isQuitting && runningTask == nil
                ) {
                    viewModel.requestQuit()
                }
                .waits(for: runningTask)
            }
        }
        .floatingBar()
    }

    /// With nothing ticked, the last result is the headline.
    static func title(count: Int, memoryBytes: UInt64, isQuitting: Bool, message: String?) -> String {
        if isQuitting { return "Quitting…" }
        if count > 0 { return "\(count) selected · \(ProcessFormat.memory(memoryBytes))" }
        return message ?? "Nothing selected"
    }

    static func subtitle(count: Int, isQuitting: Bool, message: String?) -> String? {
        count > 0 || isQuitting ? message : nil
    }
}

enum ProcessQuitSheets {
    static let maxListedNames = 5

    static func quit(_ request: ProcessQuitRequest) -> CleanConfirmationSheet.Config {
        CleanConfirmationSheet.Config(
            title: request.targets.count == 1 ? "Quit \(request.targets[0].name)?" : "Quit \(request.targets.count) processes?",
            subtitle: "Unsaved work in them may be lost.",
            headerIcon: "xmark.circle",
            headerTint: AppTheme.warning,
            infoLines: lines(request) + [
                .init(icon: "memorychip", color: AppTheme.textSecondary,
                      text: "Frees up to \(ProcessFormat.memory(request.memoryBytes)), partly swap.")
            ],
            confirmTitle: "Quit",
            confirmIcon: "xmark.circle",
            confirmTint: AppTheme.warning
        )
    }

    static func forceQuit(_ request: ProcessQuitRequest) -> CleanConfirmationSheet.Config {
        CleanConfirmationSheet.Config(
            title: request.targets.count == 1 ? "\(request.targets[0].name) didn't quit" : "\(request.targets.count) didn't quit",
            subtitle: "Force quit them?",
            headerIcon: "exclamationmark.octagon",
            headerTint: AppTheme.review,
            warningText: "Force quit loses unsaved work.",
            infoLines: lines(request),
            confirmTitle: "Force Quit",
            confirmIcon: "xmark.octagon",
            confirmTint: AppTheme.review
        )
    }

    static func lines(_ request: ProcessQuitRequest) -> [CleanConfirmationSheet.InfoLine] {
        var names = request.targets.prefix(maxListedNames).map(\.name)
        if request.targets.count > maxListedNames { names.append("and \(request.targets.count - maxListedNames) more") }
        return [.init(icon: "list.bullet", color: AppTheme.textSecondary, text: names.joined(separator: ", "))]
    }
}
