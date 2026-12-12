import AppKit
import SwiftUI
import PareCore

/// One outline row: disclosure, name (plus Paseo project and idle time), branch memory, resident memory and CPU.
struct ProcessTreeRowView: View {
    let row: ProcessRow
    var canOpenPaseo = false
    var eligibility: ProcessQuitEligibility? = nil
    var isSelected = false
    var isQuitting = false
    let onToggle: () -> Void
    var onOpenInPaseo: (PaseoAgentInfo) -> Void = { _ in }
    var onSelect: () -> Void = {}
    var onQuit: () -> Void = {}

    @Environment(\.pareDisplayScale) private var scale
    @State private var isHovered = false

    private var node: ProcessNode { row.node }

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
        .help(helpText)
        .contextMenu { menu }
    }

    /// One VoiceOver element for name and numbers, so the checkbox and disclosure stay reachable on their own.
    private var summary: some View {
        HStack(alignment: .firstTextBaseline, spacing: AppTheme.Spacing.md) {
            nameBlock
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(ProcessFormat.memory(node.branchFootprintBytes))
                .font(scale.font(13, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(AppTheme.textPrimary)
                .frame(width: ProcessColumns.memory(scale), alignment: .trailing)
            Text(ProcessFormat.memory(node.branchResidentBytes))
                .font(scale.font(13, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(AppTheme.textSecondary)
                .frame(width: ProcessColumns.resident(scale), alignment: .trailing)
            Text(ProcessFormat.cpu(node.branchCPUPercent))
                .font(scale.font(13, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(AppTheme.textSecondary)
                .frame(width: ProcessColumns.cpu(scale), alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(node.name)
        .accessibilityValue(ProcessFormat.accessibilityValue(node))
        .accessibilityActions {
            // The combined element swallows the inline "Open in Paseo" link.
            if canOpenPaseo, let agent = node.paseoAgent {
                Button("Open in Paseo") { onOpenInPaseo(agent) }
            }
        }
    }

    private var canQuit: Bool { eligibility == .allowed }

    /// Only processes the policy allows get a live checkbox; the reason is in the tooltip otherwise.
    @ViewBuilder
    private var checkbox: some View {
        let box = Toggle("Select \(node.name)", isOn: Binding(get: { isSelected }, set: { _ in onSelect() }))
            .toggleStyle(.checkbox)
            .labelsHidden()
            .frame(width: ProcessColumns.checkbox(scale))
        switch eligibility {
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
        if canQuit {
            Button("Quit…", action: onQuit)
                .disabled(isQuitting)
        }
        if let path = node.executablePath {
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: ProcessQuitPolicy.outermostAppPath(path) ?? path)])
            }
        }
        if canOpenPaseo, let agent = node.paseoAgent {
            Button("Open in Paseo") { onOpenInPaseo(agent) }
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
            Text(node.name)
                .font(scale.rowTitle)
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(1)
                .fixedSize()
            if let agent = node.paseoAgent {
                paseoDetails(agent)
            } else if let quiet = ProcessFormat.quiet(node.branchQuietSeconds) {
                meta(quiet)
                    .help("No CPU use by this process or its children since the tab started watching.")
            }
            if row.hasChildren {
                meta("\(node.descendantCount + 1) processes")
            }
        }
    }

    @ViewBuilder
    private func paseoDetails(_ agent: PaseoAgentInfo) -> some View {
        if let project = agent.projectName {
            Text(project)
                .font(scale.rowMeta)
                .foregroundStyle(AppTheme.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        if let idle = agent.idleSeconds() {
            meta("idle " + ProcessFormat.duration(idle))
        } else if let status = agent.lastStatus {
            Badge(text: status, color: status == "running" ? AppTheme.success : AppTheme.textSecondary)
                .fixedSize()
        }
        if canOpenPaseo {
            Button("Open in Paseo") { onOpenInPaseo(agent) }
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

    private var helpText: String {
        let own = "\(node.executableName) · PID \(node.id.pid)\nThis process: \(ProcessFormat.memory(node.footprintBytes)), \(ProcessFormat.memory(node.residentBytes)) resident, CPU \(ProcessFormat.cpu(node.cpuPercent))"
        guard row.hasChildren else { return own }
        return own + "\nWith its \(node.descendantCount) child processes: \(ProcessFormat.memory(node.branchFootprintBytes)), \(ProcessFormat.memory(node.branchResidentBytes)) resident, CPU \(ProcessFormat.cpu(node.branchCPUPercent))"
    }
}

