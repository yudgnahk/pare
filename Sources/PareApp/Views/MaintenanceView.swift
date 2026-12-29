import SwiftUI
import PareCore

struct MaintenanceView: View {
    @ObservedObject var viewModel: MaintenanceViewModel
    @Environment(\.pareDisplayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.runningTaskLabel) private var runningTask
    @Environment(\.shellNoticeRoom) private var noticeRoom

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(
                destination: .maintenance,
                subtitle: viewModel.visibleActions.contains(where: \.isDocker) ? "Docker prune skips the Trash." : nil
            )
            ScrollViewReader { proxy in
                ScrollView {
                    sections
                        .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
                        .padding(.top, AppTheme.Spacing.sm)
                        .padding(.bottom, AppTheme.Spacing.pageVertical)
                        .frame(maxWidth: .infinity)
                }
                // The view ends above a notice, so the scroll to a question stops above it too.
                .padding(.bottom, noticeRoom)
                .onChange(of: viewModel.openQuestionID) { showQuestion(of: $0, with: proxy) }
                // Its waiting line pushes the buttons down.
                .onChange(of: runningTask) { _ in showQuestion(of: viewModel.openQuestionID, with: proxy) }
                // A notice that arrives under the question would cover its buttons.
                .onChange(of: noticeRoom) { _ in showQuestion(of: viewModel.openQuestionID, with: proxy) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { viewModel.onAppear() }
        .inlineConfirmPage(isArmed: viewModel.openQuestionID != nil, cancel: viewModel.cancelPending)
    }

    private static let questionLayoutDelay: TimeInterval = 0.05

    static func questionID(_ actionID: String) -> String { "\(actionID)-question" }

    /// The question makes its card taller, so near the bottom edge its buttons would be out of sight.
    /// To the question, not the card: a card with output can be taller than the window.
    private func showQuestion(of actionID: String?, with proxy: ScrollViewProxy) {
        guard let actionID else { return }
        // The card first: the lazy grid knows the question, at its full height, only once the card is drawn.
        proxy.scrollTo(actionID)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.questionLayoutDelay) {
            MotionPolicy.perform(AppTheme.Motion.standard, reduceMotion: reduceMotion) {
                proxy.scrollTo(Self.questionID(actionID))
            }
        }
    }

    // MARK: - Action cards

    private var sections: some View {
        VStack(alignment: .leading, spacing: scale.space(AppTheme.Spacing.xl)) {
            ForEach(viewModel.visibleSections) { section in
                VStack(alignment: .leading, spacing: scale.space(AppTheme.Spacing.sm)) {
                    Text(section.title)
                        .font(scale.font(13, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    cards(section.actions)
                }
            }
            LeftBehindSection(model: viewModel.leftBehind, cancelQuestion: viewModel.cancelPending)
        }
    }

    private func cards(_ actions: [MaintenanceAction]) -> some View {
        // Adaptive columns: 1 on compact 13–14", 2 on 15"+, 3 on wide desktops.
        LazyVGrid(
            columns: [
                GridItem(.adaptive(minimum: AppTheme.Breakpoint.cardMin), spacing: AppTheme.Spacing.lg, alignment: .top)
            ],
            spacing: AppTheme.Spacing.lg
        ) {
            ForEach(actions) { action in
                ActionCard(action: action, viewModel: viewModel)
            }
        }
    }
}

// MARK: - ActionCard

private struct ActionCard: View {
    let action: MaintenanceAction
    @ObservedObject var viewModel: MaintenanceViewModel
    @Environment(\.runningTaskLabel) private var runningTask
    @Environment(\.pareDisplayScale) private var scale

    @State private var logExpanded = false

    private var state: MaintenanceViewModel.ActionState { viewModel.state(for: action) }
    private var log: [String] { viewModel.log(for: action) }
    private var hasLog: Bool { !log.isEmpty }

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 0) {
                topRow
                descriptionRow
                if let reason = state.reason { reasonRow(reason) }
                if viewModel.pendingConfirmation == action {
                    Divider().opacity(0.4).padding(.top, 14)
                }
                runRow
                    .padding(.top, 12)
                    .padding(.bottom, Self.questionMargin)
                    .id(MaintenanceView.questionID(action.id))
                    .padding(.bottom, -Self.questionMargin)
                if hasLog {
                    Divider().opacity(0.12).padding(.top, 14)
                    logView
                }
            }
        }
    }

    // MARK: Top row

    private var topRow: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: action.systemImage)
                .font(scale.font(17, weight: .medium))
                .foregroundStyle(iconColor)
                .frame(width: 40, height: 40)
                .background(iconColor.opacity(0.14), in: RoundedRectangle(cornerRadius: AppTheme.Radius.md, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: AppTheme.Radius.md, style: .continuous)
                        .strokeBorder(iconColor.opacity(0.22), lineWidth: 1)
                )

            VStack(alignment: .leading, spacing: 3) {
                Text(action.title)
                    .font(scale.font(14, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(2, reservesSpace: true)
                    .fixedSize(horizontal: false, vertical: true)
                statusBadge
            }

            Spacer(minLength: 0)
        }
    }

    // MARK: Description + meta

    private var descriptionRow: some View {
        Text(action.description)
            .help(action.detail ?? "")
            .font(scale.caption)
            .foregroundStyle(AppTheme.textSecondary)
            .lineLimit(3, reservesSpace: true)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 10)
    }

    private func reasonRow(_ reason: String) -> some View {
        Text(reason)
            .font(scale.font(12, weight: .medium))
            .foregroundStyle(AppTheme.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 8)
    }

    private var metaRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "clock")
                .font(scale.font(11))
            Text("≈ \(action.estimatedSeconds)s")
                .font(scale.caption)
                .monospacedDigit()
            Spacer(minLength: 8)
            runButton
        }
        .foregroundStyle(AppTheme.textTertiary)
    }

    // MARK: Status badge

    @ViewBuilder
    private var statusBadge: some View {
        switch state {
        case .idle:
            EmptyView()
        case .running:
            HStack(spacing: 5) {
                ProgressView()
                    .scaleEffect(0.6)
                    .frame(width: 12, height: 12)
                Text(state.title)
            }
            .font(scale.font(11, weight: .semibold))
            .foregroundStyle(AppTheme.accent)
        case .success:
            Label(state.title, systemImage: "checkmark.circle.fill")
                .font(scale.font(11, weight: .semibold))
                .foregroundStyle(AppTheme.success)
        case .stopped:
            Label(state.title, systemImage: "checkmark.circle.fill")
                .font(scale.font(11, weight: .semibold))
                .foregroundStyle(AppTheme.success)
        case .partlyDone:
            Label(state.title, systemImage: "exclamationmark.circle.fill")
                .font(scale.font(11, weight: .semibold))
                .foregroundStyle(AppTheme.warning)
        case .nothingDone:
            Label(state.title, systemImage: "minus.circle.fill")
                .font(scale.font(11, weight: .semibold))
                .foregroundStyle(AppTheme.textSecondary)
        case .failed:
            Label(state.title, systemImage: "xmark.circle.fill")
                .font(scale.font(11, weight: .semibold))
                .foregroundStyle(AppTheme.review)
        }
    }

    // MARK: Run button and its question

    /// Kept between the buttons and the window's edge when the page scrolls to the question.
    private static let questionMargin = AppTheme.Spacing.card

    /// A prune or a stopped copy cannot be undone, so the second answer is a click of its own.
    private var runRow: some View {
        InlineConfirm(
            isArmed: Binding(
                get: { viewModel.pendingConfirmation == action },
                set: { if !$0, viewModel.pendingConfirmation == action { viewModel.cancelPending() } }
            ),
            question: "\(action.title)?", details: viewModel.confirmationLines(for: action),
            confirmTitle: action.confirmation?.button ?? "Run", waitingFor: runningTask,
            onConfirm: { viewModel.confirm(action) }
        ) { metaRow }
    }

    private var runButton: some View {
        SecondaryActionButton(
            title: state == .running ? "Running…" : (state == .success ? "Run Again" : "Run"),
            systemImage: state == .success ? "arrow.clockwise" : "play.fill",
            isLoading: state == .running,
            role: .accent,
            isEnabled: runningTask == nil
        ) {
            viewModel.requestRun(action)
        }
        .waits(for: runningTask, help: action.title)
    }

    // MARK: Log view

    private var logView: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button(action: { withAnimation(.easeInOut(duration: 0.2)) { logExpanded.toggle() } }) {
                HStack(spacing: 6) {
                    Text("Output")
                        .font(scale.font(11, weight: .semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                    Spacer()
                    Image(systemName: logExpanded ? "chevron.up" : "chevron.down")
                        .font(scale.font(9, weight: .semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .buttonStyle(.plain)
            .padding(.top, 10)
            .onChange(of: log.count) { _ in
                if !logExpanded { logExpanded = true }
            }

            if logExpanded {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(log.enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .font(scale.font(11, design: .monospaced))
                                    .foregroundStyle(logLineColor(line))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            Color.clear.frame(height: 1).id("bottom")
                        }
                        .padding(10)
                    }
                    .frame(maxHeight: 160)
                    .background(
                        RoundedRectangle(cornerRadius: AppTheme.Radius.sm, style: .continuous)
                            .fill(AppTheme.Fill.subtle)
                    )
                    .onChange(of: log.count) { _ in
                        withAnimation { proxy.scrollTo("bottom") }
                    }
                }
                .padding(.top, 6)
            }
        }
    }

    // MARK: Helpers

    private var iconColor: Color {
        switch state {
        case .idle: return AppTheme.accent
        case .running: return AppTheme.accent
        case .success, .stopped: return AppTheme.success
        case .partlyDone: return AppTheme.warning
        case .nothingDone: return AppTheme.textSecondary
        case .failed: return AppTheme.review
        }
    }

    private func logLineColor(_ line: String) -> Color {
        switch line.trimmingCharacters(in: .whitespaces).first {
        case "✓": return AppTheme.success
        case "✗", "⚠": return AppTheme.review
        case "→": return AppTheme.accent
        default: return AppTheme.textSecondary
        }
    }
}
