#if DEBUG
import Combine
import SwiftUI

/// A task with fixed content, so the frame can be drawn before a real flow exists.
@MainActor
final class SnapshotTaskFlow: TaskFlow {
    let phase: TaskPhase
    private let subject: CurrentValueSubject<TaskStatus?, Never>

    init(status: TaskStatus) {
        phase = status.phase
        subject = CurrentValueSubject(status)
    }

    convenience init(phase: TaskPhase) {
        self.init(status: TaskStatus(
            destination: .apps, kind: .uninstall, phase: phase, label: "Uninstalling 3 of 6",
            fraction: phase == .progress ? 0.4 : nil, needsAnswer: phase == .progress, hasProblems: phase == .result
        ))
    }

    var taskStatus: AnyPublisher<TaskStatus?, Never> { subject.eraseToAnyPublisher() }

    func leaveTask() { subject.send(nil) }

    func refreshReview() {}
}

/// The three phases of the frame with invented apps.
struct SnapshotTaskScreen: View {
    let flow: SnapshotTaskFlow

    var body: some View {
        TaskScreen(
            phase: flow.phase, header: header, footer: footer,
            question: flow.phase == .progress ? Self.question : nil, onLeave: flow.leaveTask
        ) {
            switch flow.phase {
            case .review: review
            case .progress: TaskItemList(items: Self.runningItems)
            case .result: TaskItemList(items: Self.finishedItems)
            }
        }
    }

    private var header: TaskHeaderModel {
        switch flow.phase {
        case .review:
            return TaskHeaderModel(
                backTitle: "Apps", title: "Uninstall Tidepool",
                facts: "287 MB to the Trash · Undo in History", announcement: "Uninstall Tidepool, review"
            )
        case .progress:
            return TaskHeaderModel(
                backTitle: "Apps", title: "Uninstalling 6 apps", facts: "3 of 6 · Moving to the Trash…",
                announcement: "Uninstalling"
            )
        case .result:
            return TaskHeaderModel(
                backTitle: "Apps", title: "4 of 6 uninstalled", facts: "312 MB in the Trash · Undo in History",
                announcement: "4 of 6 uninstalled, 2 items kept"
            )
        }
    }

    private var footer: TaskFooterModel {
        switch flow.phase {
        case .review:
            return TaskFooterModel(
                note: "Harbor VPN's system files stay. Pare never asks for a password.",
                primary: TaskAction(title: "Uninstall", symbol: "trash", isDestructive: true, run: {})
            )
        case .progress:
            return TaskFooterModel(secondary: [TaskAction(title: "Stop", symbol: "stop.fill", run: {})])
        case .result:
            return TaskFooterModel(note: "2 apps stayed.", secondary: [
                TaskAction(title: "Undo", symbol: "arrow.uturn.backward", run: {}),
                TaskAction(title: "Try Again", run: {}),
            ])
        }
    }

    @ViewBuilder
    private var review: some View {
        TaskGroupCard(
            title: "Goes to the Trash", detail: "The app, its caches, logs and saved window state.",
            count: 4, sizeText: "246 MB", paths: Self.trashPaths
        )
        TaskGroupCard(
            title: "Settings and data", detail: "Keep them to pick up where you left off after a new install.",
            count: 3, sizeText: "41 MB", isTicked: .constant(true), paths: Self.trashPaths
        )
        TaskGroupCard(
            title: "Stays", detail: "System files of Northwind Labs. Use its uninstaller, or Finder.", count: 1
        ) {
            TaskItemLineView(line: TaskItemLine(
                id: "daemon", title: "Launch daemon", path: "/Library/LaunchDaemons/com.northwind.harbor.plist",
                note: "Needs an administrator, so Pare leaves it."
            ))
        }
    }

    private static let trashPaths = [
        TaskItemLine(id: "app", title: "App", path: "/Applications/Tidepool.app"),
        TaskItemLine(id: "caches", title: "Caches", path: "~/Library/Caches/com.northwind.tidepool"),
    ]

    private static let question = InlineQuestion(
        id: UUID(), title: "Harbor VPN is still connected", detail: "Uninstalling it now ends the connection.",
        safe: TaskAction(title: "Skip Harbor VPN", run: {}),
        risky: TaskAction(title: "Disconnect and Uninstall", isDestructive: true, run: {})
    )

    private static let settledItems = [
        TaskItem(id: "tidepool", title: "Tidepool", symbol: "app.fill", state: .done(note: "287 MB to the Trash")),
        TaskItem(
            id: "helper", title: "Tidepool Helper", symbol: "app.fill",
            state: .partly(note: "Uninstalled. 1 settings folder kept: it is open in another app."),
            lines: [TaskItemLine(id: "kept", title: "Kept", path: "~/Library/Application Support/Tidepool Helper")]
        ),
        TaskItem(
            id: "updater", title: "Northwind Updater", symbol: "app.fill",
            state: .kept(reason: "Still open. Quit it and try again."),
            action: TaskItemAction(title: "Quit and Continue", run: {})
        ),
        TaskItem(
            id: "importer", title: "Lumen Notes Importer", symbol: "app.fill",
            state: .failed(reason: "The Trash did not take it.", canRetry: true),
            action: TaskItemAction(title: "Retry", run: {})
        ),
    ]

    static let runningItems = settledItems + [
        TaskItem(
            id: "lumen", title: "Lumen Notes", symbol: "app.fill",
            state: .running(fraction: 0.4, note: "Moving to the Trash…")
        ),
        TaskItem(id: "harbor", title: "Harbor VPN", symbol: "app.fill", state: .waiting),
    ]

    static let finishedItems = settledItems + [
        TaskItem(id: "lumen", title: "Lumen Notes", symbol: "app.fill", state: .done(note: "18 MB to the Trash")),
        TaskItem(id: "harbor", title: "Harbor VPN", symbol: "app.fill", state: .done(note: "7 MB to the Trash")),
    ]
}

/// A sub-page with an armed inline confirm.
struct SnapshotSubPage: View {
    let onBack: () -> Void

    var body: some View {
        SubPageScreen(
            header: TaskHeaderModel(
                backTitle: "Settings", title: "Excluded Paths", facts: "2 folders are never scanned or cleaned.",
                announcement: "Excluded Paths"
            ),
            onBack: onBack
        ) {
            TaskGroupCard(title: "Folders", count: 2) {
                TaskItemLineView(line: TaskItemLine(id: "site", title: "tidepool-site", path: "~/Projects/tidepool-site"))
                TaskItemLineView(line: TaskItemLine(id: "notes", title: "lumen-notes", path: "~/Projects/lumen-notes"))
                InlineConfirm(
                    isArmed: .constant(true), question: "Scan lumen-notes again from now on?",
                    confirmTitle: "Remove From List", onConfirm: {}
                ) { EmptyView() }
            }
        }
    }
}
#endif
