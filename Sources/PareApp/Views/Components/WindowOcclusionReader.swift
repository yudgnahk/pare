import AppKit
import SwiftUI

/// Reports whether the hosting window is visible on screen, now and on every occlusion change.
struct WindowOcclusionReader: NSViewRepresentable {
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> OcclusionView {
        let view = OcclusionView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: OcclusionView, context: Context) {
        view.onChange = onChange
    }

    final class OcclusionView: NSView {
        var onChange: ((Bool) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
            guard let window else { return }
            NotificationCenter.default.addObserver(
                self, selector: #selector(occlusionChanged),
                name: NSWindow.didChangeOcclusionStateNotification, object: window
            )
            occlusionChanged()
        }

        @objc private func occlusionChanged() {
            guard let window else { return }
            onChange?(window.occlusionState.contains(.visible))
        }
    }
}
