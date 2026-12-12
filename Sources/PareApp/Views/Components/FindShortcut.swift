import SwiftUI

/// Invisible ⌘F button that focuses a search field; attach with `.background`.
struct FindShortcut: View {
    let focus: FocusState<Bool>.Binding

    var body: some View {
        Button("Find") { focus.wrappedValue = true }
            .keyboardShortcut("f", modifiers: .command)
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
    }
}
