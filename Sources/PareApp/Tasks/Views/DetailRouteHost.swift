import SwiftUI

/// Page under, route over. With no route the page is untouched: every modifier here is then at its neutral value.
struct DetailRouteHost: ViewModifier {
    @ObservedObject var tasks: TaskCenter
    let destination: AppDestination
    /// Nil when a route has no screen; the page then stays.
    let screen: (DetailRoute) -> AnyView?

    func body(content: Content) -> some View {
        let route = tasks.route(for: destination)
        let routeScreen = route.flatMap(screen)
        let isCovered = routeScreen != nil
        // Mounted, so Back finds the same scroll position; disabled, so its shortcuts and Tab stops are off.
        content
            .opacity(isCovered ? 0 : 1)
            .allowsHitTesting(!isCovered)
            .accessibilityHidden(isCovered)
            .disabled(isCovered)
            .transformPreference(BottomBarKey.self) { if isCovered { $0 = [] } }
            // A page wider than the window (large text) must not stretch the route above it.
            .frame(minWidth: isCovered ? 0 : nil, maxWidth: isCovered ? .infinity : nil)
        // A sibling, not a wrapper: the page's layout never depends on this layer.
        ZStack {
            if let routeScreen {
                routeScreen
                    .environment(\.quitQuestion, tasks.quitQuestion(in: destination))
                    .transition(.opacity.combined(with: .offset(y: TaskScreenMetrics.routeRise)))
            }
        }
        .motionAwareAnimation(AppTheme.Motion.standard, value: route)
        .onChange(of: destination) { tasks.didReturn(to: $0) }
    }
}
