import SwiftUI
import PareCore

/// One outline row: disclosure, name (plus Paseo project and idle time), branch memory, resident memory and CPU.
struct ProcessTreeRowView: View {
    let row: ProcessRowModel
    let isQuitting: Bool
    let onToggle: () -> Void
    let onOpenInPaseo: () -> Void
    let onReveal: () -> Void
    let onSelect: () -> Void
    let onQuit: () -> Void

    @Environment(\.pareDisplayScale) private var scale
    @State private var isHovered = false

    var body: some View {
        // First-line alignment keeps chevron and numbers on the name when a Paseo caption adds lines.
        HStack(alignment: .firstTextBaseline, spacing: AppTheme.Spacing.md) {
            checkbox
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                disclosure
                summary
            }
            .padding(.leading, CGFloat(row.depth) * scale.space(18))
        }
        .contentShape(Rectangle())
        .onTapGesture { if row.hasChildren { onToggle() } }
        .hoverableRow(isHovered: $isHovered, verticalPadding: scale.space(6))
        .help(row.helpText)
        .contextMenu { menu }
    }

    /// One VoiceOver element for name and numbers, so the checkbox and disclosure stay reachable on their own.
    private var summary: some View {
        HStack(alignment: .firstTextBaseline, spacing: AppTheme.Spacing.md) {
            nameBlock
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(row.memoryText)
                .font(scale.font(13, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(AppTheme.textPrimary)
                .frame(width: ProcessColumns.memory(scale), alignment: .trailing)
            Text(row.residentText)
                .font(scale.font(13, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(AppTheme.textSecondary)
                .frame(width: ProcessColumns.resident(scale), alignment: .trailing)
            Text(row.cpuText)
                .font(scale.font(13, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(AppTheme.textSecondary)
                .frame(width: ProcessColumns.cpu(scale), alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(row.name)
        .accessibilityValue(row.accessibilityValue)
        .accessibilityActions {
            // The combined element swallows the inline "Open in Paseo" link.
            if row.opensInPaseo {
                Button("Open in Paseo", action: onOpenInPaseo)
            }
        }
    }

    /// Only processes the policy allows get a live checkbox; the reason is in the tooltip otherwise.
    @ViewBuilder
    private var checkbox: some View {
        let box = Toggle("Select \(row.name)", isOn: Binding(get: { row.isSelected }, set: { _ in onSelect() }))
            .toggleStyle(.checkbox)
            .labelsHidden()
            .frame(width: ProcessColumns.checkbox(scale))
        switch row.eligibility {
        case .allowed:
            box.help("Select to quit")
        case .blocked(let block):
            box.disabled(true).opacity(0.4).help("Can't quit: " + block.reason)
        case .viaPaseo:
            box.disabled(true).opacity(0.4).help("Close it in Paseo.")
        case nil:
            Color.clear.frame(width: ProcessColumns.checkbox(scale), height: 1)
        }
    }

    @ViewBuilder
    private var menu: some View {
        if row.canQuit {
            Button("Quit…", action: onQuit)
                .disabled(isQuitting)
        }
        if row.canReveal {
            Button("Show in Finder", action: onReveal)
        }
        if row.opensInPaseo {
            Button("Open in Paseo", action: onOpenInPaseo)
        }
    }

    @ViewBuilder
    private var disclosure: some View {
        if row.hasChildren {
            Button(action: onToggle) {
                Image(systemName: "chevron.right")
                    .font(scale.font(10, weight: .bold))
                    .foregroundStyle(AppTheme.textSecondary)
                    .rotationEffect(.degrees(row.isExpanded ? 90 : 0))
                    .frame(width: scale.space(14), height: scale.space(14))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(row.isExpanded ? "Collapse" : "Expand")
        } else {
            Color.clear.frame(width: scale.space(14), height: scale.space(14))
        }
    }

    private var nameBlock: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(row.name)
                .font(scale.rowTitle)
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(1)
                .fixedSize()
            switch row.context {
            case .paseo(let project, let activity):
                paseoDetails(project: project, activity: activity)
            case .quiet(let text):
                meta(text)
                    .help("No CPU use by this process or its children since the tab started watching.")
            case nil:
                EmptyView()
            }
            if let count = row.countText {
                meta(count)
            }
        }
    }

    @ViewBuilder
    private func paseoDetails(project: String?, activity: ProcessRowContext.PaseoActivity?) -> some View {
        if let project {
            Text(project)
                .font(scale.rowMeta)
                .foregroundStyle(AppTheme.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        switch activity {
        case .idle(let text):
            meta(text)
        case .status(let status):
            Badge(text: status, color: status == "running" ? AppTheme.success : AppTheme.textSecondary)
                .fixedSize()
        case nil:
            EmptyView()
        }
        if row.opensInPaseo {
            Button("Open in Paseo", action: onOpenInPaseo)
                .buttonStyle(.link)
                .font(scale.rowMeta)
                .fixedSize()
                .help("Show this agent in Paseo.")
        }
    }

    private func meta(_ text: String) -> some View {
        Text(text)
            .font(scale.rowMeta)
            .monospacedDigit()
            .foregroundStyle(AppTheme.textTertiary)
            .lineLimit(1)
            .fixedSize()
    }
}

extension ProcessTreeRowView: Equatable {
    /// The closures only name the row, so equal data means an equal row.
    nonisolated static func == (lhs: ProcessTreeRowView, rhs: ProcessTreeRowView) -> Bool {
        lhs.row == rhs.row && lhs.isQuitting == rhs.isQuitting
    }
}
