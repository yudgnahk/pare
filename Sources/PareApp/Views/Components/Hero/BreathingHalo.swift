import AppKit
import QuartzCore
import SwiftUI

/// Shape of the orb's glow: a soft-edged disc, in units of the orb's diameter.
enum HaloProfile {
    static let discRadius = 0.56
    static let softness = 0.08
    /// Side of the glow's box; the edge has faded out three softness widths past the disc.
    static let extent = 2 * (discRadius + 3 * softness)
    static let restOpacity = 0.20
    static let hoverOpacity = 0.30
    static let restScale = 0.97
    static let peakScale = 1.04
    static let brightenDuration = 0.18
    static let settleDuration = 0.3

    /// Strength of the glow, 0...1, at a fraction of the box's half side: the edge of a Gaussian-blurred disc.
    static func strength(atFraction fraction: Double) -> Double {
        let radius = fraction * extent / 2
        // A round edge blurs inward: its half-strength point sits this far inside the disc.
        let edge = discRadius - softness * softness / (2 * discRadius)
        return 0.5 * erfc((radius - edge) / (softness * 2.0.squareRoot()))
    }

    /// Gradient stops from the centre to the edge of the box; the last one is fully clear.
    static let stops: [(location: Double, strength: Double)] = {
        let flatUntil = (discRadius - 3 * softness) / (extent / 2)
        let steps = 14
        let edge = (0..<steps).map { index -> (location: Double, strength: Double) in
            let location = flatUntil + (1 - flatUntil) * Double(index) / Double(steps)
            return (location, strength(atFraction: location))
        }
        return [(0, 1)] + edge + [(1, 0)]
    }()
}

/// The orb's glow as one Core Animation layer, so the render server breathes it while the app sleeps.
struct BreathingHalo: NSViewRepresentable {
    let isLooping: Bool
    let isBrightened: Bool

    func makeNSView(context: Context) -> HaloView {
        let view = HaloView()
        view.setBrightened(isBrightened, animated: false)
        view.setLooping(isLooping, settle: false)
        return view
    }

    func updateNSView(_ view: HaloView, context: Context) {
        view.setBrightened(isBrightened, animated: true)
        view.setLooping(isLooping, settle: !context.environment.accessibilityReduceMotion)
    }

    final class HaloView: NSView {
        private static let breatheKey = "breathe"
        private let gradient = CAGradientLayer()
        private var isLooping = false
        private var isBrightened = false

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            clipsToBounds = false
            layer?.masksToBounds = false
            gradient.type = .radial
            gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
            gradient.endPoint = CGPoint(x: 1, y: 1)
            gradient.locations = HaloProfile.stops.map { NSNumber(value: $0.location) }
            gradient.opacity = Self.opacity(brightened: false)
            gradient.setAffineTransform(CGAffineTransform(scaleX: HaloProfile.restScale, y: HaloProfile.restScale))
            layer?.addSublayer(gradient)
            setAccessibilityElement(false)
            applyColors()
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        // The glow is decoration over a button: clicks must reach the button.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            withoutActions {
                gradient.bounds = CGRect(origin: .zero, size: bounds.size)
                gradient.position = CGPoint(x: bounds.midX, y: bounds.midY)
            }
        }

        // Core Animation drops a layer's animations when it leaves its window.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            applyColors()
            syncLoop(settle: false)
        }

        // A CGColor is fixed once made; a light/dark switch needs new ones.
        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            applyColors()
        }

        func setLooping(_ looping: Bool, settle: Bool) {
            isLooping = looping
            syncLoop(settle: settle)
        }

        func setBrightened(_ brightened: Bool, animated: Bool) {
            guard brightened != isBrightened else { return }
            isBrightened = brightened
            let target = Self.opacity(brightened: brightened)
            let shown = gradient.presentation()?.opacity ?? gradient.opacity
            withoutActions { gradient.opacity = target }
            guard animated else { return }
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = shown
            fade.toValue = target
            fade.duration = HaloProfile.brightenDuration
            gradient.add(fade, forKey: "brighten")
        }

        private func syncLoop(settle: Bool) {
            let wanted = isLooping && window != nil
            let running = gradient.animation(forKey: Self.breatheKey) != nil
            if wanted, !running {
                gradient.add(Self.breathe(), forKey: Self.breatheKey)
            } else if !wanted, running {
                let shown = gradient.presentation()?.value(forKeyPath: "transform.scale")
                gradient.removeAnimation(forKey: Self.breatheKey)
                if settle, let shown { gradient.add(Self.settle(from: shown), forKey: "settle") }
            }
        }

        private func applyColors() {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                guard let base = AppTheme.Swatch.accentBright.nsColor.usingColorSpace(.sRGB) else { return }
                let colors = HaloProfile.stops.map {
                    base.withAlphaComponent($0.strength * HaloProfile.hoverOpacity).cgColor
                }
                withoutActions { gradient.colors = colors }
            }
        }

        private func withoutActions(_ change: () -> Void) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            change()
            CATransaction.commit()
        }

        // Colours carry the hover strength; the layer's opacity dims them at rest.
        private static func opacity(brightened: Bool) -> Float {
            brightened ? 1 : Float(HaloProfile.restOpacity / HaloProfile.hoverOpacity)
        }

        private static func breathe() -> CABasicAnimation {
            let animation = CABasicAnimation(keyPath: "transform.scale")
            animation.fromValue = HaloProfile.restScale
            animation.toValue = HaloProfile.peakScale
            animation.duration = AppTheme.Motion.breathePeriod
            animation.autoreverses = true
            animation.repeatCount = .infinity
            animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            return animation
        }

        private static func settle(from shown: Any) -> CABasicAnimation {
            let animation = CABasicAnimation(keyPath: "transform.scale")
            animation.fromValue = shown
            animation.toValue = HaloProfile.restScale
            animation.duration = HaloProfile.settleDuration
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
            return animation
        }
    }
}
