import AppKit
import SwiftUI

/// AppKit-hosted windows cannot rely on SwiftUI scenePhase. Observe only the hosting window.
struct WindowActivityObserver: NSViewRepresentable {
    @Binding var isActive: Bool

    func makeNSView(context: Context) -> ObserverNSView {
        let view = ObserverNSView()
        view.activity = $isActive
        return view
    }

    func updateNSView(_ nsView: ObserverNSView, context: Context) {
        nsView.activity = $isActive
    }

    final class ObserverNSView: NSView {
        var activity: Binding<Bool>?

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            let center = NotificationCenter.default
            for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didBecomeKeyNotification,
                         NSWindow.didResignKeyNotification] {
                if let window { center.removeObserver(self, name: name, object: window) }
                if let newWindow { center.addObserver(self, selector: #selector(refresh(_:)), name: name, object: newWindow) }
            }
            for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
                center.removeObserver(self, name: name, object: NSApp)
                if newWindow != nil { center.addObserver(self, selector: #selector(refresh(_:)), name: name, object: NSApp) }
            }
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // Defer binding writes until SwiftUI finishes attaching the representable.
            Task { @MainActor [weak self] in self?.refresh(nil) }
        }

        @objc private func refresh(_ notification: Notification?) {
            let active = NSApp.isActive && window?.isKeyWindow == true && window?.occlusionState.contains(.visible) == true
            if activity?.wrappedValue != active { activity?.wrappedValue = active }
        }
    }
}

/// Observes whether the hosting AppKit window is actually visible on screen (including unfocused
/// floating panels), pausing animations only when occluded, miniaturized, hidden, or closed.
struct WindowVisibilityObserver: NSViewRepresentable {
    @Binding var isVisible: Bool

    func makeNSView(context: Context) -> ObserverNSView {
        let view = ObserverNSView()
        view.visibility = $isVisible
        return view
    }

    func updateNSView(_ nsView: ObserverNSView, context: Context) {
        nsView.visibility = $isVisible
    }

    final class ObserverNSView: NSView {
        var visibility: Binding<Bool>?

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            let center = NotificationCenter.default
            let windowNotifications: [Notification.Name] = [
                NSWindow.didChangeOcclusionStateNotification,
                NSWindow.willMiniaturizeNotification,
                NSWindow.didDeminiaturizeNotification,
                NSWindow.willCloseNotification,
            ]
            for name in windowNotifications {
                if let window { center.removeObserver(self, name: name, object: window) }
                if let newWindow { center.addObserver(self, selector: #selector(refresh(_:)), name: name, object: newWindow) }
            }
            for name in [NSApplication.didHideNotification, NSApplication.didUnhideNotification] {
                center.removeObserver(self, name: name, object: NSApp)
                if newWindow != nil { center.addObserver(self, selector: #selector(refresh(_:)), name: name, object: NSApp) }
            }
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            Task { @MainActor [weak self] in self?.refresh(nil) }
        }

        @objc private func refresh(_ notification: Notification?) {
            let forceHidden = notification?.name == NSWindow.willMiniaturizeNotification
                || notification?.name == NSWindow.willCloseNotification
                || notification?.name == NSApplication.didHideNotification
            let visible: Bool
            if forceHidden || NSApp.isHidden {
                visible = false
            } else if let window {
                visible = window.isVisible && !window.isMiniaturized && window.occlusionState.contains(.visible)
            } else {
                visible = false
            }
            if visibility?.wrappedValue != visible { visibility?.wrappedValue = visible }
        }
    }
}
