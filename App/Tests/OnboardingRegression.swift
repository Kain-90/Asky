import AppKit
import Contracts
import DirectActions
import LocalStore
import MetalKit
import ToolService

extension SettingsInteractionRegression {
    private static func onboardingLaunch(_ home: URL) async throws {
        let domain = "app.asky.onboarding-tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        let key = "hasCompletedOnboarding"
        func pending(_ root: URL, arguments: [String] = []) -> OnboardingLaunch? {
            OnboardingLaunch.pending(root: root, defaults: UserDefaults(suiteName: domain)!,
                                     domain: domain, arguments: arguments, isolated: false)
        }
        guard OnboardingLaunch.pending(root: home, defaults: defaults, domain: domain) == nil,
              pending(home, arguments: ["--offscreen"]) == nil,
              pending(home, arguments: ["--test-clipboard"]) == nil,
              defaults.object(forKey: key) == nil else { throw Failure("Test launch consumed onboarding") }

        let legacy = home.appending(path: "legacy")
        _ = try LocalStore(root: legacy)
        guard pending(legacy) == nil, defaults.bool(forKey: key) else { throw Failure("Existing database") }
        defaults.removePersistentDomain(forName: domain)
        defaults.set("{}", forKey: SettingsPreferences.key)
        guard pending(home) == nil, defaults.bool(forKey: key) else { throw Failure("Existing preferences") }

        for action in ["close", "ready"] {
            defaults.removePersistentDomain(forName: domain)
            let folder = home.appending(path: "first-" + action)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            guard let launch = pending(folder) else { throw Failure("Skipped first launch") }
            let app = try AppModel(root: folder)
            guard app.keychain.isIsolated, pending(folder) != nil else { throw Failure("Interrupted onboarding") }
            let launcher = LauncherController(model: LauncherModel(app: app, searchProviders: []))
            let controller = OnboardingWindowController(app: app, launcher: launcher, firstLaunch: launch)
            var finished = false
            controller.onFinish = { window in finished = true; window.close() }
            controller.onPermissionRequest = { _ in .authorized }
            let window = controller.makeWindow()
            defer { controller.close() }
            let root = window.contentView!
            root.layoutSubtreeIfNeeded()
            switch action {
            case "close":
                try await click("onboarding-close", root)
            case "ready":
                for _ in OnboardingFlow.Step.allCases { try await click("onboarding-next", root) }
            default: throw Failure("Unknown exit " + action)
            }
            guard !window.isVisible, !controller.isOpen, finished == (action == "ready"),
                  defaults.bool(forKey: key), pending(folder) == nil else { throw Failure("Repeat after " + action) }
        }
        print("PASS onboarding isolation, upgrades, interrupted launch, close and finish")
    }

    static func onboardingMatrix(_ home: URL) async throws {
        try await onboardingLaunch(home)
        let original = SurfaceCompatibility.state.liquidGlassEnabled
        defer { SurfaceCompatibility.state.liquidGlassEnabled = original }
        for glass in [true, false] {
            for style in ["light", "dark"] {
                let name = style + (glass ? "-glass" : "-material")
                let app = try AppModel(root: home.appending(path: name))
                guard app.keychain.isIsolated else { throw Failure("Isolation") }
                app.preferences.appearance = style
                app.hotKeyStatus = L10n.text("已注册")
                SurfaceCompatibility.state.liquidGlassEnabled = glass
                let launcher = LauncherController(model: LauncherModel(app: app, searchProviders: []))
                let controller = OnboardingWindowController(app: app, launcher: launcher)
                controller.onPermissionRequest = { _ in .authorized }
                let window = controller.makeWindow()
                defer { controller.close() }
                window.appearance = NSAppearance(named: style == "dark" ? .darkAqua : .aqua)
                let root = window.contentView!
                root.layoutSubtreeIfNeeded()
                for step in OnboardingFlow.Step.allCases {
                    if step != .welcome { try await click("onboarding-next", root) }
                    try await pause(step == .ready ? 1250 : 500)
                    guard controller.flow.step == step, SurfaceCompatibility.state.liquidGlassEnabled == glass,
                          root.bounds.size == CGSize(width: 720, height: 520) else { throw Failure(name) }
                    var controls = ["onboarding-title", "onboarding-detail", "onboarding-close", "onboarding-next"]
                    if step != .welcome { controls.append("onboarding-back") }
                    switch step {
                    case .shortcut: controls.append("settings-launch-at-login")
                    case .permissions:
                        try await click("onboarding-accessibility", root)
                        try checkPermissionCapsules(root)
                        controls += ["onboarding-granted", "onboarding-full-disk"]
                    default: break
                    }
                    for id in controls {
                        let frame = try onboardingFrame(id, root)
                        if id == "onboarding-back", frame.size != CGSize(width: 38, height: 38) {
                            throw Failure("Expected 38 pt onboarding back button, got \(frame.size)")
                        }
                    }
                    try await onboardingCapture(root, name + "-\(step.rawValue + 1)", step: step)
                }
                print("PASS onboarding \(name) four steps")
            }
        }
        guard Keychain.systemOperationCount == 0 else { throw Failure("Onboarding accessed live credentials") }
    }

    private static func onboardingFrame(_ id: String, _ root: NSView) throws -> CGRect {
        guard let control = element(id, root) as AnyObject?, let frame = control.accessibilityFrame?(),
              let rect = root.window?.convertFromScreen(frame), !rect.isEmpty, root.bounds.contains(rect)
            else { throw Failure("Missing or clipped " + id) }
        return rect
    }

    private static func checkPermissionCapsules(_ root: NSView) throws {
        let granted = try onboardingFrame("onboarding-granted", root)
        let action = try onboardingFrame("onboarding-full-disk", root)
        guard abs(granted.width - action.width) <= 0.5, abs(granted.height - action.height) <= 0.5,
              abs(granted.minX - action.minX) <= 0.5, abs(granted.maxX - action.maxX) <= 0.5,
              abs(granted.maxX - 600) <= 0.5, granted.width >= 72,
              abs(granted.midY - 273.5) <= 0.5, abs(action.midY - 186) <= 0.5,
              granted.height == 28, action.height == 28 else {
            throw Failure("Permission capsules \(granted) / \(action)")
        }
        print("PASS permission capsules \(granted) / \(action)")
    }

    // Sample the composited canvas 8 pt inside each edge, away from rounded
    // corners, controls and the original full-colour artwork in the content.
    private static func checkCanvasEdges(_ image: NSBitmapImageRep, _ name: String) throws {
        let width = image.pixelsWide, height = image.pixelsHigh
        func check(_ x: Int, _ y: Int) throws {
            guard let pixel = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else {
                throw Failure("Missing canvas pixel")
            }
            let r = Int((pixel.redComponent * 255).rounded())
            let g = Int((pixel.greenComponent * 255).rounded())
            let b = Int((pixel.blueComponent * 255).rounded())
            guard max(r, g, b) - min(r, g, b) <= 1 else {
                throw Failure("Tinted canvas \(name) at \(x),\(y): \(r),\(g),\(b)")
            }
        }
        for x in stride(from: 64, to: width - 64, by: 17) {
            try check(x, 16)
            try check(x, height - 17)
        }
        for y in stride(from: 64, to: height - 64, by: 17) {
            try check(16, y)
            try check(width - 17, y)
        }
    }

    // Top-down Metal coordinates in the 2x texture. Check both outer flanks
    // independently so a bright spot beside an otherwise blank card cannot pass.
    private static func checkSilk(_ pixels: [UInt32], width: Int, step: OnboardingFlow.Step,
                                  dark: Bool, name: String) throws {
        let hero = step == .welcome
        let canvas = dark ? 13...16 : 253...255
        let fold = dark ? (hero ? 88...138 : 52...82) : (hero ? 186...214 : 208...226)
        let minimumRange = dark ? (hero ? 74 : 38) : (hero ? 41 : 29)
        let height = pixels.count / width
        var low = 255, high = 0
        for y in 0..<height {
            for x in 0..<width {
                let pixel = pixels[y * width + x]
                let r = Int((pixel >> 16) & 255), g = Int((pixel >> 8) & 255), b = Int(pixel & 255)
                let edge = x < 16 || x >= width - 16 || y < 16 || y >= height - 16
                guard max(r, g, b) - min(r, g, b) <= 1,
                      !edge || (canvas.contains(r) && canvas.contains(g) && canvas.contains(b)) else {
                    throw Failure("Metal \(name) at \(x),\(y): \(r),\(g),\(b)")
                }
                low = min(low, r)
                high = max(high, r)
            }
        }
        print("Metal \(name) RGB \(low)...\(high) range \(high - low)")
        guard high - low >= minimumRange, fold.contains(dark ? high : low),
              canvas.contains(dark ? low : high) else { throw Failure("Metal range " + name) }

        let inset: Int, rows: Range<Int>
        switch step {
        case .welcome: return
        case .shortcut: (inset, rows) = (192, 659..<767)
        case .permissions: (inset, rows) = (192, 406..<754)
        case .ready: (inset, rows) = (88, 346..<814)
        }
        for columns in [(inset - 40)..<inset, 560..<880, (width - inset)..<(width - inset + 40)] {
            var peak = dark ? 0 : 255
            for y in rows {
                for x in columns {
                    let r = Int((pixels[y * width + x] >> 16) & 255)
                    peak = dark ? max(peak, r) : min(peak, r)
                }
            }
            guard fold.contains(peak) else { throw Failure("Metal \(name) at \(columns): \(peak)") }
        }
    }

    // cacheDisplay omits CAMetalLayer drawables. Use the mounted surface's
    // production pipeline and uniforms to render the same frame to a 2x texture.
    private static func onboardingCapture(_ root: NSView, _ name: String, step: OnboardingFlow.Step? = nil) async throws {
        guard !NSApp.isActive, root.window?.isVisible == false,
              let surface = views(OnboardingMetalView.Surface.self, root).first,
              let renderer = surface.renderer, surface.bounds.size == root.bounds.size else { throw Failure("Metal surface " + name) }
        let width = Int(root.bounds.width * 2), height = Int(root.bounds.height * 2)
        let spec = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        spec.usage = .renderTarget
        spec.storageMode = .shared
        guard let texture = renderer.pipeline.device.makeTexture(descriptor: spec) else { throw Failure("Texture") }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].storeAction = .store
        func render(at seconds: Float) async throws -> [UInt32] {
            var parameters = surface.parameters
            parameters.x = seconds
            guard let command = renderer.encode(pass: pass, parameters: parameters) else { throw Failure("Metal encode") }
            await withCheckedContinuation { continuation in
                command.addCompletedHandler { _ in continuation.resume() }
                command.commit()
            }
            guard command.status == .completed else { throw Failure("Metal completion") }
            var pixels = [UInt32](repeating: 0, count: width * height)
            texture.getBytes(&pixels, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
            return pixels
        }
        let pixels = try await render(at: 0)
        if let step {
            let dark = name.hasPrefix("dark")
            guard surface.parameters.y == (dark ? 1 : 0), surface.parameters.z == (step == .welcome ? 1 : 0),
                  surface.parameters.w == Float(step.rawValue) else { throw Failure("Metal uniforms " + name) }
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                let start = surface.parameters.x
                try await wait("Metal clock " + name) { surface.parameters.x > start }
            }
            try checkSilk(pixels, width: width, step: step, dark: dark, name: name)
            let later = try await render(at: 2)
            try checkSilk(later, width: width, step: step, dark: dark, name: name + " t=2")
            var moved = 0
            for i in pixels.indices where abs(Int(pixels[i] & 255) - Int(later[i] & 255)) >= 5 { moved += 1 }
            guard moved > pixels.count / 20 else { throw Failure("Static silk " + name) }
            print("PASS silk \(name) moved \(moved) of \(pixels.count) pixels")
        }
        let data = pixels.withUnsafeBytes { Data($0) }
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        let frame = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                            bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGBitmapInfo(rawValue: info), provider: CGDataProvider(data: data as CFData)!,
                            decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        let copy = NSImageView(frame: surface.bounds)
        copy.image = NSImage(cgImage: frame, size: surface.bounds.size)
        surface.addSubview(copy)
        defer { copy.removeFromSuperview() }
        let image = try captureOffscreen(root, in: root.bounds)
        guard image.pixelsWide == width, image.pixelsHigh == height else { throw Failure("Expected 2x image") }
        if let step {
            try checkCanvasEdges(image, name)
            try checkGlassTransmission(image, step: step, name: name)
        }
        if views(SettingsDialogOverlay.self, root).isEmpty {
            for id in ["onboarding-title", "onboarding-detail"] {
                let rect = try onboardingFrame(id, root)
                try checkTextContrast(image, in: rect, name: name + " " + id)
            }
        }
        if let path = ProcessInfo.processInfo.environment["ASKY_ONBOARDING_IMAGES"] {
            try image.representation(using: .png, properties: [:])!.write(to: URL(filePath: path).appending(path: name + ".png"))
        }
    }

    // Empty parts of the cards, excluding text, icons, seams and outlines.
    // A flat, opaque panel must fail even if the underlying Metal frame passes.
    private static func checkGlassTransmission(_ image: NSBitmapImageRep, step: OnboardingFlow.Step, name: String) throws {
        let area: CGRect
        switch step {
        case .welcome: return
        case .shortcut: area = CGRect(x: 220, y: 337, width: 280, height: 39)
        case .permissions: area = CGRect(x: 465, y: 211, width: 51, height: 68)
        case .ai: area = CGRect(x: 202, y: 195, width: 45, height: 52)
        case .ready: area = CGRect(x: 301, y: 186, width: 204, height: 45)
        }
        var samples = [Int]()
        for y in Int(area.minY)..<Int(area.maxY) {
            for x in Int(area.minX)..<Int(area.maxX) {
                guard let color = image.colorAt(x: x * 2, y: y * 2)?.usingColorSpace(.sRGB) else {
                    throw Failure("Missing card pixel " + name)
                }
                samples.append(Int((color.redComponent * 255).rounded()))
            }
        }
        samples.sort()
        let tail = samples.count / 100
        let range = samples[samples.count - tail - 1] - samples[tail]
        guard range >= 12 else { throw Failure("Flat card \(name) range \(range)") }
        print("PASS card \(name) range \(range)")
    }

    // Sample the interior of the actual accessibility frame, with the bitmap's
    // top-left origin. Percentiles ignore isolated antialiasing and grain.
    private static func checkTextContrast(_ image: NSBitmapImageRep, in rect: CGRect, name: String) throws {
        func linear(_ component: CGFloat) -> CGFloat {
            component < 0.04045 ? component / 12.92 : pow((component + 0.055) / 1.055, 2.4)
        }
        var samples = [CGFloat]()
        for y in stride(from: Int(rect.minY * 2), to: Int(rect.maxY * 2), by: 2) {
            for x in stride(from: Int(rect.minX * 2), to: Int(rect.maxX * 2), by: 2) {
                guard let color = image.colorAt(x: x, y: image.pixelsHigh - y - 1)?.usingColorSpace(.sRGB) else { continue }
                samples.append(0.2126 * linear(color.redComponent) + 0.7152 * linear(color.greenComponent)
                               + 0.0722 * linear(color.blueComponent))
            }
        }
        guard samples.count > 100 else { throw Failure("Missing text " + name) }
        samples.sort()
        let tail = samples.count / 100
        let ratio = (samples[samples.count - tail - 1] + 0.05) / (samples[tail] + 0.05)
        print("Contrast \(name) \(ratio)")
        guard ratio >= 4.5 else { throw Failure("Contrast \(name) \(ratio) at \(rect)") }
    }
}
