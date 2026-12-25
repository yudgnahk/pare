import PareCore
import SwiftUI

/// The one confirmation sheet for a clean, from Smart Scan or the Disk Analyzer.
struct CleanConfirmationSheet: View {
    struct InfoLine: Identifiable {
        let id = UUID()
        let icon: String
        let color: Color
        let text: String
    }

    struct CategoryLine: Identifiable {
        let id: CleanCategory
        let icon: String
        let color: Color
        let title: String
        let note: String?
        let sizeText: String
    }

    struct Config {
        var title: String
        var subtitle: String
        var subtitleColor: Color = AppTheme.textSecondary
        var headerIcon: String
        var headerTint: Color
        /// Prominent tinted warning banner above the info lines (Disk Analyzer tray).
        var warningText: String? = nil
        var infoLines: [InfoLine]
        /// What the clean takes, by category; empty for the Disk Analyzer tray.
        var categories: [CategoryLine] = []
        var confirmTitle: String = "Move to Trash"
        var confirmIcon: String = "trash"
        var confirmTint: Color = AppTheme.success
        var confirmForeground: Color = AppTheme.onAccent
    }

    let config: Config
    /// The task in Progress this confirmation has to wait for.
    var busyLabel: String? = nil
    let onCancel: () -> Void
    let onConfirm: () -> Void

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        ZStack {
            AppBackgroundView()

            VStack(alignment: .leading, spacing: 18) {
                header

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if let warningText = config.warningText {
                            warningBanner(warningText)
                        }

                        infoList

                        if !config.categories.isEmpty { categoryList }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.automatic)

                footer
            }
            .padding(28)
        }
        // No ideal height: the sheet is as tall as its lines, and scrolls past the maximum.
        .frame(
            minWidth: 420, idealWidth: AppTheme.Sheet.narrowWidth, maxWidth: AppTheme.Sheet.standardWidth,
            minHeight: 280, maxHeight: AppTheme.Sheet.confirmMaxHeight
        )
    }

    private var header: some View {
        HStack(spacing: 16) {
            Image(systemName: config.headerIcon)
                .foregroundStyle(config.headerTint)
                .font(scale.font(22, weight: .semibold))
                .frame(width: 52, height: 52)
                .background(config.headerTint.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(config.headerTint.opacity(0.25), lineWidth: 1)
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(config.title)
                    .font(scale.sheetTitle)
                    .foregroundStyle(AppTheme.textPrimary)
                Text(config.subtitle)
                    .font(scale.caption)
                    .foregroundStyle(config.subtitleColor)
            }
        }
    }

    private func warningBanner(_ text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(AppTheme.review)
                .font(scale.font(16, weight: .bold))
            Text(text)
                .font(scale.font(12, weight: .medium))
                .foregroundStyle(AppTheme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(AppTheme.Spacing.cardCompact)
        .background(
            AppTheme.review.opacity(0.12),
            in: RoundedRectangle(cornerRadius: AppTheme.Radius.md, style: .continuous)
        )
    }

    private var infoList: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(config.infoLines) { line in
                infoRow(line)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(AppTheme.Spacing.lg)
        .background(
            AppTheme.Fill.subtle,
            in: RoundedRectangle(cornerRadius: AppTheme.Spacing.cardCompact, style: .continuous)
        )
    }

    private var categoryList: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(config.categories) { line in
                HStack(spacing: 10) {
                    Image(systemName: line.icon)
                        .foregroundStyle(line.color)
                        .font(scale.font(13, weight: .semibold))
                        .frame(width: 20)
                    Text(line.title)
                        .foregroundStyle(AppTheme.textPrimary)
                    if let note = line.note {
                        Text(note)
                            .foregroundStyle(AppTheme.warning)
                    }
                    Spacer(minLength: 8)
                    Text(line.sizeText)
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.textSecondary)
                }
                .font(scale.caption)
                .lineLimit(1)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, AppTheme.Spacing.lg)
    }

    private func infoRow(_ line: InfoLine) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: line.icon)
                .foregroundStyle(line.color)
                .font(scale.font(14, weight: .semibold))
                .frame(width: 20)
            Text(line.text)
                .font(scale.caption)
                .foregroundStyle(AppTheme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var footer: some View {
        if let busyLabel {
            TaskWaitingNote(runningTask: busyLabel).padding(.horizontal, AppTheme.Spacing.lg)
        }
        footerButtons
    }

    private var footerButtons: some View {
        HStack(spacing: 12) {
            Button(action: onCancel) {
                Text("Cancel")
                    .font(scale.font(14, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(AppTheme.Fill.control, in: RoundedRectangle(cornerRadius: AppTheme.Radius.md, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: AppTheme.Radius.md, style: .continuous)
                            .strokeBorder(AppTheme.Hairline.strong, lineWidth: 1)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: AppTheme.Radius.md, style: .continuous))
            }
            .buttonStyle(PressableButtonStyle())
            .keyboardShortcut(.cancelAction)

            // No default-key shortcut: cleaning must always be a deliberate click.
            Button(action: onConfirm) {
                Label(config.confirmTitle, systemImage: config.confirmIcon)
                    .font(scale.font(14, weight: .bold))
                    .foregroundStyle(config.confirmForeground)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: AppTheme.Radius.md, style: .continuous)
                            .fill(config.confirmTint)
                            .overlay(
                                RoundedRectangle(cornerRadius: AppTheme.Radius.md, style: .continuous)
                                    .fill(LinearGradient(colors: [AppTheme.sheen.opacity(0.16), .clear], startPoint: .top, endPoint: .center))
                            )
                    )
                    .shadow(color: config.confirmTint.opacity(0.3), radius: 8, y: 4)
                    .contentShape(RoundedRectangle(cornerRadius: AppTheme.Radius.md, style: .continuous))
                    .opacity(busyLabel == nil ? 1 : 0.45)
            }
            .buttonStyle(PressableButtonStyle())
            .disabled(busyLabel != nil)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

#if DEBUG
struct CleanConfirmationSheet_Previews: PreviewProvider {
    private static let permanentOnly = CleanupRouteTotals(permanent: .init(count: 128, bytes: 4_200_000_000), trash: .zero)
    private static let mixed = CleanupRouteTotals(
        permanent: .init(count: 178, bytes: 4_200_000_000), trash: .init(count: 34, bytes: 1_100_000_000)
    )

    static var previews: some View {
        Group {
            CleanConfirmationSheet(
                config: .init(
                    title: "Clean Selected",
                    subtitle: "128 items selected",
                    headerIcon: "checkmark.circle.fill",
                    headerTint: AppTheme.accent,
                    infoLines: CleanConfirmationSheet.InfoLine.routeLines(for: permanentOnly)
                )
                .confirming(permanentOnly),
                onCancel: {},
                onConfirm: {}
            )
            .previewDisplayName("Deleted for good")

            CleanConfirmationSheet(
                config: .init(
                    title: "Review & Clean",
                    subtitle: "212 items in the tray",
                    subtitleColor: AppTheme.review,
                    headerIcon: "tray.full.fill",
                    headerTint: AppTheme.review,
                    infoLines: CleanConfirmationSheet.InfoLine.routeLines(for: mixed),
                    confirmTint: AppTheme.review,
                    confirmForeground: AppTheme.onAccent
                )
                .confirming(mixed),
                onCancel: {},
                onConfirm: {}
            )
            .previewDisplayName("Review tint")
        }
    }
}
#endif
