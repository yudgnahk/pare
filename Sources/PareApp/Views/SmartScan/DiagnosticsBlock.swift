import SwiftUI
import PareCore

/// Explain-only diagnostics under the hero: what is wrong, what to do and one button that opens the place to do it.
struct DiagnosticsBlock: View {
    let lines: [DiagnosticLine]
    let onAction: (DiagnosticAction) -> Void

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: scale.space(AppTheme.Spacing.sm)) {
                Text("Needs your attention")
                    .font(scale.font(11, weight: .semibold))
                    .foregroundStyle(AppTheme.textTertiary)
                ForEach(lines) { line in
                    row(line)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, scale.space(AppTheme.Spacing.xs))
        }
    }

    private func row(_ line: DiagnosticLine) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: scale.space(AppTheme.Spacing.sm)) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(scale.font(11, weight: .semibold))
                .foregroundStyle(AppTheme.warning)
                .accessibilityHidden(true)
            (Text(line.headline).foregroundColor(AppTheme.textPrimary)
                + Text(" · ").foregroundColor(AppTheme.textTertiary)
                + Text(line.action).foregroundColor(AppTheme.textSecondary))
                .font(scale.font(12, weight: .medium))
                .fixedSize(horizontal: false, vertical: true)
                .help(line.detail)
            if let button = line.button {
                Spacer(minLength: scale.space(AppTheme.Spacing.sm))
                Button(DiagnosticActionPerformer.title(for: button)) { onAction(button) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize()
            }
        }
    }
}

#if DEBUG
struct DiagnosticsBlock_Previews: PreviewProvider {
    static var previews: some View {
        DiagnosticsBlock(lines: [
            DiagnosticLine(id: "/swap", headline: "4.1 GB of swap in use", action: "Restart Chrome", sizeBytes: 4_100_000_000, button: .showProcesses(pids: [])),
            DiagnosticLine(id: "/del", headline: "1.2 GB held by deleted files", action: "Restart node", sizeBytes: 1_200_000_000),
            DiagnosticLine(id: "/icloud", headline: "Desktop and Documents aren't backed up to iCloud for 56+ days", action: "Free up iCloud storage", sizeBytes: 0, button: .openICloudStorage),
        ]) { _ in }
        .padding(24)
        .frame(width: 760)
        .background(AppTheme.base)
    }
}
#endif
