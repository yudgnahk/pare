import AppKit
import SwiftUI

/// Floating bar for ticked processes: it asks before a quit, asks again before a force quit, and says how it ended.
struct ProcessQuitBar: View {
    /// Not observed here: the page passes `state` once per change.
    let viewModel: ProcessMonitorViewModel
    let state: ProcessQuitBarModel.State

    @Environment(\.pareDisplayScale) private var scale
    @Environment(\.runningTaskLabel) private var runningTask
    @FocusState private var focused: ProcessQuitBarModel.Action?
    @AccessibilityFocusState private var spokenFocus: ProcessQuitBarModel.Action?

    var body: some View {
        let model = ProcessQuitBarModel(state, busyLabel: runningTask)
        // The buttons keep their size: the text wraps, then moves above them.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: AppTheme.Spacing.md) {
                texts(model)
                    .frame(minWidth: textWidth, idealWidth: textWidth, maxWidth: .infinity, alignment: .leading)
                buttons(model)
            }
            VStack(alignment: .leading, spacing: scale.space(AppTheme.Spacing.sm)) {
                texts(model).frame(maxWidth: .infinity, alignment: .leading)
                buttons(model).frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .floatingBar(tint: model.tone == .review ? AppTheme.review : nil)
        .background(keys(model))
        .onAppear { focusSafeAnswer(state.questionID) }
        .onChange(of: state.questionID, perform: focusSafeAnswer)
    }

    private var textWidth: CGFloat { scale.space(280) }

    // MARK: - Texts

    private func texts(_ model: ProcessQuitBarModel) -> some View {
        HStack(alignment: .top, spacing: scale.space(10)) {
            if let symbol = ProcessQuitBarStyle.symbol(model.tone) {
                Image(systemName: symbol)
                    .font(scale.font(15, weight: .semibold))
                    .foregroundStyle(ProcessQuitBarStyle.swatch(model.tone).color)
            }
            VStack(alignment: .leading, spacing: 2) {
                title(model)
                    .font(scale.font(14, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .monospacedDigit()
                    .lineLimit(3)
                    .truncationMode(.middle)
                if let names = model.names { line(names).lineLimit(3).truncationMode(.middle) }
                if let detail = model.detail { line(detail) }
                if let note = model.note {
                    Label(note, systemImage: "hourglass")
                        .font(scale.font(11, weight: .medium))
                        .foregroundStyle(AppTheme.warning)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .help(model.help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.spokenText)
    }

    private func title(_ model: ProcessQuitBarModel) -> Text {
        guard let amount = model.amount, model.title.hasSuffix(amount) else { return Text(model.title) }
        return Text(model.title.dropLast(amount.count)) + Text(amount).foregroundColor(AppTheme.warmText)
    }

    private func line(_ text: String) -> some View {
        Text(text)
            .font(scale.font(11, weight: .medium))
            .foregroundStyle(AppTheme.textSecondary)
            .monospacedDigit()
    }

    // MARK: - Buttons

    private func buttons(_ model: ProcessQuitBarModel) -> some View {
        HStack(spacing: AppTheme.Spacing.md) {
            // By action: "Quit 2" is a new button, not "Quit…" under another name.
            ForEach(model.buttons, id: \.action) { item in
                button(item)
                    .focused($focused, equals: item.action)
                    .accessibilityFocused($spokenFocus, equals: item.action)
            }
        }
        .fixedSize()
    }

    @ViewBuilder
    private func button(_ item: ProcessQuitBarModel.Button) -> some View {
        switch item.action {
        case .ask, .quit:
            PrimaryActionButton(
                title: item.title, systemImage: "xmark.circle", style: .compact, tint: .warning, isEnabled: item.isEnabled
            ) { perform(item) }
        case .forceQuit:
            PrimaryActionButton(
                title: item.title, systemImage: "xmark.octagon", style: .compact, tint: .review, isEnabled: item.isEnabled
            ) { perform(item) }
        case .wait:
            SecondaryActionButton(title: item.title, isLoading: true, isEnabled: item.isEnabled) {}
        case .clear, .cancel, .done:
            SecondaryActionButton(title: item.title, isEnabled: item.isEnabled) { perform(item) }
        }
    }

    private func perform(_ button: ProcessQuitBarModel.Button) {
        // A double click on "Quit…" lands on "Quit 2", which appears in its place: that is one answer, not two.
        if button.isDestructive, ProcessQuitBarStyle.isRepeatedClick(NSApp?.currentEvent) { return }
        switch button.action {
        case .clear: viewModel.clearSelection()
        case .ask: viewModel.requestQuit()
        case .cancel: viewModel.cancelQuestion()
        case .quit: viewModel.confirmQuit()
        case .forceQuit: viewModel.confirmForceQuit()
        case .done: viewModel.dismissQuitResult()
        case .wait: break
        }
    }

    // MARK: - Keys and focus

    private func keys(_ model: ProcessQuitBarModel) -> some View {
        ZStack {
            TaskKeyCatcher(
                onEscape: model.button(for: .escape).map { _ in { viewModel.escape() } },
                onReturn: model.button(for: .returnKey).map { button in { perform(button) } }
            )
            Button("") { askByKey() }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(model.button(for: .commandDelete) == nil)
                .opacity(0)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
    }

    /// In a text field ⌘⌫ keeps deleting text.
    private func askByKey() {
        if let editor = NSApp?.keyWindow?.firstResponder as? NSTextView {
            editor.deleteToBeginningOfLine(nil)
        } else {
            viewModel.requestQuit()
        }
    }

    private func focusSafeAnswer(_ question: UUID?) {
        guard question != nil else { return }
        // The search field would keep Return and Esc for itself.
        NSApp?.keyWindow?.makeFirstResponder(nil)
        focused = .cancel
        spokenFocus = .cancel
    }
}

enum ProcessQuitBarStyle {
    static func symbol(_ tone: ProcessQuitBarModel.Tone) -> String? {
        switch tone {
        case .neutral: return nil
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .review: return "exclamationmark.octagon.fill"
        }
    }

    static func swatch(_ tone: ProcessQuitBarModel.Tone) -> ThemeSwatch {
        switch tone {
        case .neutral: return AppTheme.Swatch.textSecondary
        case .success: return AppTheme.Swatch.success
        case .warning: return AppTheme.Swatch.warning
        case .review: return AppTheme.Swatch.review
        }
    }

    /// The second click of a double click; keys and VoiceOver never are.
    static func isRepeatedClick(_ event: NSEvent?) -> Bool {
        guard let event, event.type == .leftMouseUp || event.type == .leftMouseDown else { return false }
        return event.clickCount > 1
    }
}

/// Height of the bar, so the list can keep its last row above it.
struct ProcessQuitBarHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
