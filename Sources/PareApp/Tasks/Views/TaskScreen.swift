import SwiftUI

/// The frame of every task: fixed header, one scrolling column, fixed footer. Owns Esc, Return, focus and the announcement.
struct TaskScreen<Content: View>: View {
    let phase: TaskPhase
    let header: TaskHeaderModel
    let footer: TaskFooterModel
    /// The task's own; a quit question can stand in front of it.
    var question: InlineQuestion? = nil
    /// Cancel in Review, Done in Result; never called in Progress.
    let onLeave: () -> Void
    @ViewBuilder var content: () -> Content

    @Environment(\.resetFocus) private var resetFocus
    @Environment(\.quitQuestion) private var quitQuestion
    @Environment(\.pareDisplayScale) private var scale
    @Namespace private var focusScope
    @AccessibilityFocusState private var titleFocused: Bool
    @State private var contentClaimsKeys = false

    var body: some View {
        VStack(spacing: 0) {
            TaskHeaderBar(header: header, onBack: phase == .progress ? nil : onLeave, titleFocus: $titleFocused)
                .focusSection()
            TaskHairline()
            // Above the scrolling column, so a long list never hides it.
            if let shownQuestion {
                InlineQuestionCard(question: shownQuestion)
                    .id(shownQuestion.id)
                    .taskColumn()
                    .padding(.top, scale.space(AppTheme.Spacing.lg))
                    .focusSection()
            }
            // Only the column changes with the phase; the bars keep their place.
            ZStack {
                TaskContentColumn(focusScope: focusScope) {
                    content().environment(\.taskQuestionOpen, shownQuestion != nil)
                }
                .id(phase)
                .transition(.opacity)
            }
            .motionAwareAnimation(AppTheme.Motion.standard, value: phase)
            .focusSection()
            TaskHairline()
            TaskFooterBar(phase: phase, header: header, footer: footer, onLeave: onLeave)
                .focusSection()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(TaskKeyCatcher(onEscape: action(for: keyPlan.escape), onReturn: action(for: keyPlan.enter)))
        .focusScope(focusScope)
        .onPreferenceChange(TaskKeyClaimKey.self) { contentClaimsKeys = $0 }
        .inlineConfirmPage(isArmed: footer.confirm?.isArmed ?? false) { footer.confirm?.setArmed(false) }
        .onAppear(perform: announce)
        .onChange(of: phase) { _ in
            resetFocus(in: focusScope)
            announce()
        }
    }

    private var shownQuestion: InlineQuestion? { QuitQuestion.shown(quit: quitQuestion, own: question) }

    private var keyPlan: TaskKeyPlan {
        TaskKeyPlan.plan(
            phase: phase, primary: footer.primary, hasQuestion: shownQuestion != nil, contentClaimsKeys: contentClaimsKeys
        )
    }

    private func action(for target: TaskKeyPlan.Target) -> (() -> Void)? {
        switch target {
        case .nothing, .content: return nil
        case .leave: return onLeave
        case .primary: return footer.primary?.run
        case .safeAnswer: return shownQuestion?.safe.run
        }
    }

    private func announce() {
        titleFocused = true
        TaskAnnouncer.post(header.announcement)
    }
}

/// The scrolling column shared by task screens and sub-pages.
struct TaskContentColumn<Content: View>: View {
    let focusScope: Namespace.ID
    @ViewBuilder var content: () -> Content

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: scale.space(AppTheme.Spacing.md)) {
                content()
            }
            // Keyboard focus starts in the content, never on the primary.
            .prefersDefaultFocus(in: focusScope)
            .taskColumn()
            .padding(.vertical, scale.space(AppTheme.Spacing.lg))
            .roomForShellNotice()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension View {
    /// The centred column that header, content and footer share, so they keep one left and one right edge.
    func taskColumn() -> some View {
        frame(maxWidth: TaskScreenMetrics.contentMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
    }
}

struct TaskHairline: View {
    var body: some View {
        Rectangle()
            .fill(AppTheme.Hairline.standard)
            .frame(height: 1)
            .accessibilityHidden(true)
    }
}
