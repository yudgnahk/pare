import SwiftUI

/// A control that turns into "question · Cancel · Do it" in place. Esc, Return and a click elsewhere all cancel.
/// Its page needs `inlineConfirmPage`, which reads the click and closes the question when the page goes.
struct InlineConfirm<Idle: View>: View {
    @Binding var isArmed: Bool
    let question: String
    /// What the answer does, one line each; `code` is drawn as code. Wrapped, never cut.
    var details: [String] = []
    let confirmTitle: String
    var isDestructive = true
    /// Label of the running task the risky answer has to wait for.
    var waitingFor: String? = nil
    let onConfirm: () -> Void
    /// The resting control; it arms by setting `isArmed`.
    @ViewBuilder var idle: () -> Idle

    @Environment(\.pareDisplayScale) private var scale
    @Environment(\.taskQuestionOpen) private var questionOpen
    @Environment(\.inlineConfirmArea) private var clickArea
    @FocusState private var cancelFocused: Bool
    @AccessibilityFocusState private var cancelSpoken: Bool
    @State private var arming = ClickArming()

    var body: some View {
        Group {
            if isArmed { armed } else { idle() }
        }
        .preference(key: TaskKeyClaimKey.self, value: isArmed)
    }

    private var armed: some View {
        // The buttons keep their size: the text wraps, then moves above them.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: scale.space(AppTheme.Spacing.md)) {
                texts
                buttons
            }
            VStack(alignment: .leading, spacing: scale.space(AppTheme.Spacing.sm)) {
                texts.frame(maxWidth: .infinity, alignment: .leading)
                buttons.frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .background(TaskKeyCatcher(onEscape: safeAnswer, onReturn: safeAnswer))
        .background { if let clickArea { OutsideClickQuestion(area: clickArea) } }
        .onAppear(perform: focusSafeAnswer)
        .armsClicks(arming, for: [question, waitingFor ?? ""] + details)
    }

    private var texts: some View {
        VStack(alignment: .leading, spacing: scale.space(3)) {
            Text(question)
                .font(details.isEmpty ? scale.caption : scale.font(13, weight: .semibold))
                .foregroundStyle(AppTheme.textPrimary)
            ForEach(details, id: \.self) { line in
                Text(LocalizedStringKey(line))
                    .font(scale.caption)
                    .foregroundStyle(AppTheme.textPrimary)
            }
            if let waitingFor {
                Label(TaskBusyText.waiting(for: waitingFor), systemImage: "hourglass")
                    .font(scale.font(11, weight: .medium))
                    .foregroundStyle(AppTheme.warning)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private var buttons: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: scale.space(AppTheme.Spacing.sm)) {
                cancelButton
                confirmButton
            }
            VStack(alignment: .trailing, spacing: scale.space(AppTheme.Spacing.sm)) {
                cancelButton
                confirmButton
            }
        }
    }

    private var cancelButton: some View {
        SecondaryActionButton(title: "Cancel") { isArmed = false }
            .fixedSize()
            .focused($cancelFocused)
            .accessibilityFocused($cancelSpoken)
    }

    /// Never a shortcut: the risky answer is always a deliberate click.
    private var confirmButton: some View {
        SecondaryActionButton(
            title: confirmTitle, role: isDestructive ? .destructive : .neutral, isEnabled: waitingFor == nil
        ) {
            arming.press {
                // The flow reads the armed state before it starts, so it closes after.
                onConfirm()
                isArmed = false
            }
        }
        .fixedSize()
    }

    /// Nil while an inline question is open: that question owns both keys.
    private var safeAnswer: (() -> Void)? {
        guard !questionOpen else { return nil }
        return { isArmed = false }
    }

    private func focusSafeAnswer() {
        SafeAnswerFocus.take { cancelFocused = true }
        cancelSpoken = true
        TaskAnnouncer.post(InlineConfirmText.spoken(question: question, details: details))
    }
}

enum InlineConfirmText {
    static func spoken(question: String, details: [String]) -> String {
        ([question] + details + ["Return answers Cancel."]).joined(separator: " ").replacingOccurrences(of: "`", with: "")
    }
}

// MARK: - Page

private struct InlineConfirmAreaKey: EnvironmentKey {
    static let defaultValue: OutsideClickArea? = nil
}

private extension EnvironmentValues {
    /// Where an armed `InlineConfirm` tells its page which click is its own.
    var inlineConfirmArea: OutsideClickArea? {
        get { self[InlineConfirmAreaKey.self] }
        set { self[InlineConfirmAreaKey.self] = newValue }
    }
}

private struct InlineConfirmPage: ViewModifier {
    let isArmed: Bool
    let cancel: () -> Void
    @State private var area = OutsideClickArea()

    func body(content: Content) -> some View {
        content
            .environment(\.inlineConfirmArea, area)
            .background(OutsideClickReader(area: area, isActive: isArmed, onClick: cancel))
            .onDisappear(perform: cancel)
    }
}

extension View {
    /// For a page with an `InlineConfirm`: a click elsewhere on it, and leaving it, answer Cancel.
    func inlineConfirmPage(isArmed: Bool, cancel: @escaping () -> Void) -> some View {
        modifier(InlineConfirmPage(isArmed: isArmed, cancel: cancel))
    }
}
