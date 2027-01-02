import AppKit
import LocalStore
import SwiftUI
import Theme
import ToolService

@main @MainActor
enum AboutSettingsRegression {
    static func main() async throws {
        precondition(NSApplication.shared.setActivationPolicy(.prohibited))
        precondition(Keychain().isIsolated)
        NSApp.finishLaunching()
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(getpid()), "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        verifyAppearanceResolution()
        UserDefaults.standard.set(true, forKey: "about.starredRepository")
        let model = try AppModel(root: FileManager.default.temporaryDirectory.appending(path: "store"))
        precondition(model.keychain.isIsolated)
        let language = Bundle.main.preferredLocalizations[0]
        for scheme in [ColorScheme.light, .dark] {
            if language == "zh-Hans" { try verifyModuleIcons(scheme) }
            try await verify(model, language: language, scheme: scheme)
        }
        precondition(Keychain.systemOperationCount == 0 && !NSApp.isActive)
        print("PASS About \(language), system credential operations = 0")
    }

    private static func verifyModuleIcons(_ scheme: ColorScheme) throws {
        let tabs: [SettingsTab] = [.extensions, .general, .about]
        let headers = HStack(alignment: .top, spacing: 0) {
            ForEach(tabs, id: \.self) { tab in
                SettingsModuleHeader(tab: tab, title: tab == .about ? "Asky" : tab.title, subtitle: tab.moduleDescription)
                    .frame(width: 320)
            }
        }
        .environment(\.colorScheme, scheme)
        for scale in [1, 2] {
            let renderer = ImageRenderer(content: headers.environment(\.displayScale, CGFloat(scale)))
            renderer.scale = CGFloat(scale)
            let image = NSBitmapImageRep(cgImage: renderer.cgImage!)
            // Measure the visible tile, including any transparent padding inside its layout frame.
            let size = 56 * scale
            for (index, tab) in tabs.enumerated() {
                let center = (320 * index + 160) * scale
                let width = (center - size..<center + size).filter {
                    image.colorAt(x: $0, y: size / 2)!.alphaComponent > 0.5
                }.count
                let height = (0..<size + 6 * scale).filter {
                    image.colorAt(x: center, y: $0)!.alphaComponent > 0.5
                }.count
                precondition(width == size && height == size, "\(tab) visible icon \(width)×\(height) px")
                print("\(scheme) \(tab) @\(scale)x icon \(width)×\(height) px")
            }
            let directory = URL(filePath: ProcessInfo.processInfo.environment["ASKY_ABOUT_IMAGES"]!)
            try image.representation(using: .png, properties: [:])!.write(
                to: directory.appending(path: "headers-\(scheme)@\(scale)x.png"))
        }
    }

    static func verify(_ app: AppModel, language: String, scheme: ColorScheme) async throws {
        let toast = app.settingsToast
        toast.dismiss()
        let host = NSHostingView(rootView: AboutSettingsView(app: app)
            .toggleStyle(.settingsSwitch)
            .tint(SolidWindowPalette.actionFill(scheme))
            .background(SolidWindowPalette.settingsWindowBackground(scheme))
            .overlay(alignment: .bottom) { SettingsToastOverlay(model: toast) }
            .environment(toast)
            .environment(\.displayScale, 2)
            .environment(\.colorScheme, scheme)
            .frame(width: SettingsMetrics.detailMinimumWidth, height: SettingsMetrics.windowInitialSize.height))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: host.fittingSize),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        window.contentView = host
        try await Task.sleep(for: .milliseconds(200))
        host.layoutSubtreeIfNeeded()

        func element(_ id: String) -> AnyObject? {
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
            return find(host)
        }

        func frame(_ id: String) -> CGRect {
            guard let rect = element(id)?.accessibilityFrame?() else { fatalError("Missing \(id)") }
            return host.convert(window.convertFromScreen(rect), from: nil)
        }

        func capture(_ name: String) throws {
            precondition(!window.isVisible && !NSApp.isActive)
            host.layoutSubtreeIfNeeded()
            let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width * 2),
                pixelsHigh: Int(host.bounds.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            bitmap.size = host.bounds.size
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let directory = URL(filePath: ProcessInfo.processInfo.environment["ASKY_ABOUT_IMAGES"]!)
            try bitmap.representation(using: .png, properties: [:])!.write(
                to: directory.appending(path: "about-\(language)-\(scheme)-\(name)@2x.png"))
            // The first card starts after the module header. Sample just inside its row inset.
            let inset = Int(2 * (SettingsMetrics.contentHorizontalPadding + SettingsMetrics.rowHorizontalPadding - 1))
            let base = bitmap.colorAt(x: 0, y: 10)!.redComponent
            let top = (0..<bitmap.pixelsHigh).first { abs(bitmap.colorAt(x: inset, y: $0)!.redComponent - base) > 0.015 }!
            let divider = (top..<(top + 160)).first { y in
                abs(bitmap.colorAt(x: bitmap.pixelsWide / 2 - 70, y: y)!.redComponent - bitmap.colorAt(x: inset, y: y)!.redComponent) > 0.02
            }!
            precondition(divider - top == 112, "\(name) row height \(divider - top) px")
            if name == "idle" {
                let bottom = (0..<bitmap.pixelsHigh).last { abs(bitmap.colorAt(x: inset, y: $0)!.redComponent - base) > 0.015 }!
                // Include antialiased edge pixels. The author card has four 112 px rows and 1 px dividers.
                func ink(_ row: Int) -> [Int] {
                    let mid = bottom - 56 - (3 - row) * 113
                    let end = bitmap.pixelsWide - inset
                    return ((end - 90)..<end).filter { x in
                        ((mid - 21)...(mid + 21)).contains { y in
                            bitmap.colorAt(x: x, y: y)!.redComponent != bitmap.colorAt(x: end, y: y)!.redComponent
                        }
                    }
                }
                let authorEdge = ink(0).last!
                for row in 1...3 {
                    let pixels = ink(row)
                    let edge = pixels.last!
                    // Find the last contiguous ink run independently of the expected arrow size.
                    var start = pixels.count - 1
                    while start > 0 && pixels[start - 1] + 1 == pixels[start] { start -= 1 }
                    let width = edge - pixels[start] + 1
                    let gap = pixels[start] - pixels[start - 1] - 1
                    print("Link \(row) edge=\(edge) author=\(authorEdge) arrow=\(width) px gap=\(gap) px")
                    precondition(edge == authorEdge && (16...18).contains(width) && (14...16).contains(gap),
                                 "Link \(row) edge \(edge) vs \(authorEdge), width \(width) px, gap \(gap) px")
                }
            }
            print("\(language) \(scheme) \(name) row=\(Double(divider - top)/2) pt")
        }

        try capture("idle")
        let version = frame("about-version"), repository = frame("about-repository")
        print("\(language) \(scheme) version=\(version) repo=\(repository) \(ToolService.currentAppVersion)")
        precondition(repository.height == 32)
        precondition(ToolService.currentAppVersion == Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        if language == "zh-Hans" {
            // Four 14 pt glyphs plus the About row's 14 pt insets and optional GitHub mark.
            precondition(repository.width == 104)
        }
    }

    private static func verifyAppearanceResolution() {
        precondition(
            AppAppearance.resolvedAppAppearance(for: "system", nativeSystemIsDark: false, globalSystemIsDark: false) == nil,
            "Matching light system appearance should keep native nil inheritance"
        )
        precondition(
            AppAppearance.resolvedAppAppearance(for: "system", nativeSystemIsDark: true, globalSystemIsDark: true) == nil,
            "Matching dark system appearance should keep native nil inheritance"
        )
        precondition(
            AppAppearance.resolvedAppAppearance(for: "system", nativeSystemIsDark: true, globalSystemIsDark: false)?.name == .aqua,
            "Light system preference must override a dark native mismatch back to .aqua"
        )
        precondition(
            AppAppearance.resolvedAppAppearance(for: "system", nativeSystemIsDark: false, globalSystemIsDark: true)?.name == .darkAqua,
            "Dark system preference must override a light native mismatch back to .darkAqua"
        )
        precondition(
            AppAppearance.resolvedAppAppearance(for: "light", nativeSystemIsDark: true, globalSystemIsDark: true)?.name == .aqua,
            "Explicit light preference must resolve to .aqua"
        )
        precondition(
            AppAppearance.resolvedAppAppearance(for: "dark", nativeSystemIsDark: false, globalSystemIsDark: false)?.name == .darkAqua,
            "Explicit dark preference must resolve to .darkAqua"
        )
        precondition(AppAppearance.windowAppearance(for: "system") == nil,
                     "System preference must leave window.appearance nil to inherit NSApp.appearance")
        precondition(AppAppearance.windowAppearance(for: "light")?.name == .aqua,
                     "Light preference must map window.appearance to .aqua")
        precondition(AppAppearance.windowAppearance(for: "dark")?.name == .darkAqua,
                     "Dark preference must map window.appearance to .darkAqua")
    }
}
