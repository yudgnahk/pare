import SwiftUI
import PareCore

/// Chips above the Projects rows: each adds a named set of dependency folders and says how much before the click.
struct ReviewPicksBar: View {
    @ObservedObject var viewModel: ScanDashboardViewModel
    let content: ReviewPicksBarContent
    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !content.chips.isEmpty {
                // One wrapping line: a second layout for narrow windows would drop key focus when a label shrinks.
                FlowLayout(spacing: 6, lineSpacing: 6, alignment: .leading) {
                    Text(ScanDashboardViewModel.picksLabel)
                        .font(scale.caption)
                        .foregroundStyle(AppTheme.warning)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.vertical, 5)
                        .padding(.trailing, 4)
                    ForEach(content.chips) { chipButton($0) }
                }
            }
            if let note = content.note {
                Text(note)
                    .font(scale.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }

    private func chipButton(_ chip: ReviewPickChip) -> some View {
        Button {
            if let text = viewModel.clickPick(chip.pick) { TaskAnnouncer.post(text) }
        } label: {
            label(chip)
        }
        .buttonStyle(.borderless)
        .help(chip.help)
        .accessibilityLabel(chip.accessibilityLabel)
        .accessibilityAddTraits(chip.isTicked ? .isSelected : [])
    }

    private func label(_ chip: ReviewPickChip) -> some View {
        HStack(spacing: 5) {
            if chip.isTicked {
                Image(systemName: "checkmark")
                    .font(scale.font(10, weight: .bold))
                    .foregroundStyle(AppTheme.accentText)
            }
            Text(chip.pick.title)
                .font(scale.caption)
                .foregroundStyle(chip.isTicked ? AppTheme.textPrimary : AppTheme.textSecondary)
            Text(chip.detail)
                .font(scale.micro)
                .foregroundStyle(AppTheme.textTertiary)
                .monospacedDigit()
        }
        .lineLimit(1)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            chip.isTicked ? AppTheme.Fill.selected : AppTheme.Fill.subtle,
            in: RoundedRectangle(cornerRadius: AppTheme.Radius.chipCompact, style: .continuous)
        )
        .fixedSize()
    }
}
