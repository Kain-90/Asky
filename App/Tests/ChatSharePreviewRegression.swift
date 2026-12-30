import AppKit
import LocalStore
import SwiftUI
import Theme

/// Exercise the share window without ordering it, opening a save panel or changing the general pasteboard.
@main @MainActor
enum ChatSharePreviewRegression {
    static func main() async throws {
        precondition(NSApplication.shared.setActivationPolicy(.prohibited) && Keychain().isIsolated)
        NSApp.finishLaunching()
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(getpid()), "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        let folder = URL(filePath: ProcessInfo.processInfo.environment["ASKY_SHARE_PREVIEW"] ?? "build/share-preview")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let destination = FileManager.default.temporaryDirectory.appending(path: "saved.png")
        let large = NSRect(x: 0, y: 0, width: 1920, height: 1200)
        precondition(ChatShareLayout.frame(visible: large).height == 860)
        let small = NSRect(x: -1280, y: 20, width: 1280, height: 640)
        for visible in [large, small, NSRect(x: -1365, y: 31, width: 1365, height: 961)] {
            checkPlacement(ChatShareLayout.frame(visible: visible), source: visible, visible: visible)
        }
        for x in [small.minX, small.maxX - 100] {
            for y in [small.minY, small.maxY - 100] {
                let corner = NSRect(x: x, y: y, width: 100, height: 100)
                checkPlacement(ChatShareLayout.frame(visible: small, centeredOn: corner), source: corner, visible: small)
            }
        }

        let usage = UsageSnapshot(records: [], period: .week, page: 0)
        for legacy in [false, true] {
            SurfaceCompatibility.state.liquidGlassEnabled = !legacy
            let controller = ChatShareWindowController(imageActions: .init(copy: { data in
                pasteboard.clearContents()
                return pasteboard.setData(data, forType: .png)
            }, save: { data, _ in
                try data.write(to: destination, options: .atomic)
                return destination
            }))
            controller.show(usage: usage, colorScheme: .light)
            let window = controller.window!
            let root = window.contentView!
            if legacy { precondition((root as? LegacySurfaceContainerView)?.effectView.blendingMode == .behindWindow) }
            try await settle(root)
            let frame = window.frame
            precondition(!window.isVisible && !NSApp.isActive && window.screen!.visibleFrame.contains(frame))
            try capture(root, folder, legacy ? "usage-legacy" : "usage")

            try await press("share-copy", root)
            try await press("share-save", root)
            let saved = try Data(contentsOf: destination)
            let copy = pasteboard.data(forType: .png)!
            precondition(saved == copy, "Copy and save must produce identical PNG bytes")
            comparePixels(saved, copy)
            try FileManager.default.removeItem(at: destination)

            try await press("share-theme", root)
            precondition(window.frame == frame)
            try capture(root, folder, legacy ? "usage-legacy-dark" : "usage-dark")
            controller.dismiss()
        }
        SurfaceCompatibility.state.liquidGlassEnabled = true
        precondition(!NSApp.isActive && !NSApp.windows.contains(where: \.isVisible))
        precondition(Keychain.systemOperationCount == 0)
        print("PASS share preview, system credential operations = 0")
    }

    static func checkPlacement(_ frame: NSRect, source: NSRect, visible: NSRect) {
        let expectedWidth = ChatShareLayout.width + (source.midX.rounded() == source.midX ? 0 : 1)
        precondition(frame.width == expectedWidth && visible.contains(frame))
        let bounds = visible.insetBy(dx: 16, dy: 24)
        let x = min(max(source.midX, bounds.minX + frame.width / 2), bounds.maxX - frame.width / 2)
        let y = min(max(source.midY, bounds.minY + frame.height / 2), bounds.maxY - frame.height / 2)
        precondition(abs(frame.midX - x) <= 0.5 && abs(frame.midY - y) <= 0.5, "Misaligned \(frame) vs \(source)")
    }

    static func comparePixels(_ a: Data, _ b: Data) {
        let first = NSBitmapImageRep(data: a)!
        let second = NSBitmapImageRep(data: b)!
        precondition(first.pixelsWide == second.pixelsWide && first.pixelsHigh == second.pixelsHigh)
        precondition(first.bitsPerPixel == 32 && second.bitsPerPixel == 32)
        for row in 0..<first.pixelsHigh {
            let lhs = first.bitmapData!.advanced(by: row * first.bytesPerRow)
            let rhs = second.bitmapData!.advanced(by: row * second.bytesPerRow)
            precondition(memcmp(lhs, rhs, first.pixelsWide * 4) == 0, "PNG pixels differ on row \(row)")
        }
    }

    static func settle(_ view: NSView) async throws {
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(350))
        view.layoutSubtreeIfNeeded()
    }

    static func views<T: NSView>(_ type: T.Type, _ root: NSView) -> [T] {
        var result: [T] = []
        if let view = root as? T { result.append(view) }
        for child in root.subviews { result += views(type, child) }
        return result
    }

    static func press(_ id: String, _ root: NSView) async throws {
        var seen = Set<ObjectIdentifier>()
        func find(_ node: NSObject) -> NSObject? {
            guard seen.insert(ObjectIdentifier(node)).inserted else { return nil }
            func read(_ selector: Selector) -> AnyObject? {
                guard node.responds(to: selector) else { return nil }
                return node.perform(selector)?.takeUnretainedValue()
            }
            if read(#selector(NSAccessibilityProtocol.accessibilityIdentifier)) as? String == id { return node }
            let children = read(#selector(NSAccessibilityProtocol.accessibilityChildren)) as? [NSObject] ?? []
            for child in children { if let result = find(child) { return result } }
            if let view = node as? NSView {
                for child in view.subviews { if let result = find(child) { return result } }
            }
            return nil
        }
        let selector = #selector(NSAccessibilityProtocol.accessibilityPerformPress)
        guard let target = find(root), target.responds(to: selector) else { preconditionFailure(id) }
        _ = target.perform(selector)
        try await settle(root)
    }

    static func capture(_ root: NSView, _ folder: URL, _ name: String) throws {
        let size = root.bounds.size
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2),
                                      pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                      bytesPerRow: 0, bitsPerPixel: 0)!
        bitmap.size = size
        root.cacheDisplay(in: root.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to: folder.appending(path: name + "@2x.png"))
    }
}
