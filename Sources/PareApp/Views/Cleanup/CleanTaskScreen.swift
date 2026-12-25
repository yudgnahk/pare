import SwiftUI

/// A clean on the task frame: what it takes, the run, then what it freed and what it kept.
struct CleanTaskScreen: View {
    @ObservedObject var model: CleanTaskModel
    /// Read so the footer is drawn again when another task starts or ends; the model does not publish what it waits for.
    @Environment(\.runningTaskLabel) private var runningTask
    var startsWithGroupsOpen = false
    var startsWithReasonsOpen = false

    var body: some View {
        if let phase = model.phase {
            TaskScreen(phase: phase, header: header, footer: footer, onLeave: model.leaveTask) {
                switch model.stage {
                case .idle:
                    EmptyView()
                case .review(let review):
                    CleanReviewList(review: review, startsOpen: startsWithGroupsOpen, startsWithReasonsOpen: startsWithReasonsOpen)
                case .cleaning, .undoing:
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                case .result(let result):
                    CleanResultList(result: result, startsOpen: startsWithReasonsOpen)
                }
            }
        }
    }

    private var header: TaskHeaderModel {
        switch model.stage {
        case .idle, .cleaning: return CleanTaskText.progressHeader(isUndoing: false, owner: model.owner)
        case .undoing: return CleanTaskText.progressHeader(isUndoing: true, owner: model.owner)
        case .review(let review): return CleanTaskText.reviewHeader(review)
        case .result(let result): return CleanTaskText.resultHeader(result, owner: model.owner)
        }
    }

    private var footer: TaskFooterModel {
        switch model.stage {
        case .idle, .cleaning, .undoing:
            return TaskFooterModel()
        case .review(let review):
            return CleanTaskText.reviewFooter(
                review, waitingFor: waitingFor, waitingNote: model.waitingNote, confirm: model.start
            )
        case .result(let result):
            return CleanTaskText.resultFooter(
                result, waitingFor: waitingFor, rest: model.restOffer, undo: model.undo,
                openTrash: { TrashOpener().openTrash() }, cleanRest: model.openRest
            )
        }
    }

    private var waitingFor: String? {
        _ = runningTask
        return model.waitingFor
    }
}

/// Lines under a header, each with the symbol of its kind.
struct CleanNoteList: View {
    let notes: [CleanTaskText.Note]

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        if !notes.isEmpty {
            VStack(alignment: .leading, spacing: scale.space(AppTheme.Spacing.xs)) {
                ForEach(notes) { note in
                    HStack(alignment: .firstTextBaseline, spacing: scale.space(AppTheme.Spacing.sm)) {
                        if let symbol = note.kind.symbol {
                            Image(systemName: symbol).frame(width: scale.scaled(16)).accessibilityHidden(true)
                        }
                        Text(note.text)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    .font(scale.caption)
                    .foregroundStyle(Self.color(note.kind))
                }
            }
        }
    }

    private static func color(_ kind: CleanTaskText.Note.Kind) -> Color {
        switch kind {
        case .plain, .trash, .whole, .reinstall: return AppTheme.textSecondary
        case .review, .recent, .unchecked, .spotlight, .problem: return AppTheme.warning
        }
    }
}

/// One line per reason; each opens to the items behind it.
struct CleanReasonList: View {
    let lines: [SkipReasonLine]
    var startsOpen = false

    @Environment(\.pareDisplayScale) private var scale
    @State private var toggled: Set<String> = []

    var body: some View {
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: scale.space(AppTheme.Spacing.sm)) {
                ForEach(lines) { line in
                    let isOpen = toggled.contains(line.id) != startsOpen
                    VStack(alignment: .leading, spacing: scale.space(AppTheme.Spacing.sm)) {
                        Button { toggled = toggled.symmetricDifference([line.id]) } label: { title(line, isOpen: isOpen) }
                            .buttonStyle(.plain)
                            .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
                        if isOpen {
                            ForEach(CleanTaskText.itemLines(of: line)) { TaskItemLineView(line: $0) }
                                .padding(.leading, scale.space(24))
                        }
                    }
                    .padding(scale.space(AppTheme.Spacing.md))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(AppTheme.Fill.subtle, in: RoundedRectangle(cornerRadius: AppTheme.Radius.md, style: .continuous))
                }
            }
        }
    }

    private func title(_ line: SkipReasonLine, isOpen: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: scale.space(AppTheme.Spacing.sm)) {
            CleanDisclosureMark(isOpen: isOpen)
            // A reason wraps; it is never cut.
            Text(line.text)
                .font(scale.caption)
                .foregroundStyle(AppTheme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

struct CleanDisclosureMark: View {
    let isOpen: Bool

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        Image(systemName: isOpen ? "chevron.down" : "chevron.right")
            .font(scale.font(11, weight: .semibold))
            .foregroundStyle(AppTheme.textSecondary)
            .frame(width: scale.scaled(16))
            .accessibilityHidden(true)
    }
}

/// What a finished clean, its Undo or its failure has to say, then why items stayed.
struct CleanResultList: View {
    let result: CleanTaskResult
    var startsOpen = false

    var body: some View {
        CleanNoteList(notes: CleanTaskText.resultNotes(result))
        CleanReasonList(lines: CleanTaskText.resultKept(result), startsOpen: startsOpen)
    }
}
