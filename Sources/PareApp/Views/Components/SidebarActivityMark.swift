import SwiftUI

/// What one sidebar row shows and says about its task or page activity.
struct SidebarMark: Equatable {
    enum Symbol: Equatable {
        case spinner
        case ring(percent: Int)
        case needsAnswer, done, doneWithProblems

        /// Nil for the system spinner. Never `warm`: apricot marks reclaimable space only.
        var swatch: ThemeSwatch? {
            switch self {
            case .spinner: return nil
            case .ring: return AppTheme.Swatch.accent
            case .needsAnswer, .doneWithProblems: return AppTheme.Swatch.warning
            case .done: return AppTheme.Swatch.success
            }
        }
    }

    static let size: CGFloat = 14
    /// Coarse, so a row redraws 20 times per task, not on every progress tick.
    static let percentStep = 5

    /// Nil when the state is spoken only (a Review that waits).
    let symbol: Symbol?
    let spokenValue: String
    /// Nil keeps the row's own tooltip.
    let tooltip: String?

    /// The task comes first; page activity shows when the task has no mark of its own.
    init?(status: TaskStatus?, activity: PageActivity?) {
        if let status, let mark = Self.mark(for: status) {
            self = mark
        } else if let activity {
            self = Self.working(label: activity.label, fraction: activity.fraction)
        } else if status != nil {
            self = SidebarMark(symbol: nil, spokenValue: "review open", tooltip: nil)
        } else {
            return nil
        }
    }

    private init(symbol: Symbol?, spokenValue: String, tooltip: String?) {
        self.symbol = symbol
        self.spokenValue = spokenValue
        self.tooltip = tooltip.flatMap { $0.isEmpty ? nil : $0 }
    }

    private static func mark(for status: TaskStatus) -> SidebarMark? {
        if status.needsAnswer {
            return SidebarMark(
                symbol: .needsAnswer, spokenValue: "needs your answer", tooltip: "Needs your answer. \(status.label)"
            )
        }
        switch status.phase {
        case .review:
            return nil
        case .progress:
            return working(label: status.label, fraction: status.fraction)
        case .result where status.hasProblems:
            return SidebarMark(symbol: .doneWithProblems, spokenValue: "done, some items kept", tooltip: status.label)
        case .result:
            return SidebarMark(symbol: .done, spokenValue: "done", tooltip: status.label)
        }
    }

    private static func working(label: String, fraction: Double?) -> SidebarMark {
        guard let fraction, fraction.isFinite else {
            return SidebarMark(symbol: .spinner, spokenValue: "working", tooltip: label)
        }
        let whole = Int((min(max(fraction, 0), 1) * 100).rounded())
        let percent = whole / percentStep * percentStep
        return SidebarMark(symbol: .ring(percent: percent), spokenValue: "working, \(percent) percent", tooltip: label)
    }
}

/// The trailing mark of a sidebar row; mounted only while there is something to show.
struct SidebarActivityMark: View {
    let symbol: SidebarMark.Symbol
    @Environment(\.isSnapshotRendering) private var isSnapshotRendering

    private static let ringLineWidth: CGFloat = 2
    private static let dotSize: CGFloat = 8
    private static let glyphSize: CGFloat = 11
    /// The arc that stands in for the spinner in snapshots.
    private static let stillArc: CGFloat = 0.7

    var body: some View {
        content
            .frame(width: SidebarMark.size, height: SidebarMark.size)
            // The row speaks the state as its value.
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var content: some View {
        let tint = symbol.swatch?.color ?? AppTheme.textSecondary
        switch symbol {
        case .spinner:
            // The system spinner does not draw in the offscreen renderer.
            if isSnapshotRendering { ring(fraction: Self.stillArc, tint: tint) } else { ProgressView().controlSize(.mini) }
        case .ring(let percent):
            ring(fraction: CGFloat(percent) / 100, tint: tint)
        case .needsAnswer:
            Circle().fill(tint).frame(width: Self.dotSize, height: Self.dotSize)
        case .done:
            glyph("checkmark", tint: tint)
        case .doneWithProblems:
            glyph("exclamationmark", tint: tint)
        }
    }

    private func ring(fraction: CGFloat, tint: Color) -> some View {
        ZStack {
            Circle().stroke(AppTheme.Hairline.strong, lineWidth: Self.ringLineWidth)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(tint, style: StrokeStyle(lineWidth: Self.ringLineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(Self.ringLineWidth / 2)
    }

    private func glyph(_ name: String, tint: Color) -> some View {
        Image(systemName: name)
            .font(.system(size: Self.glyphSize, weight: .bold))
            .foregroundStyle(tint)
    }
}
