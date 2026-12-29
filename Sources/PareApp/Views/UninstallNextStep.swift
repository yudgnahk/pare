import SwiftUI
import AppKit
import PareCore

/// What the user can do next for one app of the uninstall task: at most one line and one button each.
struct UninstallNextStep: View {
    let item: AppUninstallItem
    let outcome: AppUninstallOutcome?
    let canQuit: Bool
    let homebrew: HomebrewRecordStep?
    /// The work a follow-up has to wait for.
    var waitingFor: String? = nil
    let onQuit: () -> Void
    let onRemoveRecord: () -> Void

    @Environment(\.pareDisplayScale) private var scale
    /// Both buttons land in the row when a check ends, perhaps under a click.
    @State private var arming = ClickArming()

    var body: some View {
        if showsFinder {
            SecondaryActionButton(title: "Show in Finder", systemImage: "folder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.app.path)])
            }
        }
        if canQuit, outcome != nil {
            SecondaryActionButton(title: "Quit and Continue", isEnabled: waitingFor == nil) { arming.press(onQuit) }
                .waits(for: waitingFor)
                .armsClicks(arming)
        }
        if let homebrew {
            HStack(spacing: 8) {
                line(homebrew.text, color: AppTheme.textSecondary)
                if homebrew.token != nil {
                    SecondaryActionButton(title: "Remove From Homebrew", isEnabled: waitingFor == nil) { arming.press(onRemoveRecord) }
                        .waits(for: waitingFor, help: "Removes Homebrew's record")
                        .armsClicks(arming)
                }
            }
        }
    }

    private var showsFinder: Bool {
        outcome.map { $0.refusal == .needsAdministrator } ?? (item.bundleState == .needsAdministrator)
    }

    private func line(_ text: String, color: Color) -> some View {
        Text(text)
            .font(scale.rowMeta)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension AppUninstallItem {
    /// Why the app can't be uninstalled as usual, or nil.
    var stateText: String? {
        if let blockedReason { return blockedReason }
        switch bundleState {
        case .movable: return nil
        case .needsAdministrator: return AppUninstallError.needsAdministrator.localizedDescription
        case .gone:
            return leftovers?.isEmpty == true
                ? "The app is gone and left nothing behind."
                : "The app is gone. Its leftovers can still go to the Trash."
        }
    }
}

extension AppUninstallItem {
    /// False while leftovers are being checked, and for an app that is gone and left nothing.
    var hasFilesToShow: Bool {
        isChecked && !(bundleState == .gone && leftovers?.isEmpty == true)
    }
}

#if DEBUG
struct UninstallNextStep_Previews: PreviewProvider {
    static var previews: some View {
        VStack(alignment: .leading) {
            ForEach(SnapshotFixtures.uninstallBatch.items) { item in
                UninstallNextStep(
                    item: item, outcome: SnapshotFixtures.uninstallOutcomes.first, canQuit: true,
                    homebrew: .removable(token: "whisper"), onQuit: {}, onRemoveRecord: {}
                )
            }
        }
        .padding()
    }
}
#endif
