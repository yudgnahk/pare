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
            logView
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

    private var logView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(viewModel.operationLog.enumerated()), id: \.offset) { index, line in
                        Text(line)
                            .font(scale.font(11, design: .monospaced))
                            .foregroundStyle(lineColor(line))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 1)
                            .id(index)
                    }
                }
                .padding(.vertical, 8)
            }
            .background(AppTheme.Fill.subtle)
            .onChange(of: viewModel.operationLog.count) { _ in
                if let last = viewModel.operationLog.indices.last {
                    withAnimation(.linear(duration: 0.1)) {
                        proxy.scrollTo(last, anchor: .bottom)
                    }
                }
            }
        }
    }

    private func lineColor(_ line: String) -> Color {
        // Terminal-style output: system colors intentionally kept, not AppTheme tokens; they already adapt.
        let lower = line.lowercased()
        if lower.contains("error") || lower.contains("fail") { return .red.opacity(0.9) }
        if lower.contains("warning") || lower.contains("warn") { return .yellow.opacity(0.9) }
        if lower.contains("==>") { return .cyan.opacity(0.9) }
        return AppTheme.textSecondary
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

/// What went wrong, and the commands that put it right.
private struct TerminalCommandRow: View {
    let title: String
    let commands: [String]
    @Environment(\.pareDisplayScale) private var scale

    private var text: String { commands.joined(separator: "\n") }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(scale.font(12, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(text)
                    .font(scale.font(11, design: .monospaced))
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(4)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 8)
            SecondaryActionButton(title: "Copy Command", systemImage: "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }
}
