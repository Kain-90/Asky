import AppKit
import LocalStore
import SwiftUI
import Theme

/// Uses the Debug app's real views offscreen without activating the app or registering shortcuts.
@main @MainActor
enum LauncherSurfacesRegression {
    static func main() async throws {
        precondition(NSApplication.shared.setActivationPolicy(.prohibited))
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try AppModel(root: root)
        precondition(app.keychain.isIsolated)
        if CommandLine.arguments.contains("--input-centering") {
            try await inputCenteringChecks()
            precondition(Keychain.systemOperationCount == 0 && !NSApp.isActive && !NSApp.windows.contains(where: \.isVisible))
            print("PASS offscreen input centering, system Keychain operations=0")
            return
        }
        if CommandLine.arguments.contains("--hotkey-recorder") {
            try await hotKeyRecorderChecks(app)
            precondition(Keychain.systemOperationCount == 0 && !NSApp.isActive && !NSApp.windows.contains(where: \.isVisible))
            print("PASS offscreen hotkey recorder, system Keychain operations=0")
            return
        }
        if CommandLine.arguments.contains("--action-menus") {
            try await actionMenus(app, target: URL(filePath: ProcessInfo.processInfo.environment["ASKY_SCRIPT_IMAGES"]!))
            precondition(Keychain.systemOperationCount == 0 && !NSApp.isActive && !NSApp.windows.contains(where: \.isVisible))
            print("PASS offscreen action menus, system Keychain operations=0")
            return
        }
        if CommandLine.arguments.contains("--settings-scroll-samples") {
            NSApp.finishLaunching()
            let target = URL(filePath: ProcessInfo.processInfo.environment["ASKY_SCRIPT_IMAGES"]!)
            try await settingsScrollSamples(app, target: target)
            precondition(Keychain.systemOperationCount == 0 && !NSApp.isActive)
            print("PASS settings scroll samples, system Keychain operations=0")
            return
        }
        if CommandLine.arguments.contains("--launcher-visuals") {
            try await launcherVisuals(app)
            precondition(Keychain.systemOperationCount == 0)
            precondition(!NSApp.isActive && !NSApp.windows.contains(where: \.isVisible))
            print("PASS launcher visuals, system SecItem calls:", Keychain.systemOperationCount)
            return
        }
        if CommandLine.arguments.contains("--form-polish") {
            try await polishChecks(app)
            precondition(Keychain.systemOperationCount == 0)
            print("PASS form polish, system Keychain operations=0")
            return
        }
        fatalError("Choose one of the offscreen suites, for example --form-polish")
    }

    static func render(_ view: some View, _ scheme: ColorScheme) async throws -> NSBitmapImageRep {
        let host = NSHostingView(rootView: view.background(SolidWindowPalette.settingsWindowBackground(scheme))
            .environment(\.displayScale, 2).environment(\.colorScheme, scheme))
        let size = NSSize(width: ceil(host.fittingSize.width), height: ceil(host.fittingSize.height))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()
        return try await snapshot(window)
    }

    static func bitmap(_ size: NSSize) -> NSBitmapImageRep {
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        image.size = size
        return image
    }

    static func snapshot(_ window: NSWindow) async throws -> NSBitmapImageRep {
        try await Task.sleep(for: .milliseconds(220))
        let view = window.contentView!
        view.layoutSubtreeIfNeeded()
        precondition(!window.isVisible && !NSApp.isActive)
        let image = bitmap(view.bounds.size)
        window.effectiveAppearance.performAsCurrentDrawingAppearance {
            view.cacheDisplay(in: view.bounds, to: image)
        }
        return image
    }

    static func save(_ rows: [[NSBitmapImageRep]], to url: URL) throws {
        let size = NSSize(width: rows[0].reduce(0) { $0 + $1.size.width }, height: rows.reduce(0) { $0 + $1[0].size.height })
        let result = bitmap(size)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: result)
        var y = size.height
        for row in rows {
            y -= row[0].size.height
            var x: CGFloat = 0
            for image in row {
                NSGraphicsContext.current!.cgContext.draw(image.cgImage!, in: CGRect(origin: CGPoint(x: x, y: y), size: image.size))
                x += image.size.width
            }
            precondition(x == size.width)
        }
        NSGraphicsContext.restoreGraphicsState()
        try result.representation(using: .png, properties: [:])!.write(to: url)
        print(url.lastPathComponent, result.pixelsWide, result.pixelsHigh)
    }
}

extension LauncherSurfacesRegression {
    static func descendants<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        var found = [T]()
        if let match = view as? T { found.append(match) }
        for child in view.subviews { found += descendants(type, in: child) }
        return found
    }

    static func element(_ id: String, in root: NSView) -> NSObject? {
        var seen = Set<ObjectIdentifier>()
        func find(_ node: NSObject) -> NSObject? {
            guard seen.insert(ObjectIdentifier(node)).inserted else { return nil }
            func read(_ selector: Selector) -> AnyObject? {
                guard node.responds(to: selector) else { return nil }
                return node.perform(selector)?.takeUnretainedValue()
            }
            if read(#selector(NSAccessibilityProtocol.accessibilityIdentifier)) as? String == id,
               node.responds(to: #selector(NSAccessibilityProtocol.accessibilityPerformPress)) { return node }
            let children = read(#selector(NSAccessibilityProtocol.accessibilityChildren)) as? [NSObject] ?? []
            for child in children { if let result = find(child) { return result } }
            if let view = node as? NSView {
                for child in view.subviews { if let result = find(child) { return result } }
            }
            return nil
        }
        return find(root)
    }

    static func waitFor<T>(_ name: String, _ lookup: () -> T?) async throws -> T {
        for _ in 0..<100 {
            precondition(!NSApp.isActive && !NSApp.windows.contains(where: \.isVisible))
            if let result = lookup() { return result }
            try await Task.sleep(for: .milliseconds(30))
        }
        throw NSError(domain: "LauncherSurfaces", code: 1, userInfo: [NSLocalizedDescriptionKey: "Missing \(name)"])
    }

    static func click(_ id: String, in root: NSView) async throws {
        let control = try await waitFor(id) { element(id, in: root) }
        _ = control.perform(#selector(NSAccessibilityProtocol.accessibilityPerformPress))
        try await Task.sleep(for: .milliseconds(90))
    }

    static func type(_ value: String, into field: NSTextField) throws -> NSTextView {
        guard field.window?.makeFirstResponder(field) == true, let editor = field.currentEditor() as? NSTextView else {
            throw CocoaError(.validationMissingMandatoryProperty)
        }
        editor.insertText(value, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        return editor
    }
}
