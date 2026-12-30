import AppKit
import SwiftUI

/// Captures a trigger button's AppKit view so its exact window-space frame can be resolved
/// at click time without relying on SwiftUI preferences crossing an NSScrollView boundary.
@MainActor
final class ViewAnchorBox {
    weak var view: NSView?

    func swiftUIFrameInWindow() -> CGRect? {
        guard let view, let window = view.window, let content = window.contentView else { return nil }
        let rect = view.convert(view.bounds, to: nil)
        let height = content.bounds.height
        return CGRect(
            x: rect.minX,
            y: height - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }
}

struct ViewAnchorReader: NSViewRepresentable {
    let box: ViewAnchorBox
    func makeNSView(context: Context) -> NSView {
        let view = PassiveAnchorView()
        box.view = view
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {
        box.view = view
    }

    private final class PassiveAnchorView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
