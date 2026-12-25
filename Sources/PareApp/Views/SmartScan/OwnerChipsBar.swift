import SwiftUI
import PareCore

/// `All`, the big owners, then `Other` for the rest. Plain buttons, not a segmented picker, which grabs key focus.
struct OwnerChipsBar: View {
    @ObservedObject var viewModel: ScanDashboardViewModel
    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        let active = viewModel.ownerFilter
        // Wraps, never scrolls: `Other` can be the second largest chip.
        return FlowLayout(spacing: 6, lineSpacing: 6, alignment: .leading) {
            chipButton(id: nil, title: "All", bytes: viewModel.allChipBytes, icon: nil, isOn: active == nil)
            ForEach(viewModel.chips) { chip in
                chipButton(id: chip.id, title: chip.title, bytes: chip.bytes, icon: chip, isOn: active == chip.id)
            }
            if let other = viewModel.otherChip {
                otherButton(other, isOn: active == other.id)
            }
        }
    }

    private func chipButton(id: String?, title: String, bytes: Int64, icon: OwnerChip?, isOn: Bool) -> some View {
        Button { viewModel.setOwnerFilter(id) } label: {
            chipLabel(title: title, bytes: bytes, icon: icon, isOn: isOn)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Show \(title)")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func otherButton(_ chip: OwnerChip, isOn: Bool) -> some View {
        let folding = viewModel.chipFolding
        let contents = ScanDashboardViewModel.otherChipContents(folding)
        return chipButton(id: chip.id, title: chip.title, bytes: chip.bytes, icon: nil, isOn: isOn)
            .accessibilityLabel("Show \(chip.title), \(viewModel.formattedBytes(chip.bytes)), \(contents)")
            .help(ScanDashboardViewModel.otherChipHelp(folding))
    }

    private func chipLabel(title: String, bytes: Int64, icon: OwnerChip?, isOn: Bool) -> some View {
        HStack(spacing: 5) {
            if let icon {
                OwnerIconView(owner: icon.owner, appPath: viewModel.appIconPath(for: icon.owner), size: 14)
            }
            Text(title)
                .font(scale.caption)
                .foregroundStyle(isOn ? AppTheme.textPrimary : AppTheme.textSecondary)
                .lineLimit(1)
            Text(viewModel.formattedBytes(bytes))
                .font(scale.micro)
                .foregroundStyle(AppTheme.textTertiary)
                .monospacedDigit()
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            isOn ? AppTheme.Fill.selected : AppTheme.Fill.subtle,
            in: RoundedRectangle(cornerRadius: AppTheme.Radius.chipCompact, style: .continuous)
        )
        .fixedSize()
    }
}
