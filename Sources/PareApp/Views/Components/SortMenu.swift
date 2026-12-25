import SwiftUI

/// "Sort: …" menu of a filter bar; picking the current field again flips its direction.
struct SortMenu<Field>: View
where Field: CaseIterable & Hashable & RawRepresentable, Field.RawValue == String, Field.AllCases: RandomAccessCollection {
    let selected: Field
    let isAscending: Bool
    let onSelect: (Field) -> Void
    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        Menu {
            ForEach(Field.allCases, id: \.self) { field in
                Button {
                    onSelect(field)
                } label: {
                    if field == selected {
                        Label(
                            "\(field.rawValue) \(isAscending ? "↑" : "↓")",
                            systemImage: isAscending ? "arrow.up" : "arrow.down"
                        )
                    } else {
                        Text(field.rawValue)
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.up.arrow.down")
                Text("Sort: \(selected.rawValue)")
            }
            .font(scale.caption)
            .foregroundStyle(AppTheme.textSecondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(AppTheme.Fill.subtle, in: RoundedRectangle(cornerRadius: AppTheme.Radius.chip, style: .continuous))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }
}
