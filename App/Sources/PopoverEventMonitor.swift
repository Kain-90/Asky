import AppKit
import SwiftUI

/// The coordinator owns the monitors. SwiftUI replaces the callbacks on every update so
/// keyboard actions always see the current menu items.
struct PopoverEventMonitor: NSViewRepresentable {
    let enabled: Bool
    let contentView: @MainActor () -> NSView?
    let dismiss: @MainActor () -> Void
    let onKeyDown: @MainActor (NSEvent) -> Bool

    @MainActor
    final class Coordinator {
        private let popover = LocalPopoverDismissMonitor()
        private var globalPress: Any?
        private var current: PopoverEventMonitor?

        func update(_ configuration: PopoverEventMonitor) {
            guard configuration.enabled else { stop(); return }
            let installed = current != nil
            current = configuration
            guard !installed else { return }
            popover.start(views: { [weak self] in [self?.current?.contentView()] },
                          onKeyDown: { [weak self] in self?.current?.onKeyDown($0) ?? false },
                          dismiss: { [weak self] in self?.current?.dismiss() })
            globalPress = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                Task { @MainActor in
                    guard !ScreenshotSelectionOverlaySession.isOverlayVisible else { return }
                    self?.current?.dismiss()
                }
            }
        }

        func stop() {
            popover.stop()
            if let globalPress { NSEvent.removeMonitor(globalPress) }
            globalPress = nil
            current = nil
        }

        isolated deinit { stop() }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) { context.coordinator.update(self) }
    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) { coordinator.stop() }
}
