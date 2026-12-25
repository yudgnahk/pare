import SwiftUI

/// Always-visible left navigation — fixed column, not collapsible SplitView.
struct SidebarView: View {
    @Binding var selection: AppDestination
    @Environment(\.pareDisplayScale) private var scale
    @Environment(\.isSnapshotRendering) private var isSnapshotRendering
    @ObservedObject var volume: VolumeUsageModel
    /// Only `TaskCenter`: a view model here would redraw the sidebar on every progress tick.
    @ObservedObject var tasks: TaskCenter
    @State private var hovered: AppDestination?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Leave room for window traffic lights over the sidebar (hidden title bar).
            Color.clear
                .frame(height: 12)

            brandHeader
                .padding(.horizontal, 16)
                .padding(.top, 30)
                .padding(.bottom, 20)

            pageList

            footer
                .padding(.horizontal, 12)
                .padding(.bottom, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(sidebarBackground)
        .onAppear { volume.refresh() }
        .onChange(of: selection) { _ in volume.refresh() }
    }

    /// Scrolls only when large text or a short window leaves it no room; the selected page stays in sight.
    private var pageList: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(SidebarSection.allCases) { section in
                        sectionBlock(section)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 24)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            // The height changes with the window and when the disk card arrives.
            .background(GeometryReader { area in
                Color.clear.onChange(of: area.size.height) { _ in showSelection(with: proxy) }
            })
            .onAppear { showSelection(with: proxy) }
            .onChange(of: selection) { _ in showSelection(with: proxy) }
            .onChange(of: scale) { _ in showSelection(with: proxy) }
        }
    }

    private static let layoutDelay: TimeInterval = 0.05
    /// Kept between the selected row and the list's edge after a scroll.
    private static let revealMargin = AppTheme.Spacing.sm

    /// No anchor, so a row already in sight does not move; later, so the new layout is in place.
    private func showSelection(with proxy: ScrollViewProxy) {
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.layoutDelay) { proxy.scrollTo(selection) }
    }

    private var brandHeader: some View {
        HStack(spacing: 10) {
            PareBrandLogo(size: 34)
            Text("Pare")
                .font(scale.font(16, weight: .bold, design: .rounded))
                .foregroundStyle(AppTheme.textPrimary)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Pare")
    }

    private func sectionBlock(_ section: SidebarSection) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(section.rawValue.uppercased())
                .font(scale.eyebrow)
                .tracking(1.1)
                .foregroundStyle(AppTheme.textTertiary)
                .padding(.horizontal, 10)
                .padding(.bottom, 4)

            ForEach(section.destinations) { destination in
                sidebarRow(destination)
                    .padding(.vertical, Self.revealMargin)
                    .id(destination)
                    .padding(.vertical, -Self.revealMargin)
            }
        }
    }

    private func sidebarRow(_ destination: AppDestination) -> some View {
        let selected = selection == destination
        let isHovered = hovered == destination && !selected
        let mark = SidebarMark(status: tasks.markedStatus(for: destination), activity: tasks.activities[destination])
        return Button {
            withAnimation(AppTheme.Motion.standard) {
                selection = destination
            }
        } label: {
            HStack(spacing: 10) {
                IconTile(symbol: destination.systemImage, swatch: DestinationStyle.swatch(for: destination), size: 24)

                Text(destination.title)
                    .font(scale.font(14, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? AppTheme.textPrimary : AppTheme.textSecondary)
                    .lineLimit(1)

                Spacer(minLength: 0)

                // Always reserved, so a mark never moves or shortens the title.
                Color.clear
                    .frame(width: SidebarMark.size, height: SidebarMark.size)
                    .overlay {
                        if let symbol = mark?.symbol { SidebarActivityMark(symbol: symbol) }
                    }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(rowBackground(selected: selected, hovered: isHovered))
            .contentShape(RoundedRectangle(cornerRadius: AppTheme.Radius.row, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { inside in hovered = inside ? destination : (hovered == destination ? nil : hovered) }
        .animation(AppTheme.Motion.quick, value: selected)
        .animation(AppTheme.Motion.quick, value: isHovered)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityValue(mark?.spokenValue ?? "")
        .help(mark?.tooltip ?? destination.sidebarHelp)
    }

    private func rowBackground(selected: Bool, hovered: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: AppTheme.Radius.row, style: .continuous)
        return shape
            .fill(selected ? AppTheme.accent.opacity(0.14) : (hovered ? AppTheme.Fill.subtle : Color.clear))
            .overlay(shape.strokeBorder(selected ? AppTheme.accent.opacity(0.22) : Color.clear, lineWidth: 1))
    }

    @ViewBuilder
    private var footer: some View {
        if let usage = volume.usage {
            StorageMeter(usage: usage, header: volume.header)
                .padding(12)
                .background(
                    AppTheme.Fill.subtle,
                    in: RoundedRectangle(cornerRadius: AppTheme.Radius.md, style: .continuous)
                )
                .help("Startup disk usage")
        }
    }

    private var sidebarBackground: some View {
        ZStack(alignment: .top) {
            if isSnapshotRendering {
                AppTheme.sidebar
            } else {
                SidebarMaterial()
            }

            // Brand gradient over vibrancy; textSecondary must stay >= 4.5:1 at every stop (0.18 top is the tightest).
            LinearGradient(
                stops: [
                    .init(color: AppTheme.accent.opacity(0.18), location: 0.0),
                    .init(color: AppTheme.accent.opacity(0.08), location: 0.45),
                    .init(color: AppTheme.accentDeep.opacity(0.05), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            HStack {
                Spacer()
                Rectangle()
                    .fill(AppTheme.Hairline.standard)
                    .frame(width: 1)
            }
        }
        .ignoresSafeArea()
    }
}
