import AppKit
import SwiftUI

/// One item of Progress or Result: icon, title, its state in words and a mark, lines when opened.
struct TaskItemRow: View {
    let item: TaskItem
    let isExpanded: Bool
    let onToggle: () -> Void

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: scale.space(AppTheme.Spacing.sm)) {
            HStack(spacing: scale.space(10)) {
                expandButton
                icon
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(scale.rowTitle)
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                    // A reason wraps; it is never cut.
                    Text(item.state.note)
                        .font(scale.rowMeta)
                        .foregroundStyle(item.state.noteColor)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(item.state.note)
                }
                Spacer(minLength: AppTheme.Spacing.sm)
                if let action = item.action {
                    SecondaryActionButton(title: action.title, action: action.run).fixedSize()
                }
                mark
            }
            if isExpanded {
                ForEach(item.lines) { TaskItemLineView(line: $0) }
                    .padding(.leading, scale.space(26))
            }
        }
        .padding(scale.space(AppTheme.Spacing.md))
        .background(AppTheme.Fill.subtle, in: RoundedRectangle(cornerRadius: AppTheme.Radius.md, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(item.title)
        .accessibilityValue(item.state.spokenValue)
    }

    @ViewBuilder
    private var expandButton: some View {
        if item.lines.isEmpty {
            Color.clear.frame(width: 16, height: 16)
        } else {
            Button(action: onToggle) {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(scale.font(11, weight: .semibold))
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(isExpanded ? "Hide details of \(item.title)" : "Show details of \(item.title)")
        }
    }

    @ViewBuilder
    private var icon: some View {
        let side = scale.scaled(28)
        if let path = item.iconPath {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                .resizable()
                .frame(width: side, height: side)
                .accessibilityHidden(true)
        } else {
            Image(systemName: item.symbol ?? "app.dashed")
                .font(scale.font(16, weight: .medium))
                .foregroundStyle(AppTheme.textSecondary)
                .frame(width: side, height: side)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var mark: some View {
        switch item.state {
        case .running(let fraction, _):
            if let fraction {
                ProgressView(value: min(max(fraction, 0), 1))
                    .progressViewStyle(.circular)
                    .controlSize(.small)
                    .accessibilityHidden(true)
            } else {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityHidden(true)
            }
        default:
            Image(systemName: item.state.symbol)
                .foregroundStyle(item.state.markColor)
                .accessibilityHidden(true)
        }
    }
}

/// A path or reason under an opened row or group.
struct TaskItemLineView: View {
    let line: TaskItemLine

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        HStack(spacing: AppTheme.Spacing.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text(line.title)
                    .font(scale.rowMeta)
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                if let note = line.note {
                    Text(note)
                        .font(scale.rowMeta)
                        .foregroundStyle(AppTheme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(note)
                }
                if let path = line.path {
                    Text(path)
                        .font(scale.logMono)
                        .foregroundStyle(AppTheme.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(path)
                }
            }
            Spacer(minLength: AppTheme.Spacing.sm)
            if line.showsFinder, let path = line.path {
                IconActionButton(systemImage: "folder", help: "Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                }
            }
        }
    }
}

extension TaskItem.State {
    /// The state in words; colour and mark never carry it alone.
    var note: String {
        switch self {
        case .waiting: return "Waiting"
        case .running(_, let note): return note ?? "Working…"
        case .ended(let note): return note
        case .done(let note): return note ?? "Done"
        case .partly(let note): return note
        case .kept(let reason): return reason
        case .failed(let reason, _): return reason
        }
    }

    var noteColor: Color {
        switch self {
        case .waiting: return AppTheme.textTertiary
        case .running, .ended, .done: return AppTheme.textSecondary
        case .partly, .kept: return AppTheme.warning
        case .failed: return AppTheme.review
        }
    }

    var symbol: String {
        switch self {
        case .waiting, .running: return "circle"
        case .ended: return "circle.dashed"
        case .done: return "checkmark.circle.fill"
        case .partly: return "exclamationmark.circle.fill"
        case .kept: return "minus.circle.fill"
        case .failed: return "xmark.octagon.fill"
        }
    }

    var markColor: Color {
        switch self {
        case .waiting, .running, .ended: return AppTheme.textTertiary
        case .done: return AppTheme.success
        case .partly: return AppTheme.warning
        case .kept: return AppTheme.textSecondary
        case .failed: return AppTheme.review
        }
    }

    var spokenValue: String {
        switch self {
        case .waiting: return "waiting"
        case .running(let fraction, _):
            return fraction.map { "working, \(Int(($0 * 100).rounded())) percent" } ?? "working"
        case .ended(let note): return "not checked yet. \(note)"
        case .done: return "done"
        case .partly(let note): return "done, something kept. \(note)"
        case .kept(let reason): return "kept. \(reason)"
        case .failed(let reason, _): return "failed. \(reason)"
        }
    }
}
