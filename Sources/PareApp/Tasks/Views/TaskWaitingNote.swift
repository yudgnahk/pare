import SwiftUI

/// The line a confirmation shows while its button waits for the task in Progress.
struct TaskWaitingNote: View {
    let runningTask: String

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        Label(TaskBusyText.waiting(for: runningTask), systemImage: "hourglass")
            .font(scale.caption)
            .foregroundStyle(AppTheme.warning)
            .fixedSize(horizontal: false, vertical: true)
    }
}
