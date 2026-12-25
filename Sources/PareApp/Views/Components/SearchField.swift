import SwiftUI

/// Search box of a filter bar: ⌘F focuses it, the clear button shows once there is text.
struct SearchField: View {
    static let defaultMaxWidth: CGFloat = 280

    let placeholder: String
    @Binding var text: String
    var maxWidth: CGFloat = SearchField.defaultMaxWidth
    /// Nil leaves Esc to the page.
    var onEscape: (() -> Void)? = nil
    @Environment(\.pareDisplayScale) private var scale
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(AppTheme.textSecondary)
                .font(scale.caption)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .focused($isFocused)
                .font(scale.body)
                .foregroundStyle(AppTheme.textPrimary)
                .onExitCommand(perform: onEscape)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(AppTheme.textSecondary)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(AppTheme.Fill.subtle, in: RoundedRectangle(cornerRadius: AppTheme.Radius.row, style: .continuous))
        .frame(maxWidth: maxWidth)
        .background(FindShortcut(focus: $isFocused))
    }
}
