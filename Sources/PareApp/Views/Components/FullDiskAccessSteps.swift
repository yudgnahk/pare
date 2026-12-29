import PareCore
import SwiftUI

/// The numbered steps of the manual Full Disk Access flow, with the buttons of steps 1 and 2.
struct FullDiskAccessSteps: View {
    let steps: [String]
    let openTitle: String
    let waitingFor: String?
    let onOpen: () -> Void
    /// Nil when Pare runs from Applications, where the file dialog already starts.
    var onShowInFinder: (() -> Void)?

    @Environment(\.pareDisplayScale) private var scale

    private static let openStep = 0
    private static let chooseAppStep = 1
    private static let numberWidth: CGFloat = 16
    private static let numberSpacing: CGFloat = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, _ in
                row(index)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Steps")
    }

    @ViewBuilder
    private func row(_ index: Int) -> some View {
        if hasButton(index) {
            // The button drops under its line when both do not fit on one.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    line(index, wraps: false)
                    Spacer(minLength: 0)
                    button(index)
                }
                VStack(alignment: .leading, spacing: 6) {
                    line(index, wraps: true)
                    button(index)
                        .padding(.leading, scale.space(Self.numberWidth + Self.numberSpacing))
                }
            }
        } else {
            line(index, wraps: true)
        }
    }

    private func line(_ index: Int, wraps: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: scale.space(Self.numberSpacing)) {
            Text("\(index + 1)")
                .font(scale.font(12, weight: .semibold).monospacedDigit())
                .foregroundStyle(AppTheme.textTertiary)
                .frame(width: scale.space(Self.numberWidth), alignment: .leading)
            Text(steps[index])
                .font(scale.caption)
                .foregroundStyle(AppTheme.textSecondary)
                .lineLimit(wraps ? nil : 1)
                .fixedSize(horizontal: !wraps, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(FullDiskAccessGuide.accessibilityLabel(step: index, of: steps))
    }

    private func hasButton(_ index: Int) -> Bool {
        index == Self.openStep || (index == Self.chooseAppStep && onShowInFinder != nil)
    }

    @ViewBuilder
    private func button(_ index: Int) -> some View {
        if index == Self.openStep {
            FullDiskAccessOpenButton(title: openTitle, waitingFor: waitingFor, action: onOpen)
        } else if let onShowInFinder {
            SecondaryActionButton(title: FullDiskAccessGuide.showInFinderTitle, systemImage: "folder", action: onShowInFinder)
                .help("Drag Pare from Finder onto the open dialog to jump to it.")
        }
    }
}

/// Opens System Settings; off while anything runs that a quit would cut, because macOS quits Pare at the end of the flow.
struct FullDiskAccessOpenButton: View {
    let title: String
    /// Label of the running work, or nil.
    let waitingFor: String?
    let action: () -> Void

    var body: some View {
        let waiting = waitingFor.map(Self.waitingText)
        SecondaryActionButton(title: title, systemImage: "lock.shield", role: .accent, isEnabled: waiting == nil, action: action)
            .help(waiting ?? "Opens System Settings.")
            .accessibilityHint(waiting ?? "")
    }

    static func waitingText(_ label: String) -> String {
        TaskBusyText.waiting(for: label) + " macOS quits Pare at the last step."
    }
}
