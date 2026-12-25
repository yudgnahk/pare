import SwiftUI

/// Fixed bottom bar: Terminal commands and warnings, then the note, extras, Cancel and the primary, or Done; or the armed confirm.
struct TaskFooterBar: View {
    let phase: TaskPhase
    let header: TaskHeaderModel
    let footer: TaskFooterModel
    let onLeave: () -> Void

    @Environment(\.pareDisplayScale) private var scale
    @State private var arming = ClickArming()

    var body: some View {
        VStack(alignment: .leading, spacing: scale.space(AppTheme.Spacing.sm)) {
            ForEach(footer.commands) { command in
                TerminalCommandRow(title: command.title, commands: command.commands, horizontalPadding: 0)
            }
            ForEach(footer.warnings, id: \.self) { warning in
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(scale.caption)
                    .foregroundStyle(AppTheme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            buttonRow
        }
        .taskColumn()
        .padding(.vertical, scale.space(AppTheme.Spacing.md))
        .background(AppTheme.Fill.subtle)
        .bottomBar()
        .armsClicks(arming, for: TaskFooterContent(phase: phase, header: header, footer: footer))
    }

    @ViewBuilder
    private var buttonRow: some View {
        if phase == .review, let confirm = footer.confirm {
            InlineConfirm(
                isArmed: Binding(get: { confirm.isArmed }, set: { confirm.setArmed($0) }),
                question: confirm.question, confirmTitle: confirm.confirmTitle, onConfirm: confirm.run
            ) { plainRow }
            .frame(maxWidth: .infinity, alignment: .trailing)
        } else {
            plainRow
        }
    }

    private var plainRow: some View {
        HStack(spacing: scale.space(10)) {
            Text(note ?? "")
                .font(scale.caption)
                .foregroundStyle(AppTheme.textSecondary)
                .lineLimit(2)
                .truncationMode(.tail)
                .help(note ?? "")
                .frame(maxWidth: .infinity, alignment: .leading)
            // The note gives way first: a button title is never cut.
            buttons.fixedSize()
        }
    }

    private var note: String? {
        if let note = footer.note { return note }
        return phase == .progress && footer.secondary.isEmpty ? "Finishes by itself." : nil
    }

    @ViewBuilder
    private var buttons: some View {
        ForEach(Array(footer.secondary.enumerated()), id: \.offset) { _, action in
            SecondaryActionButton(
                title: action.title, systemImage: action.symbol,
                role: action.isDestructive ? .destructive : .neutral, isEnabled: action.isEnabled
            ) { arming.press(action.run) }
            .help(action.help ?? "")
        }
        switch phase {
        case .review:
            // Cancel is safe at once; only the end of a double click is no answer.
            SecondaryActionButton(title: footer.leaveTitle) { RepeatedClick.ignoring(onLeave) }
            if let primary = footer.primary {
                PrimaryActionButton(
                    title: primary.title, systemImage: primary.symbol ?? "arrow.right", style: .compact,
                    tint: primary.isDestructive ? .review : .accent, isEnabled: primary.isEnabled
                ) { arming.press(primary.run) }
            }
        case .progress:
            EmptyView()
        case .result:
            SecondaryActionButton(title: "Done", role: .accent) { arming.press(onLeave) }
        }
    }
}

/// What a click in the footer agrees to: when it changes, the click was meant for what stood there before.
struct TaskFooterContent: Equatable {
    let phase: TaskPhase
    /// Review only: a run and its Result change their words without asking anything.
    let words: [String]
    let isEnabled: Bool

    init(phase: TaskPhase, header: TaskHeaderModel, footer: TaskFooterModel) {
        self.phase = phase
        let isReview = phase == .review
        words = isReview ? [header.title, header.facts ?? "", footer.primary?.title ?? ""] + footer.warnings : []
        isEnabled = isReview && footer.primary?.isEnabled == true
    }
}
