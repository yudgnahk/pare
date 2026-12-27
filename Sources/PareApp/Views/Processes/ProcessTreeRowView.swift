import SwiftUI
import PareCore

/// One line of the outline: checkbox or lock, disclosure, icon, name with one state, then memory and CPU with their bars.
struct ProcessTreeRowView: View {
    let row: ProcessRowModel
    let columns: ProcessColumns
    /// Every row shows its checkbox or lock, not only the one under the pointer.
    let isSelecting: Bool
    let isQuitting: Bool
    /// The keyboard is on it: it shows what the pointer would, why it is locked, and a ring.
    let isFocused: Bool
    let actions: ProcessRowActions

    @Environment(\.pareDisplayScale) private var scale
    @State private var isHovered: Bool

    init(
        row: ProcessRowModel, columns: ProcessColumns, isSelecting: Bool, isQuitting: Bool,
        isFocused: Bool = false, startsHovered: Bool = false, actions: ProcessRowActions
    ) {
        self.row = row
        self.columns = columns
        self.isSelecting = isSelecting
        self.isQuitting = isQuitting
        self.isFocused = isFocused
        self.actions = actions
        _isHovered = State(initialValue: startsHovered)
    }

    var body: some View {
        HStack(spacing: ProcessColumns.spacing) {
            control
                .frame(width: columns.control)
            nameColumn
            memory
            cpu
        }
        .frame(minHeight: scale.space(32))
        .hoverableRow(
            isHovered: $isHovered, verticalPadding: 0,
            hoverFill: isMarked ? ProcessRowStyle.tickedWash.color : AppTheme.Fill.subtle,
            restFill: isMarked ? ProcessRowStyle.tickedWash.color : isFocused ? AppTheme.Fill.subtle : .clear
        )
        .overlay { if isFocused { ProcessFocusRing() } }
        .contentShape(Rectangle())
        .onTapGesture { if row.hasChildren { actions.toggle() } }
        .help(row.helpText)
        .contextMenu { menu }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.accessibilityLabel)
        .accessibilityValue(row.accessibilityValue)
        .accessibilityAddTraits(row.isSelected ? .isSelected : [])
        .accessibilityActions {
            menu
            if row.hasChildren {
                Button(row.isExpanded ? "Collapse" : "Expand", action: actions.toggle)
            }
        }
    }

    /// Ticked, or named in the quit bar: two processes can share a name.
    private var isMarked: Bool { row.isSelected || row.isQuitTarget }

    private var showsActions: Bool { isHovered || isFocused }

    /// The context menu, and the same list as VoiceOver actions: nothing is only under the pointer.
    @ViewBuilder
    private var menu: some View {
        if row.canQuit {
            Button(row.isSelected ? "Deselect" : "Select", action: actions.select)
            Button("Quit…", action: actions.quit)
                .disabled(isQuitting)
        }
        if row.opensInPaseo {
            Button("Open in Paseo", action: actions.openInPaseo)
        }
        if row.canReveal {
            Button("Show in Finder", action: actions.reveal)
        }
    }

    // MARK: - Checkbox or lock

    @ViewBuilder
    private var control: some View {
        if row.canQuit, showsActions || isSelecting || row.isSelected {
            Button(action: actions.select) {
                Image(systemName: row.isSelected ? "checkmark.square.fill" : "square")
                    .font(scale.font(15, weight: .medium))
                    .foregroundStyle(row.isSelected ? AppTheme.accent : AppTheme.textTertiary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(row.isSelected ? "Deselect" : "Select to quit")
        } else if isSelecting || isFocused, let reason = row.lockHelp {
            Image(systemName: "lock.fill")
                .font(scale.font(11, weight: .medium))
                .foregroundStyle(AppTheme.textTertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .help(reason)
        } else {
            Color.clear.frame(height: 1)
        }
    }

    // MARK: - Name

    private var nameColumn: some View {
        HStack(spacing: ProcessColumns.nameSpacing) {
            disclosure
                .frame(width: columns.disclosure)
            if let size = columns.icon { ProcessIconView(source: row.icon, size: size) }
            if isFocused, let reason = row.lockReason {
                nameWithReason(reason)
            } else {
                fittingName
                if showsActions { rowAction }
            }
        }
        .padding(.leading, columns.indent(depth: row.depth))
    }

    /// The state goes first, and whole: a cut "quiet 4…" would be a wrong number.
    private var fittingName: some View {
        ViewThatFits(in: .horizontal) {
            nameLine(project: .full, showsState: true)
            nameLine(project: .full)
            nameLine(project: .cut)
            nameLine(project: .hidden)
            nameLine(project: .hidden, showsCount: false)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The reason is never cut: without room beside the name it gets a line of its own.
    private func nameWithReason(_ reason: String) -> some View {
        ViewThatFits(in: .horizontal) {
            beside(reason) { nameLine(project: .full, showsState: true) }
            beside(reason) { nameLine(project: .full) }
            beside(reason) { nameLine(project: .hidden) }
            beside(reason) { nameLine(project: .hidden, showsCount: false) }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: ProcessColumns.nameSpacing) {
                    fittingName
                    rowAction
                }
                lockNote(reason).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, scale.space(AppTheme.Spacing.xs))
        }
    }

    private func beside<Name: View>(_ reason: String, @ViewBuilder name: () -> Name) -> some View {
        HStack(spacing: ProcessColumns.nameSpacing) {
            name().frame(maxWidth: .infinity, alignment: .leading)
            lockNote(reason).fixedSize()
            rowAction
        }
    }

    private func lockNote(_ reason: String) -> some View {
        Label(reason, systemImage: "lock.fill")
            .font(scale.rowMeta)
            .foregroundStyle(AppTheme.textSecondary)
    }

    @ViewBuilder
    private var disclosure: some View {
        if row.hasChildren {
            Button(action: actions.toggle) {
                Image(systemName: "chevron.right")
                    .font(scale.font(10, weight: .bold))
                    .foregroundStyle(AppTheme.textSecondary)
                    .rotationEffect(.degrees(row.isExpanded ? 90 : 0))
                    .motionAwareAnimation(AppTheme.Motion.quick, value: row.isExpanded)
                    .frame(width: columns.disclosure, height: columns.disclosure)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            Color.clear.frame(height: 1)
        }
    }

    private enum ProjectFit {
        case full, cut, hidden
    }

    private func nameLine(project fit: ProjectFit, showsCount: Bool = true, showsState: Bool = false) -> some View {
        HStack(spacing: ProcessColumns.nameSpacing) {
            Text(row.name)
                .font(scale.rowTitle)
                .foregroundStyle(row.isSearchContext ? AppTheme.textTertiary : AppTheme.textPrimary)
                .lineLimit(1)
                // Helpers of one app differ only at the end of their names.
                .truncationMode(.middle)
                .layoutPriority(1)
            if let project = row.context?.projectName {
                projectLabel(project, fit: fit)
            }
            if showsCount, let count = row.processCount { countPill(count) }
            if showsState, let state = row.context?.stateText { stateLabel(state) }
        }
    }

    @ViewBuilder
    private func projectLabel(_ project: String, fit: ProjectFit) -> some View {
        let label = Text(project)
            .font(scale.rowMeta)
            .foregroundStyle(AppTheme.textSecondary)
            .lineLimit(1)
            .truncationMode(.middle)
        switch fit {
        case .full: label
        // Offered only when the whole name has no room, so it always fills what is left.
        case .cut: label.frame(minWidth: 0, idealWidth: scale.scaled(64), maxWidth: .infinity, alignment: .leading)
        case .hidden: EmptyView()
        }
    }

    private func countPill(_ count: Int) -> some View {
        Text("\(count)")
            .font(scale.font(11, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(AppTheme.textSecondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(AppTheme.Fill.control, in: Capsule())
            .fixedSize()
            .help(row.countText ?? "")
    }

    private func stateLabel(_ text: String) -> some View {
        HStack(spacing: AppTheme.Spacing.xs) {
            if row.context?.isRunning == true {
                Circle()
                    .fill(AppTheme.success)
                    .frame(width: scale.space(6), height: scale.space(6))
            }
            Text(text)
                .font(scale.rowMeta)
                .monospacedDigit()
                .foregroundStyle(AppTheme.textTertiary)
                .lineLimit(1)
        }
        .fixedSize()
        .help(row.context?.stateHelp ?? row.helpText)
    }

    @ViewBuilder
    private var rowAction: some View {
        let showsTitle = columns.density == .wide
        if row.canQuit {
            ProcessRowButton(title: "Quit", symbol: "xmark", tint: AppTheme.textPrimary, showsTitle: showsTitle, action: actions.quit)
                .disabled(isQuitting)
        } else if row.opensInPaseo {
            ProcessRowButton(
                title: "Open in Paseo", symbol: "arrow.up.forward.app", tint: AppTheme.accent, showsTitle: showsTitle,
                action: actions.openInPaseo
            )
        }
    }

    // MARK: - Numbers

    private var memory: some View {
        HStack(spacing: ProcessColumns.barSpacing) {
            if let width = columns.memoryBar {
                ShareBar(fraction: row.memoryFraction, color: ProcessRowStyle.memoryBar(isTicked: row.isSelected).color, height: scale.space(6))
                    .frame(width: width)
                    .opacity(row.isSearchContext ? 0 : 1)
            }
            Text(row.memoryText)
                .font(scale.font(13, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(row.isSelected ? AppTheme.warmText : AppTheme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: columns.memoryText, alignment: .trailing)
        }
    }

    private var cpu: some View {
        HStack(spacing: ProcessColumns.barSpacing) {
            if let width = columns.cpuBar {
                ShareBar(fraction: row.cpuFraction, color: ProcessRowStyle.cpuBar(isHot: row.isCPUHot).color, height: scale.space(4))
                    .frame(width: width)
                    .opacity(row.isSearchContext || !row.hasCPUReading ? 0 : 1)
            }
            Text(row.cpuText)
                .font(scale.font(13, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(AppTheme.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: columns.cpuText, alignment: .trailing)
        }
    }
}

extension ProcessTreeRowView: Equatable {
    /// The actions only name the row, so equal data means an equal row.
    nonisolated static func == (lhs: ProcessTreeRowView, rhs: ProcessTreeRowView) -> Bool {
        lhs.row == rhs.row && lhs.columns == rhs.columns && lhs.isSelecting == rhs.isSelecting
            && lhs.isQuitting == rhs.isQuitting && lhs.isFocused == rhs.isFocused
    }
}

/// Around the row or line the keyboard is on.
struct ProcessFocusRing: View {
    var body: some View {
        RoundedRectangle(cornerRadius: AppTheme.Radius.row, style: .continuous)
            .strokeBorder(ProcessRowStyle.focusRing.color, lineWidth: 2)
            .allowsHitTesting(false)
    }
}

/// What a row can ask for; every closure already knows its process.
struct ProcessRowActions {
    let toggle: () -> Void
    let select: () -> Void
    let quit: () -> Void
    let openInPaseo: () -> Void
    let reveal: () -> Void
}

/// A small button inside a row; without room for words, a symbol with its title in the tooltip.
private struct ProcessRowButton: View {
    let title: String
    let symbol: String
    let tint: Color
    let showsTitle: Bool
    let action: () -> Void

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        Button(action: action) {
            Group {
                if showsTitle { Text(title) } else { Image(systemName: symbol) }
            }
            .font(scale.micro)
            .foregroundStyle(tint)
            .padding(.horizontal, showsTitle ? 10 : 6)
            .frame(minHeight: scale.space(22))
            .background(AppTheme.Fill.control, in: RoundedRectangle(cornerRadius: AppTheme.Radius.sm, style: .continuous))
        }
        .buttonStyle(PressableButtonStyle())
        .fixedSize()
        .help(title)
    }
}

/// Row colours as swatches, so the contrast tests read what is drawn.
enum ProcessRowStyle {
    /// Behind a ticked row: its memory can come back, so it is apricot.
    static let tickedWash = ThemeSwatch(
        light: RGBA(AppTheme.Swatch.warm.light.hex, alpha: 0.14), dark: RGBA(AppTheme.Swatch.warm.dark.hex, alpha: 0.12)
    )

    static let focusRing = AppTheme.Swatch.accent

    static func memoryBar(isTicked: Bool) -> ThemeSwatch {
        isTicked ? AppTheme.Swatch.warmText : AppTheme.Swatch.accent
    }

    static func cpuBar(isHot: Bool) -> ThemeSwatch {
        isHot ? AppTheme.Swatch.warning : AppTheme.Swatch.textTertiary
    }
}
