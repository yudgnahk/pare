import SwiftUI

/// A control that turns into "question · Cancel · Do it" in place. Esc and Return both cancel.
struct InlineConfirm<Idle: View>: View {
    @Binding var isArmed: Bool
    let question: String
    let confirmTitle: String
    var isDestructive = true
    let onConfirm: () -> Void
    /// The resting control; it arms by setting `isArmed`.
    @ViewBuilder var idle: () -> Idle

    @Environment(\.pareDisplayScale) private var scale
    @Environment(\.taskQuestionOpen) private var questionOpen
    @AccessibilityFocusState private var questionFocused: Bool

    var body: some View {
        Group {
            if isArmed { armed } else { idle() }
        }
        .preference(key: TaskKeyClaimKey.self, value: isArmed)
    }

    private var armed: some View {
        HStack(spacing: scale.space(AppTheme.Spacing.sm)) {
            Text(question)
                .font(scale.caption)
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .help(question)
                .accessibilityFocused($questionFocused)
            SecondaryActionButton(title: "Cancel", action: cancel).fixedSize()
            // Never a shortcut: the risky answer is always a deliberate click.
            SecondaryActionButton(title: confirmTitle, role: isDestructive ? .destructive : .neutral) {
                // The flow reads the armed state before it starts, so it closes after.
                onConfirm()
                isArmed = false
            }
            .fixedSize()
        }
        .background(TaskKeyCatcher(onEscape: safeAnswer, onReturn: safeAnswer))
        .onAppear {
            questionFocused = true
            TaskAnnouncer.post("\(question) Return answers Cancel.")
        }
    }

    /// Nil while an inline question is open: that question owns both keys.
    private var safeAnswer: (() -> Void)? {
        guard !questionOpen else { return nil }
        return { isArmed = false }
    }

    private func cancel() {
        isArmed = false
    }
}
