import SwiftUI
import PareCore

/// Live log of a Homebrew operation and what it changed.
struct BrewOperationSheet: View {
    @Environment(\.pareDisplayScale) private var scale
    @ObservedObject var viewModel: HomebrewManagerViewModel

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            BrewLogView(lines: viewModel.operationLog)
            Divider()
            if !viewModel.repairs.isEmpty {
                TerminalCommandRow(
                    title: viewModel.repairs.map(\.text).joined(separator: " ") + " Run this in Terminal:",
                    commands: [CaskRepair.command(for: viewModel.repairs.map(\.token))]
                )
                Divider()
            }
            if !viewModel.passwordCommands.isEmpty {
                TerminalCommandRow(title: "Needs your password: run this in Terminal", commands: viewModel.passwordCommands)
                Divider()
            }
            footer
        }
        .frame(width: AppTheme.Sheet.operationWidth, height: AppTheme.Sheet.operationHeight)
        .background(.regularMaterial)
        .interactiveDismissDisabled(isRunning)
        .confirmationDialog(
            viewModel.forceQuitQuestion?.title ?? "", isPresented: forceQuitAsked, titleVisibility: .visible,
            presenting: viewModel.forceQuitQuestion
        ) { _ in
            Button("Force Quit", role: .destructive) { viewModel.answerForceQuit(true) }
            // Return cancels: losing unsaved work must be a deliberate click.
            Button("Cancel", role: .cancel) { viewModel.answerForceQuit(false) }
                .keyboardShortcut(.defaultAction)
        } message: { question in
            Text(question.message)
        }
    }

    private var forceQuitAsked: Binding<Bool> {
        Binding(get: { viewModel.forceQuitQuestion != nil }, set: { if !$0 { viewModel.answerForceQuit(false) } })
    }

    private var header: some View {
        HStack(spacing: 14) {
            operationIcon
            VStack(alignment: .leading, spacing: 4) {
                switch viewModel.operationState {
                case .running(let label):
                    Text(label)
                        .font(scale.font(17, weight: .semibold))
                case .succeeded:
                    Text("Operation Completed")
                        .font(scale.font(17, weight: .semibold))
                case .partiallySucceeded:
                    Text("Completed with Errors")
                        .font(scale.font(17, weight: .semibold))
                        .foregroundStyle(AppTheme.warning)
                case .stopped:
                    Text("Stopped")
                        .font(scale.font(17, weight: .semibold))
                case .failed:
                    Text("Operation Failed")
                        .font(scale.font(17, weight: .semibold))
                        .foregroundStyle(AppTheme.review)
                case .idle:
                    Text("Ready")
                        .font(scale.font(17, weight: .semibold))
                }
                if case .running = viewModel.operationState {
                    Text("\(viewModel.operationLog.count) lines")
                        .font(scale.font(12))
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            Spacer()
        }
        .padding(20)
    }

    @ViewBuilder
    private var operationIcon: some View {
        switch viewModel.operationState {
        case .running:
            ProgressView()
                .progressViewStyle(.circular)
                .frame(width: 32, height: 32)
        case .succeeded:
            Image(systemName: "checkmark.circle.fill")
                .font(scale.font(28))
                .foregroundStyle(AppTheme.success)
        case .partiallySucceeded, .stopped:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(scale.font(28))
                .foregroundStyle(AppTheme.warning)
        case .failed:
            Image(systemName: "xmark.circle.fill")
                .font(scale.font(28))
                .foregroundStyle(AppTheme.review)
        case .idle:
            Image(systemName: "shippingbox")
                .font(scale.font(28))
                .foregroundStyle(AppTheme.textSecondary)
        }
    }

    private var footer: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(resultLines, id: \.self) { line in
                    Text(line)
                        .font(scale.font(12, weight: .semibold))
                        .foregroundStyle(resultColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if isRunning {
                SecondaryActionButton(title: "Stop", isEnabled: viewModel.canStopOperation) { viewModel.stopOperation() }
            } else {
                Button("Done") { viewModel.dismissOperation() }
                    .keyboardShortcut(.return)
            }
        }
        .padding(20)
    }

    private var resultLines: [String] {
        if !viewModel.operationSummary.isEmpty { return viewModel.operationSummary }
        if case .failed(let message) = viewModel.operationState { return [message] }
        return []
    }

    private var resultColor: Color {
        switch viewModel.operationState {
        case .succeeded: return AppTheme.success
        case .failed: return AppTheme.review
        case .idle, .running, .partiallySucceeded, .stopped: return AppTheme.warning
        }
    }

    private var isRunning: Bool {
        if case .running = viewModel.operationState { return true }
        return false
    }
}
