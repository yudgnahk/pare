import AppKit
import SwiftUI

/// The Smart Scan call to action: a luminous seafoam orb with a slow breathing halo.
struct ScanOrbButton: View {
    let title: String
    var subtitle: String? = nil
    var diameter: CGFloat
    let action: () -> Void

    @State private var hovering = false
    @State private var windowVisible = false
    @State private var appActive = NSApplication.shared.isActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isSnapshotRendering) private var isSnapshotRendering
    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        Button(action: action) {
            ZStack {
                halo

                Circle()
                    .fill(AppTheme.ctaGradient)
                    .overlay(
                        Circle()
                            .fill(
                                RadialGradient(
                                    colors: [AppTheme.sheen.opacity(0.28), .clear],
                                    center: UnitPoint(x: 0.35, y: 0.2),
                                    startRadius: 0,
                                    endRadius: diameter * 0.6
                                )
                            )
                    )
                    .overlay(Circle().strokeBorder(AppTheme.sheen.opacity(0.22), lineWidth: 1))
                    .shadow(color: AppTheme.accentDeep.opacity(0.45), radius: 22, y: 12)
                    .frame(width: discSide, height: discSide)

                label
            }
            .frame(width: diameter, height: diameter)
            .scaleEffect(hovering ? 1.03 : 1)
            .animation(AppTheme.Motion.standard, value: hovering)
            .contentShape(Circle())
        }
        .buttonStyle(PressableButtonStyle(pressedScale: 0.96))
        .onHover { hovering = $0 }
        .background(WindowOcclusionReader { visible in
            windowVisible = visible
            appActive = NSApplication.shared.isActive
        })
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            appActive = true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            appActive = false
        }
        .keyboardShortcut(.defaultAction)
        .accessibilityLabel(title)
        .help("Scan this Mac for reclaimable space")
    }

    // The orb is drawn at the halo disc's size; without its own frame the wider halo layer would stretch it.
    private var discSide: CGFloat { diameter * 2 * HaloProfile.discRadius }

    @ViewBuilder
    private var halo: some View {
        if isSnapshotRendering {
            // Snapshot scenes keep the circle they were rendered with.
            Circle()
                .fill(AppTheme.accentBright.opacity(HaloProfile.restOpacity))
                .frame(width: discSide, height: discSide)
                .scaleEffect(HaloProfile.restScale)
                .blur(radius: diameter * HaloProfile.softness)
        } else {
            BreathingHalo(
                isLooping: MotionPolicy.shouldLoop(
                    windowVisible: windowVisible, appActive: appActive, reduceMotion: reduceMotion
                ),
                isBrightened: hovering
            )
            .frame(width: diameter * HaloProfile.extent, height: diameter * HaloProfile.extent)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private var label: some View {
        VStack(spacing: 4) {
            Image(systemName: "sparkles")
                .font(scale.font(22, weight: .semibold))
            Text(title)
                .font(scale.font(24, weight: .bold, design: .rounded))
            if let subtitle {
                Text(subtitle)
                    .font(scale.font(11, weight: .semibold))
            }
        }
        .foregroundStyle(AppTheme.onAccent)
    }
}
