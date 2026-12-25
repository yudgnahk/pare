import SwiftUI
import PareCore

/// Search field plus Kind and Size menu pickers for the current Disk Analyzer level.
struct DiskFilterBar: View {
    @Binding var search: String
    @Binding var kindFilter: DiskKind?
    @Binding var sizeFloor: DiskSizeFloor
    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        HStack(spacing: 12) {
            SearchField(placeholder: "Search this folder", text: $search)
            kindPicker
            sizePicker
            Spacer(minLength: 0)
        }
    }

    private var kindPicker: some View {
        Picker("Kind", selection: $kindFilter) {
            Text("Any Kind").tag(DiskKind?.none)
            ForEach(DiskKind.allCases, id: \.self) { kind in
                Text(kind.label).tag(DiskKind?.some(kind))
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .font(scale.caption)
        .fixedSize()
    }

    private var sizePicker: some View {
        Picker("Size", selection: $sizeFloor) {
            ForEach(DiskSizeFloor.allCases, id: \.self) { floor in
                Text(Self.label(for: floor)).tag(floor)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .font(scale.caption)
        .fixedSize()
    }

    private static func label(for floor: DiskSizeFloor) -> String {
        switch floor {
        case .any: return "Any Size"
        case .oneMB: return "\u{2265} 1 MB"
        case .oneHundredMB: return "\u{2265} 100 MB"
        case .oneGB: return "\u{2265} 1 GB"
        }
    }
}

#if DEBUG
private struct DiskFilterBarPreviewHost: View {
    @State private var search = ""
    @State private var kindFilter: DiskKind?
    @State private var sizeFloor: DiskSizeFloor = .any

    var body: some View {
        DiskFilterBar(search: $search, kindFilter: $kindFilter, sizeFloor: $sizeFloor)
            .padding(24)
    }
}

struct DiskFilterBar_Previews: PreviewProvider {
    static var previews: some View {
        Group {
            DiskFilterBarPreviewHost()
                .environment(\.colorScheme, .light)
                .background(AppTheme.base)
                .previewDisplayName("Light")
            DiskFilterBarPreviewHost()
                .environment(\.colorScheme, .dark)
                .background(AppTheme.base)
                .previewDisplayName("Dark")
        }
    }
}
#endif
