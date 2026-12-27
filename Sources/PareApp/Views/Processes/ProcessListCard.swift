import AppKit
import SwiftUI
import PareCore

/// A row to scroll into view; the count makes a second request for one row a new one.
struct ProcessRevealRequest: Equatable {
    let id: ProcessID
    let count: Int
}

/// The toolbar and the outline with its sortable header, or why there is none.
struct ProcessListCard: View {
    /// Not observed here: the page passes `screen` once per change.
    let viewModel: ProcessMonitorViewModel
    let screen: ProcessScreenModel
    let hostID: UUID
    /// What the floating quit bar covers at the bottom.
    let bottomInset: CGFloat
    var reveal: ProcessRevealRequest?

    @Environment(\.pareDisplayScale) private var scale
    @Environment(\.snapshotHoveredProcess) private var snapshotHoveredProcess
    @Environment(\.snapshotFocusedProcess) private var snapshotFocusedProcess
    @Environment(\.snapshotFocusesMacOSLine) private var snapshotFocusesMacOSLine
    /// Follows the keyboard's row, on a key only: a sample never moves VoiceOver.
    @AccessibilityFocusState private var spokenRow: ProcessID?
    @AccessibilityFocusState private var speaksMacOSLine: Bool
    /// What a scroll bar that is always shown takes from the rows; the header leaves it out too.
    @State private var scrollerInset: CGFloat = 0

    var body: some View {
        GeometryReader { geometry in
            GlassCard(padding: 0, cornerRadius: AppTheme.Radius.lg) {
                content(ProcessColumns(listWidth: geometry.size.width, scale: scale), width: geometry.size.width)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.lg, style: .continuous))
            }
        }
        // A sample can arrive inside the quit bar's animation; rows, bars and numbers still snap.
        .transaction { $0.animation = nil }
    }

    private func content(_ columns: ProcessColumns, width: CGFloat) -> some View {
        VStack(spacing: 0) {
            if screen.processCount > 0 {
                ProcessListToolbar(viewModel: viewModel, screen: screen, density: columns.density)
            }
            // Always there, so the pointer is never left counted as over a table that is gone.
            // Without the toolbar: a pointer resting on it would hold the order for nothing.
            ScrollViewReader { scroller in
                VStack(spacing: 0) { table(columns, width: width) }
                    .contentShape(Rectangle())
                    .onHover { viewModel.setAiming($0, at: .pointer, host: hostID) }
                    .background(keyReader(scroller))
                    .onChange(of: reveal) { request in
                        guard let request else { return }
                        // Once a cleared filter has laid its rows out; centred, clear of the quit bar.
                        DispatchQueue.main.async { scroller.scrollTo(request.id, anchor: .center) }
                    }
            }
        }
    }

    // MARK: - Keyboard

    private func keyReader(_ scroller: ScrollViewProxy) -> some View {
        ProcessListKeyReader(
            hasRows: !screen.rows.isEmpty || screen.macOSLine != nil,
            isAsking: screen.quitBar?.questionID != nil,
            asksNow: { viewModel.isAsking },
            onFocus: { isFocused, arrived in
                viewModel.setListFocused(isFocused, host: hostID)
                if isFocused, arrived { reveal(in: scroller) }
            },
            onKey: { key in
                guard viewModel.press(key, host: hostID) else { return false }
                reveal(in: scroller)
                return true
            }
        )
    }

    /// Once the rows of this change are laid out.
    private func reveal(in scroller: ScrollViewProxy) {
        DispatchQueue.main.async {
            // It stands below the scrolling rows, so it is always in view.
            speaksMacOSLine = viewModel.screen.focusedMacOSLines.contains(hostID)
            guard let row = viewModel.screen.focusedRows[hostID] else { return }
            scroller.scrollTo(row)
            spokenRow = row
        }
    }

    @ViewBuilder
    private func table(_ columns: ProcessColumns, width: CGFloat) -> some View {
        if case .error(let message) = screen.loadState, screen.processCount == 0 {
            ProcessesUnavailableView(title: nil, message: message)
        } else {
            VStack(spacing: 0) {
                if case .error(let message) = screen.loadState {
                    ErrorBanner(message: message)
                        .padding(.horizontal, AppTheme.Spacing.lg)
                        .padding(.vertical, AppTheme.Spacing.sm)
                }
                if let text = screen.emptyText {
                    ProcessNoMatchView(text: text, buttonTitle: viewModel.query.isEmpty ? "Show All" : "Clear") { viewModel.showAll() }
                } else {
                    outline(columns, width: width)
                }
            }
        }
    }

    @ViewBuilder
    private func outline(_ columns: ProcessColumns, width: CGFloat) -> some View {
        header(columns)
        rows(columns)
            .onPreferenceChange(RowsWidthKey.self) { rows in
                scrollerInset = rows.map { max(0, width - $0) } ?? 0
            }
        if let line = screen.macOSLine {
            ProcessMacOSLineView(line: line, isFocused: screen.focusedMacOSLines.contains(hostID) || snapshotFocusesMacOSLine) {
                viewModel.toggleMacOS()
            }
            .accessibilityFocused($speaksMacOSLine)
            // The line, not the rows, stands above the floating quit bar.
            Color.clear.frame(height: bottomInset)
        }
    }

    // MARK: - Header

    private func header(_ columns: ProcessColumns) -> some View {
        TableHeaderRow(spacing: ProcessColumns.spacing) {
            Color.clear.frame(width: columns.control, height: 1)
            Text("Name")
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            sortButton("Memory", by: .memory, width: columns.memory, help: ProcessFormat.memoryHelp)
            sortButton("CPU", by: .cpu, width: columns.cpu, help: ProcessFormat.cpuHelp)
        }
        .padding(.trailing, scrollerInset)
        .background(alignment: .trailing) {
            AppTheme.tableHeaderBackground.frame(width: scrollerInset)
        }
    }

    private func sortButton(_ title: String, by sort: ProcessSort, width: CGFloat, help: String) -> some View {
        let isSorted = screen.sort == sort
        return Button { viewModel.sort = sort } label: {
            HStack(spacing: 3) {
                Text(title)
                if isSorted {
                    Image(systemName: "arrow.down")
                        .font(scale.font(9, weight: .bold))
                        .foregroundStyle(AppTheme.accent)
                }
            }
            .lineLimit(1)
            .fixedSize()
            .frame(width: width, alignment: .trailing)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(Self.headerLabel(title, isSorted: isSorted))
        .accessibilityHint(isSorted ? "" : "Sorts by \(title).")
    }

    static func headerLabel(_ title: String, isSorted: Bool) -> String {
        isSorted ? title + ", sorted descending" : title
    }

    // MARK: - Rows

    private func rows(_ columns: ProcessColumns) -> some View {
        let focused = screen.focusedRows[hostID] ?? snapshotFocusedProcess
        return ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(screen.rows) { row in
                    ProcessTreeRowView(
                        row: row, columns: columns, isSelecting: screen.isSelecting, isQuitting: viewModel.isQuitting,
                        isFocused: focused == row.id, startsHovered: snapshotHoveredProcess == row.id, actions: actions(for: row.id)
                    )
                    .equatable()
                    .accessibilityFocused($spokenRow, equals: row.id)
                }
            }
            .padding(.vertical, AppTheme.Spacing.xs)
            .background {
                GeometryReader { Color.clear.preference(key: RowsWidthKey.self, value: $0.size.width) }
            }
        }
        // Room for the floating quit bar; an inset, so a row scrolled into view stops above it.
        .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: screen.macOSLine == nil ? bottomInset : 0) }
    }

    private func actions(for id: ProcessID) -> ProcessRowActions {
        ProcessRowActions(
            toggle: { viewModel.toggle(id) },
            select: { viewModel.toggleSelection(id) },
            quit: { viewModel.requestQuit(only: id) },
            openInPaseo: { viewModel.openInPaseo(id) },
            reveal: { reveal(id) }
        )
    }

    private func reveal(_ id: ProcessID) {
        guard let path = viewModel.finderPath(of: id) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }
}

private struct RowsWidthKey: PreferenceKey {
    static let defaultValue: CGFloat? = nil
    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) {
        value = nextValue() ?? value
    }
}

/// No process list; Activity Monitor may still have one.
struct ProcessesUnavailableView: View {
    let title: String?
    let message: String

    var body: some View {
        EmptyStateView(
            icon: "exclamationmark.triangle",
            title: title,
            message: message,
            tint: AppTheme.warning,
            actions: [.init(title: "Open Activity Monitor", icon: "waveform.path.ecg") {
                DiagnosticActionPerformer.openActivityMonitor()
            }]
        )
    }
}
