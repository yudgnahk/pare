import SwiftUI

/// A page over a destination with Back and facts, and no phases or footer.
struct SubPageScreen<Content: View>: View {
    let header: TaskHeaderModel
    let onBack: () -> Void
    @ViewBuilder var content: () -> Content

    @Namespace private var focusScope
    @AccessibilityFocusState private var titleFocused: Bool
    @State private var contentClaimsKeys = false

    var body: some View {
        VStack(spacing: 0) {
            TaskHeaderBar(header: header, onBack: onBack, titleFocus: $titleFocused)
                .focusSection()
            TaskHairline()
            TaskContentColumn(focusScope: focusScope, content: content)
                .focusSection()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(TaskKeyCatcher(onEscape: contentClaimsKeys ? nil : onBack, onReturn: nil))
        .focusScope(focusScope)
        .onPreferenceChange(TaskKeyClaimKey.self) { contentClaimsKeys = $0 }
        .onAppear {
            titleFocused = true
            TaskAnnouncer.post(header.announcement)
        }
    }
}
