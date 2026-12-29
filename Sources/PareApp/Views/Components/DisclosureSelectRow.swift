import SwiftUI

/// Tri-state selection for a group of findings (all / some / none selected).
enum TriSelectionState {
    case all
    case partial
    case none

    var systemImage: String {
        switch self {
        case .all: return "checkmark.circle.fill"
        case .partial: return "minus.circle.fill"
        case .none: return "circle"
        }
    }
}

extension TriSelectionState {
    init(_ state: CategorySelectState) {
        switch state {
        case .all: self = .all
        case .partial: self = .partial
        case .none: self = .none
        }
    }
}

/// VoiceOver text for image-only checkboxes.
enum SelectAccessibility {
    static func groupLabel(title: String) -> String { "Select safe folders in \(title)" }

    static func folderLabel(path: String) -> String { "Select \(path)" }

    static func stateText(_ state: TriSelectionState) -> String {
        switch state {
        case .all: return "Selected"
        case .partial: return "Partly selected"
        case .none: return "Not selected"
        }
    }
}

/// Expandable section header with a tri-state select; `.tool` is the denser style nested under `.category`.
struct DisclosureSelectRow<Leading: View>: View {
    enum Style {
        case category
        case tool
    }

    let style: Style
    let title: String
    /// Second line under the title, e.g. a project's folder.
    var subtitle: String? = nil
    /// Tooltip and accessibility hint of the whole header.
    var help: String? = nil
    var badgeText: String? = nil
    let sizeText: String
    /// VoiceOver's reading of the size, when it says more than the text.
    var spokenSize: String? = nil
    let isExpanded: Bool
    let selection: TriSelectionState
    /// False leaves the checkbox out: an empty circle promises a click that does something.
    var isSelectable: Bool = true
    var selectHelp: String = ""
    /// VoiceOver's name of the checkbox when it ticks more than safe folders.
    var selectLabel: String? = nil
    let onToggleSelect: () -> Void
    let onToggleExpand: () -> Void
    @ViewBuilder let leading: () -> Leading

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        HStack(spacing: style == .category ? 10 : 8) {
            if isSelectable {
                selectButton
            } else {
                Color.clear.frame(width: 20, height: 1)
            }
            disclosureButton
        }
        .padding(.horizontal, style == .category ? 4 : 8)
        .padding(.vertical, style == .category ? 6 : 7)
        .background(rowBackground)
    }

    private var selectButton: some View {
        Button(action: onToggleSelect) {
            Image(systemName: selection.systemImage)
                .font(scale.font(style == .category ? 16 : 15, weight: .semibold))
                .foregroundStyle(AppTheme.accent)
                .frame(width: 20)
        }
        .buttonStyle(.plain)
        .help(selectHelp)
        .accessibilityLabel(selectLabel ?? SelectAccessibility.groupLabel(title: title))
        .accessibilityValue(SelectAccessibility.stateText(selection))
    }

    private var disclosureButton: some View {
        Button(action: onToggleExpand) {
            HStack(spacing: style == .category ? 10 : 8) {
                leading()

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(scale.rowTitle)
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                    if let subtitle {
                        Text(subtitle)
                            .font(scale.rowMeta)
                            .foregroundStyle(AppTheme.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                if let badgeText {
                    Text(badgeText)
                        .font(scale.micro)
                        .foregroundStyle(AppTheme.textTertiary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(AppTheme.Fill.control, in: Capsule())
                }

                Spacer(minLength: style == .category ? 8 : 6)

                Text(sizeText)
                    .font(scale.font(style == .category ? 14 : 13, weight: .bold, design: .rounded))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                    .layoutPriority(1)
                    .accessibilityLabel(spokenSize ?? sizeText)

                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(scale.micro)
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(width: style == .category ? 12 : nil)
            }
        }
        .buttonStyle(.plain)
        .help(help ?? "")
        .accessibilityHint(help ?? "")
    }

    @ViewBuilder
    private var rowBackground: some View {
        if style == .tool {
            RoundedRectangle(cornerRadius: AppTheme.Radius.sm, style: .continuous)
                .fill(AppTheme.panelSecondary.opacity(0.65))
        }
    }
}

#if DEBUG
struct DisclosureSelectRow_Previews: PreviewProvider {
    static var previews: some View {
        VStack(spacing: 8) {
            DisclosureSelectRow(
                style: .category,
                title: "Developer Package Caches",
                badgeText: "6 tools",
                sizeText: "12.4 GB",
                isExpanded: false,
                selection: .partial,
                selectHelp: "Toggle all SAFE folders in this category",
                onToggleSelect: {},
                onToggleExpand: {}
            ) {
                IconTile(category: .developerPackageCaches, size: 18)
            }

            DisclosureSelectRow(
                style: .tool,
                title: "JetBrains",
                badgeText: "4 folders",
                sizeText: "3.1 GB",
                isExpanded: true,
                selection: .all,
                selectHelp: "Select all folders under JetBrains",
                onToggleSelect: {},
                onToggleExpand: {}
            ) {
                Image(systemName: "j.circle.fill")
                    .foregroundStyle(AppTheme.accent)
                    .frame(width: 18)
            }
        }
        .padding(24)
        .background(AppTheme.base)
        .frame(width: 560)
        .previewDisplayName("Category + tool rows")
    }
}
#endif
