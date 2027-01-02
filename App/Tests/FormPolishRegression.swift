import AppKit
import Contracts
import DirectActions
import LocalStore
import Metal
import SwiftUI
import Theme
import ToolService

/// The shared glass modifier can render its hover state without ordering a window or posting events.
@MainActor private final class LayoutWindow: NSWindow {
    let hover = HoverState()
}

@MainActor @Observable private final class HoverState {
    var active = false
}

private struct HoverFixture<Content: View>: View {
    let hover: HoverState
    let content: Content

    var body: some View {
        content.environment(\.simulateGlassHover, hover.active)
    }
}

/// Select fields before a text field, in the layout every settings dialog uses.
private struct DialogFields: View {
    let close: () -> Void
    @State private var first = 1
    @State private var second = 1
    @State private var name = ""

    var body: some View {
        VStack(spacing: 12) {
            SettingsDialogCard {
                SettingsCardRow { LabeledContent("A") { SettingsChoice(selection: $first, options: [(1, "A"), (2, "B")]) } }
                SettingsCardDivider()
                SettingsCardRow { LabeledContent("BB") { SettingsChoice(selection: $second, options: [(1, "A"), (2, "B")]) } }
                SettingsCardDivider()
                SettingsCardRow { SettingsTextField("CCC", text: $name) }
            }
            Button(L10n.text("取消"), action: close)
        }
        .frame(width: 420)
        .padding(20)
    }
}

extension LauncherSurfacesRegression {
    static func actionMenus(_ app: AppModel, target: URL) async throws {
        NSApp.finishLaunching()
        defer { ActionMenuMeasurement.record = nil }
        app.preferences.quicklinks = [Quicklink(name: "项目文档", template: "https://example.com/docs", keyword: "docs")]
        let tabs: [SettingsTab] = [.quicklinks]
        var frames = [String: CGRect]()
        ActionMenuMeasurement.record = { frames[$0] = $1 }
        var comparisons = [[NSBitmapImageRep]]()
        for scheme in [ColorScheme.light, .dark] {
            NSApp.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            app.preferences.appearance = scheme == .dark ? "dark" : "light"
            var normal = [NSBitmapImageRep](), hovered = [NSBitmapImageRep]()
            for tab in tabs {
                app.settingsRouter.selectTab(tab)
                // Hold the page behind the window overlay at a single neutral color.
                // Native glass otherwise picks up different controls behind each row.
                let content = SettingsView(app: app).environment(\.previewRecordActions, true)
                    .overlay { Color(white: scheme == .light ? 0.97 : 0.10).allowsHitTesting(false) }
                let page = mount(content, scheme, width: 608, height: 896)
                defer { SettingsMoreMenuPresenter.shared.dismiss(animated: false); page.close() }
                _ = try await snapshot(page)
                let titles = [L10n.text("编辑"), L10n.text("删除")]
                guard let anchor = descendants(SettingsMoreMenuAnchorView.self, in: page.contentView!)
                    .first(where: { $0.itemTitles == titles }) else { fatalError("Missing \(tab) menu") }
                frames.removeAll()
                anchor.openMenu()
                guard let overlay = SettingsMoreMenuPresenter.shared.activeOverlay,
                      let last = overlay.model.entries.last, last.isSelectable else { fatalError("Menu did not open") }
                let menu = overlay.model
                try await Task.sleep(for: .milliseconds(350))
                let before = try await snapshot(page)
                let rect = menu.placement.menuRect
                let pad = SettingsChoiceLayout.menuPadding
                precondition(pad == 6 && SettingsChoiceLayout.menuCornerRadius == SettingsChoiceLayout.rowCornerRadius + pad)
                let rows = titles.map { frames["row-" + $0]! }
                precondition(menu.menuRows == GlassMenuLayout.rows && rect.width == GlassMenuLayout.width)
                precondition(rows.allSatisfy { $0.height == GlassMenuLayout.rowHeight })
                let icons = titles.map { frames["icon-" + $0]! }
                let texts = titles.map { frames["text-" + $0]! }
                precondition(rows.allSatisfy { $0.minX == pad && rect.width - $0.maxX == pad })
                precondition(rows[0].minY == pad && rect.height - rows[1].maxY == pad)
                precondition(icons.allSatisfy { $0.minX == 16 && $0.size == CGSize(width: 16, height: 16) })
                precondition(texts.allSatisfy { $0.minX == 40 })
                menu.hover(last.id, inSubmenu: false)
                let after = try await snapshot(page)
                precondition(menu.hoveredID == last.id && !menu.keyboardNavigationActive)
                func crop(_ image: NSBitmapImageRep) -> NSBitmapImageRep {
                    let area = CGRect(x: round(rect.minX * 2), y: round(rect.minY * 2),
                                      width: rect.width * 2, height: rect.height * 2)
                    let result = NSBitmapImageRep(cgImage: image.cgImage!.cropping(to: area)!)
                    result.size = rect.size
                    return result
                }
                let a = crop(before), b = crop(after)
                normal.append(menuTile(a, tab: tab, scheme: scheme, hover: false))
                hovered.append(menuTile(b, tab: tab, scheme: scheme, hover: true))
                checkMenuInk(a, b, icons: icons, texts: texts, scheme: scheme, tab: tab)
            }
            comparisons += [normal, hovered]
        }
        try save(comparisons, to: target.appending(path: "menus-unified-light-dark@2x.png"))
    }

    /// Caption each 2x crop in the comparison sheet without adding labels to the app.
    private static func menuTile(_ image: NSBitmapImageRep, tab: SettingsTab,
                                 scheme: ColorScheme, hover: Bool) -> NSBitmapImageRep {
        let tile = bitmap(CGSize(width: GlassMenuLayout.width + 32, height: 144))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: tile)
        NSColor(white: scheme == .light ? 0.97 : 0.10, alpha: 1).setFill()
        NSRect(origin: .zero, size: tile.size).fill()
        let caption = (tab.title + (hover ? "  /  Hover" : "  /  Default")) as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: ThemeColor.kTextSubtle.nsColor(for: scheme)
        ]
        caption.draw(at: CGPoint(x: floor((tile.size.width - caption.size(withAttributes: attributes).width) / 2),
                                 y: 114), withAttributes: attributes)
        let origin = CGPoint(x: (tile.size.width - image.size.width) / 2, y: 14)
        // Only omit the cut-off shadow outside the menu in the contact sheet.
        let bounds = CGRect(origin: origin, size: image.size)
        let radius = SettingsChoiceLayout.menuCornerRadius
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).addClip()
        NSGraphicsContext.current!.cgContext.draw(image.cgImage!, in: bounds)
        return tile
    }

    private static func checkMenuInk(_ normal: NSBitmapImageRep, _ hovered: NSBitmapImageRep,
                                     icons: [CGRect], texts: [CGRect], scheme: ColorScheme, tab: SettingsTab) {
        // Use the strongest ink in each glyph, ignoring antialiasing coverage at its edges.
        func ink(_ image: NSBitmapImageRep, _ box: CGRect) -> [Int] {
            var best = [Int](), contrast = 0, red = 0
            for y in Int(box.minY * 2)..<Int(box.maxY * 2) {
                for x in Int(box.minX * 2)..<Int(box.maxX * 2) {
                    let color = image.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
                    let rgb = [color.redComponent, color.greenComponent, color.blueComponent].map { Int(($0 * 255).rounded()) }
                    let strength = scheme == .light ? 255 - rgb[1] : rgb[1]
                    if strength > 60 && rgb[0] > max(rgb[1], rgb[2]) { red += 1 }
                    if strength > contrast { best = rgb; contrast = strength }
                }
            }
            precondition(contrast > 140 && red == 0, "\(tab) \(scheme) \(box) ink=\(best) red=\(red)")
            return best
        }
        for image in [normal, hovered] {
            let colors = (icons + texts).map { ink(image, $0) }
            print("MENU", tab, scheme, image === hovered ? "hover" : "normal", icons.map(\.minX), texts.map(\.minX), colors, "red=0")
            // Match exactly at rest. Only the hover backing changes the composited ink.
            let tolerance = image === hovered ? 2 : 0
            for i in [0, 2] {
                precondition(zip(colors[i], colors[i + 1]).allSatisfy { abs($0 - $1) <= tolerance }, "\(colors)")
            }
            precondition(zip(colors[0], colors[2]).allSatisfy { abs($0 - $1) <= 2 }, "\(colors)")
        }
        let y = Int(icons[1].midY * 2)
        let changed = (0..<normal.pixelsWide).filter {
            let before = normal.colorAt(x: $0, y: y)!.usingColorSpace(.sRGB)!
            let after = hovered.colorAt(x: $0, y: y)!.usingColorSpace(.sRGB)!
            return abs(before.greenComponent - after.greenComponent) * 255 > 5
        }
        precondition(changed.first == 12 && changed.last == normal.pixelsWide - 13, "Hover bounds \(changed)")
    }

    private static func mount(_ view: some View, _ scheme: ColorScheme, width: CGFloat, height: CGFloat) -> LayoutWindow {
        let window = LayoutWindow(contentRect: CGRect(x: 0, y: 0, width: width, height: height),
                                  styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        window.contentView = NSHostingView(rootView: HoverFixture(hover: window.hover, content: view)
            .frame(width: width, height: height)
            .background(SolidWindowPalette.settingsWindowBackground(scheme))
            .environment(\.displayScale, 2).environment(\.colorScheme, scheme))
        window.contentView!.layoutSubtreeIfNeeded()
        return window
    }

    /// Screen coordinates returned by the accessibility tree are independent of SwiftUI's layout origin.
    private static func frames(_ window: NSWindow, role: NSAccessibility.Role? = nil, id: String? = nil) -> [CGRect] {
        let root = window.contentView!
        var seen = Set<ObjectIdentifier>()
        var result: [CGRect] = []
        func walk(_ node: NSObject) {
            guard seen.insert(ObjectIdentifier(node)).inserted else { return }
            func value(_ selector: Selector) -> AnyObject? {
                guard node.responds(to: selector) else { return nil }
                return node.perform(selector)?.takeUnretainedValue()
            }
            if (id == nil || value(#selector(NSAccessibilityProtocol.accessibilityIdentifier)) as? String == id),
               (role == nil || value(#selector(NSAccessibilityProtocol.accessibilityRole)) as? String == role?.rawValue),
               node.responds(to: NSSelectorFromString("accessibilityFrame")),
               let rect = (node.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue, !rect.isEmpty {
                result.append(root.convert(window.convertFromScreen(rect), from: nil))
            }
            for child in value(#selector(NSAccessibilityProtocol.accessibilityChildren)) as? [NSObject] ?? [] { walk(child) }
            if let view = node as? NSView { view.subviews.forEach(walk) }
        }
        walk(root)
        return result
    }

    private static func frame(_ id: String, _ window: NSWindow) -> CGRect {
        let matches = frames(window, id: id)
        guard let rect = matches.first, matches.allSatisfy({ $0 == rect }),
              window.contentView!.bounds.contains(rect) else { fatalError("Invalid \(id) bounds \(matches)") }
        return rect
    }

    private static func checkHover(_ name: String, _ rect: CGRect, in window: LayoutWindow, positive: Bool = false) async throws {
        window.hover.active = false
        let before = try await snapshot(window)
        window.hover.active = true
        let after = try await snapshot(window)
        window.hover.active = false
        let region = rect.insetBy(dx: -2, dy: -2).intersection(window.contentView!.bounds)
        var changes = 0
        var colors = Set<UInt32>()
        for y in Int(region.minY * 2)..<Int(region.maxY * 2) {
            for x in Int(region.minX * 2)..<Int(region.maxX * 2) {
                let a = before.bitmapData!.advanced(by: y * before.bytesPerRow + x * 4).withMemoryRebound(to: UInt32.self, capacity: 1) { $0.pointee }
                let b = after.bitmapData!.advanced(by: y * after.bytesPerRow + x * 4).withMemoryRebound(to: UInt32.self, capacity: 1) { $0.pointee }
                colors.insert(a)
                if a != b { changes += 1 }
            }
        }
        precondition(colors.count > 3 && (positive ? changes > 0 : changes == 0), "\(name) hover \(changes) pixels, \(colors.count) colors")
        print("HOVER", name, window.effectiveAppearance.name.rawValue, changes)
    }

    private static func choices(_ window: NSWindow) -> [CGRect] {
        let root = window.contentView!
        let frames = descendants(SettingsChoiceAnchorView.self, in: root)
            .map { $0.convert($0.bounds, to: root) }.sorted { $0.minY < $1.minY }
        precondition(frames.count >= 2 && frames.allSatisfy { !$0.isEmpty && abs(frames[0].minX - $0.minX) <= 0.5 },
                     "Unaligned controls \(frames)")
        return frames
    }

    @Observable final class Visibility { var expanded = false }

    private static func checkDialogKeys() async throws {
        let window = SettingsEditingWindow(contentRect: CGRect(x: 0, y: 0, width: 680, height: 580),
                                           styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        var closed = false
        let dialog = SettingsDialogOverlay(content: AnyView(DialogFields(
            close: { closed = true })))
        let root = window.contentView!
        dialog.frame = root.bounds
        root.addSubview(dialog)
        _ = try await snapshot(window)
        let fields = dialog.keyControls
        let inputs = fields.filter { $0 is SettingsChoiceAnchorView || $0 is NSTextField }
        precondition(inputs.first is SettingsChoiceAnchorView && inputs.last is NSTextField, "Dialog fields \(inputs)")
        precondition(fields.filter { $0 is SettingsChoiceAnchorView }.count >= 2)
        func send(_ code: UInt16, backwards: Bool = false) async throws {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: backwards ? .shift : [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
                isARepeat: false, keyCode: code)!
            if SettingsChoicePresenter.shared.activeOverlay != nil { NSApp.sendEvent(event) }
            else { window.sendEvent(event) }
            try await Task.sleep(for: .milliseconds(80))
            precondition(!closed && !window.isVisible && !NSApp.isActive)
        }
        precondition(window.makeFirstResponder(dialog))
        for reverse in [false, true] {
            let order = reverse ? Array(fields.dropLast().reversed()) : fields
            for target in order {
                try await send(48, backwards: reverse)
                precondition(window.firstResponder === target || (target as? NSTextField)?.currentEditor() === window.firstResponder)
            }
        }
        for _ in 0..<fields.firstIndex(of: inputs[0])! { try await send(48) }
        try await send(49)
        precondition(SettingsChoicePresenter.shared.activeOverlay != nil)
        try await send(53)
        try await Task.sleep(for: .milliseconds(300))
        precondition(SettingsChoicePresenter.shared.activeOverlay == nil && window.firstResponder === inputs[0])
        let choice = inputs[0] as! SettingsChoiceAnchorView
        precondition(choice.showsKeyboardFocusRing)
        window.sendEvent(NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 8, y: 8), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            eventNumber: 1, clickCount: 1, pressure: 1)!)
        precondition(!closed && window.firstResponder !== choice && !choice.showsKeyboardFocusRing)
    }

    private static func checkResize(_ scheme: ColorScheme) async throws -> [CGFloat] {
        let visibility = Visibility()
        let view = SettingsDialogCard {
            SettingsCardRow { LabeledContent("A") { SettingsChoice(selection: .constant(1), options: [(1, "A")]) } }
            SettingsCardRow { LabeledContent("BB") { SettingsChoice(selection: .constant(2), options: [(2, "B")]) } }
            if visibility.expanded {
                SettingsCardRow {
                    LabeledContent(String(repeating: "W", count: 80)) {
                        SettingsChoice(selection: .constant(3), options: [(3, "C")])
                    }
                }
            }
        }
        let window = mount(view, scheme, width: 420, height: 220)
        defer { window.close() }
        var xs: [CGFloat] = []
        for expanded in [false, true, false] {
            visibility.expanded = expanded
            _ = try await snapshot(window)
            let positions = choices(window)
            precondition(positions.count == (expanded ? 3 : 2))
            xs.append(positions[0].minX)
        }
        precondition(xs[1] > xs[0] + 20 && xs[1] <= 16 + (420 - 32) * 0.45 + 12.5 && abs(xs[2] - xs[0]) <= 0.5, "\(xs)")
        return xs
    }

    /// NSTextField only reports the inner text area. Locate the painted strokes on both sides.
    private static func fieldEdges(_ field: NSTextField, in root: NSView, image: NSBitmapImageRep) -> CGRect {
        let text = field.convert(field.bounds, to: root)
        let y = Int(text.midY * 2)
        func brightness(_ x: Int) -> CGFloat {
            image.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!.brightnessComponent
        }
        let left = Int(text.minX * 2), right = Int(text.maxX * 2)
        let trailing = (field.placeholderAttributedString?.string ?? field.placeholderString) == "~" ? 152 : 32
        let reference = brightness(left - 32)
        guard let start = (left - 32..<left).first(where: { abs(brightness($0) - reference) > 0.08 }),
              let end = (right..<right + trailing).last(where: { abs(brightness($0) - reference) > 0.08 }) else {
            fatalError("Missing field stroke near \(text)")
        }
        return CGRect(x: CGFloat(start) / 2, y: text.minY, width: CGFloat(end + 1 - start) / 2, height: text.height)
    }

    /// Asky hides the native scroller. Measure the real overlay by comparing the same offset before and after fade.
    private static func checkIndicator(_ scroll: NSScrollView, in window: NSWindow, fields: [CGRect],
                                       visible: NSBitmapImageRep, idle: NSBitmapImageRep) {
        let root = window.contentView!
        let viewport = scroll.convert(scroll.bounds, to: root)
        let native = scroll.verticalScroller.map { $0.convert($0.bounds, to: root) }
        if scroll.hasVerticalScroller, let native {
            precondition(fields.allSatisfy { native.minX >= $0.maxX + 4 })
        }
        let columns = (Int((viewport.maxX - 24) * 2)..<Int(viewport.maxX * 2)).filter { x in
            var count = 0
            for y in max(0, Int(viewport.minY * 2))..<min(visible.pixelsHigh, Int(viewport.maxY * 2)) {
                let a = visible.bitmapData![y * visible.bytesPerRow + x * 4]
                let b = idle.bitmapData![y * idle.bytesPerRow + x * 4]
                if abs(Int(a) - Int(b)) > 8 { count += 1 }
            }
            return count >= 24
        }
        guard let first = columns.first, let last = columns.last else { fatalError("Missing visible thumb \(viewport)") }
        let minX = CGFloat(first) / 2, maxX = CGFloat(last + 1) / 2
        precondition(maxX - minX == ScrollIndicatorStyle.thickness && !fields.isEmpty)
        precondition(viewport.width == LauncherLayout.toolbarWidth && viewport.midX == root.bounds.midX)
        precondition(viewport.maxX - maxX == GlassWindowLayout.edgeInset && !scroll.hasVerticalScroller)
        precondition(fields.allSatisfy { minX >= $0.maxX + 4 }, "Overlap \(fields) vs \(minX)")
        print("INDICATOR", viewport, "native", scroll.hasVerticalScroller, native as Any,
              "fields", fields.map(\.maxX), "thumb", minX, maxX)
    }

    /// Sample both horizontal strokes (including rounded corners) in the composited 2x render.
    /// A fitting left editor must not inherit any opacity or filter from the right viewport.
    private static func checkSticky(_ editor: NSScrollView, in root: NSView, fixed: CGRect, viewport: CGRect,
                                    offset: CGFloat, image: NSBitmapImageRep, reference: NSBitmapImageRep) {
        let rect = editor.convert(editor.bounds, to: root)
        precondition(rect == fixed && rect.maxX < viewport.midX && editor.enclosingScrollView == nil)
        let bottom = viewport.maxY - LauncherLayout.actionBarHeight - LauncherLayout.editorVerticalInset
        let xs = Int(rect.minX * 2)..<Int(rect.maxX * 2)
        for edge in [rect.minY, bottom] {
            let line = Int(edge * 2)
            let rows = (line - 6)..<(line + 6)
            let sample = rows.map { row in
                Int(image.colorAt(x: Int(rect.midX * 2), y: row)!.usingColorSpace(.sRGB)!.brightnessComponent * 255)
            }
            precondition(image.bitsPerPixel == 32 && reference.bitsPerPixel == 32)
            precondition(sample.max()! - sample.min()! > 8, "Missing stroke at \(edge): \(sample)")
            for y in rows {
                let a = image.bitmapData!.advanced(by: y * image.bytesPerRow + xs.lowerBound * 4)
                let b = reference.bitmapData!.advanced(by: y * reference.bytesPerRow + xs.lowerBound * 4)
                precondition(memcmp(a, b, xs.count * 4) == 0, "Changed editor edge at row \(y), offset \(offset)")
            }
        }
        print("STICKY", offset, "editor", rect, "chrome", rect.minY, bottom, "viewport", viewport)
    }

    private static func checkOtherColumns(_ model: LauncherModel, scheme: ColorScheme) async throws {
        let form = QuicklinkForm()
        let quicklink = QuicklinkEditor(model: model, form: form)
        let single = LauncherFormLayout(error: nil, cancel: {}, submit: {}) {
            PluginFields(nodes: (0..<8).map { PluginPage.Field("item\($0)", "text", "Item \($0)") },
                         focused: .constant(nil), binding: { _ in .constant("") }, submit: {})
        }
        for (index, content) in [AnyView(quicklink), AnyView(single)].enumerated() {
            let window = mount(content, scheme, width: LauncherLayout.toolbarWidth, height: 280)
            defer { window.close() }
            _ = try await snapshot(window)
            let root = window.contentView!
            let fields = descendants(NSTextField.self, in: root).filter(\.isEditable)
            let scroll = fields.first!.enclosingScrollView!
            let document = scroll.documentView!
            precondition(document.bounds.height > scroll.contentSize.height)
            if index == 0 {
                let editor = form.editor!.enclosingScrollView!
                let fixed = editor.convert(editor.bounds, to: root)
                let viewport = scroll.convert(scroll.bounds, to: root)
                let overflow = document.bounds.height - viewport.height
                let reference = try compositedSnapshot(window)
                for offset in [0, floor(overflow / 2), overflow] {
                    scroll.contentView.scroll(to: CGPoint(x: 0, y: offset))
                    scroll.reflectScrolledClipView(scroll.contentView)
                    _ = try await snapshot(window)
                    precondition(scroll.documentVisibleRect.minY == offset)
                    checkSticky(editor, in: root, fixed: fixed, viewport: viewport, offset: offset,
                                image: try compositedSnapshot(window), reference: reference)
                    checkBlur(scroll, in: root, expected: ScrollEdgeFade(
                        offset: offset, viewport: viewport.height, total: document.bounds.height,
                        header: LauncherLayout.secondaryHeaderHeight, footer: LauncherLayout.actionBarHeight), split: true)
                }
                scroll.contentView.scroll(to: .zero)
                _ = try await snapshot(window)
            }
            document.scrollToVisible(CGRect(x: 0, y: document.bounds.maxY - 1, width: 1, height: 1))
            let visible = try await snapshot(window)
            try await Task.sleep(for: ScrollIndicatorStyle.fadeDelay)
            let idle = try await snapshot(window)
            // Measure the last plain input above the quicklink tag picker or final single-column row.
            let ordered = fields.sorted { $0.convert($0.bounds, to: root).midY < $1.convert($1.bounds, to: root).midY }
            let field = fieldEdges(ordered[ordered.count - 2], in: root, image: idle)
            checkIndicator(scroll, in: window, fields: [field], visible: visible, idle: idle)
        }
    }

    private static func checkSharedEdges(_ app: AppModel, scheme: ColorScheme) async throws {
        let header = SettingsMetrics.headerHeight
        let sidebar = SettingsSidebar(app: app, subpageChrome: SettingsSubpageChrome(), updateChrome: {})
        let fixtures: [(AnyView, CGFloat, Bool)] = [
            (AnyView(AskyScrollView { Color.white.frame(height: 600) }), 0, false),
            (AnyView(SearchResultsScrollView { Color.white.frame(height: 600) }), 0, true),
            (AnyView(SettingsScrollView { Color.white.frame(height: 600) }), 0, false),
            (AnyView(SettingsScrollView(topInset: header) { Color.white.frame(height: 600) }), header, false),
            (AnyView(sidebar), SettingsSidebar.headerInset, false)
        ]
        for (fixture, overlap, compact) in fixtures {
            let window = mount(fixture, scheme, width: SettingsMetrics.sidebarWidth, height: 240)
            defer { window.close() }
            let root = window.contentView!
            _ = try await snapshot(window)
            let scroll = descendants(NSScrollView.self, in: root).first { $0.bounds.height == 240 }!
            scroll.contentView.scroll(to: CGPoint(x: 0, y: 40))
            scroll.reflectScrolledClipView(scroll.contentView)
            _ = try await snapshot(window)
            let fade = ScrollEdgeFade(offset: 40, viewport: 240, total: scroll.documentView!.bounds.height,
                                      header: overlap, compact: compact, fadesBottom: overlap == 0)
            precondition(fade.blurSpec.isTopActive && fade.blurSpec.isBottomActive == (overlap == 0))
            checkBlur(scroll, in: root, expected: fade)
            if overlap > 0 { try checkSettingsMask(fade, height: scroll.bounds.height) }
        }
    }

    /// Sample the same mask used by the two Settings viewports. The live layer check
    /// above independently verifies that no filtered strip covers the lower pixels.
    private static func checkSettingsMask(_ fade: ScrollEdgeFade, height: CGFloat) throws {
        precondition(fade.bottom == 0 && fade.blurSpec.bottomFadeHeight == 0 && fade.blurSpec.bottomMaxRadius == 0)
        let renderer = ImageRenderer(content: LinearGradient(stops: fade.stops(height: height),
            startPoint: .top, endPoint: .bottom).frame(width: 2, height: height))
        renderer.scale = 2
        guard let image = renderer.cgImage else { throw CocoaError(.fileReadUnknown) }
        let mask = NSBitmapImageRep(cgImage: image)
        func alpha(_ y: Int) -> CGFloat { mask.colorAt(x: 1, y: y)!.alphaComponent }
        for y in (mask.pixelsHigh - 100)..<mask.pixelsHigh { precondition(alpha(y) == 1) }
        let middle = Int(fade.blurSpec.topFadeEnd)
        precondition(alpha(0) == 0 && alpha(middle) > 0 && alpha(middle) < 1)
        if fade.blurSpec.topFadeEnd == SettingsSidebar.headerInset {
            precondition(alpha(56) > 0 && alpha(144) > alpha(56) && alpha(144) < 1)
        }
        print("SETTINGS MASK", fade.blurSpec.topFadeEnd, "bottom 100 px alpha=1, blur=0")
    }

    private static func checkNativeFade(_ scheme: ColorScheme) async throws {
        let preview = PreviewWrappedText(text: String(repeating: "Preview\n", count: 30))
        let window = mount(preview, scheme, width: 300, height: 120)
        defer { window.close() }
        _ = try await snapshot(window)
        let scroll = descendants(NSScrollView.self, in: window.contentView!).first!
        let clip = scroll.contentView
        // TextKit updates its estimate as new lines enter the viewport.
        // Recompute the end from the actual document after each layout.
        let document = scroll.documentView!
        var end: CGFloat { document.frame.height - clip.bounds.height }
        precondition(end > 80)
        for destination in [{ CGFloat(0) }, { CGFloat(40) }, { end - 1 }, { end }, { CGFloat(0) }] {
            for _ in 0..<5 {
                clip.scroll(to: CGPoint(x: 0, y: destination()))
                scroll.reflectScrolledClipView(clip)
                _ = try await snapshot(window)
                if clip.bounds.minY == destination() { break }
            }
            let offset = clip.bounds.minY
            precondition(offset == destination(), "Native preview offset \(offset) vs \(destination())")
            guard let mask = clip.layer?.mask as? CAGradientLayer, let colors = mask.colors as? [CGColor] else {
                fatalError("Native preview missing clip mask")
            }
            checkBlur(scroll, in: window.contentView!, expected: ScrollEdgeFade(
                offset: offset, viewport: clip.bounds.height, total: document.frame.height))
            precondition(mask.frame == clip.layer!.bounds && scroll.layer?.mask == nil)
            precondition(colors.first?.alpha == (offset > 0 ? 0 : 1))
            precondition(colors.last?.alpha == (end - offset > 1 ? 0 : 1))
        }
        print("PASS native preview fade", scheme)
    }

    private static func checkBlur(_ scroll: NSScrollView, in root: NSView, expected: ScrollEdgeFade, split: Bool = false) {
        let full = scroll.convert(scroll.bounds, to: root)
        let viewport = split ? full.divided(atDistance: full.width / 2, from: .maxXEdge).slice : full
        let hosts = descendants(ScrollEdgeBlurOverlay.EdgeBlurHostView.self, in: root).filter {
            $0.convert($0.bounds, to: root) == viewport
        }
        guard let host = hosts.first else { fatalError("Missing blur host \(viewport)") }
        precondition(hosts.count == 1 && host.spec == expected.blurSpec, "\(host.spec) vs \(expected.blurSpec)")
        precondition(host.hitTest(.zero) == nil && !scroll.layerUsesCoreImageFilters && (scroll.layer?.filters ?? []).isEmpty)
        let layers = (host.layer?.sublayers ?? []).filter { !$0.isHidden && !($0.filters ?? []).isEmpty }
        let spec = host.spec
        precondition(layers.count == [spec.isTopActive, spec.isBottomActive].filter { $0 }.count)
        for layer in layers {
            let top = layer.frame.minY > 0
            let radius = top ? spec.topMaxRadius : spec.bottomMaxRadius
            let filter = layer.filters!.first as! NSObject
            precondition(layer.frame.height == (top ? spec.topFadeEnd : spec.bottomFadeHeight))
            precondition(abs((filter.value(forKey: "inputRadius") as! NSNumber).doubleValue - radius) <= 0.051)
            let mask = filter.value(forKey: "inputMaskImage") as! CGImage
            precondition(mask.height == 128 && mask.width == 1)
            let data = mask.dataProvider!.data!
            let bytes = CFDataGetBytePtr(data)!
            precondition(bytes[3] == (top ? 255 : 0) && bytes[511] == (top ? 0 : 255))
            precondition((94...106).contains(Int(bytes[64 * 4 + 3])))
        }
        print("BLUR", viewport, spec.topMaxRadius, spec.bottomMaxRadius, "layers", layers.count)
    }

    /// cacheDisplay captures the opacity mask but skips the backdrop filter.
    /// Drive the actual layer tree on a 2x Metal target without ordering the window.
    private static func compositedSnapshot(_ window: NSWindow, includeChrome: Bool = false) throws -> NSBitmapImageRep {
        precondition(!window.isVisible && !NSApp.isActive)
        let root = window.contentView!
        root.displayIfNeeded()
        CATransaction.flush()
        guard let layer = root.layer, let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else { throw CocoaError(.featureUnsupported) }
        let width = Int(root.bounds.width * 2), height = Int(root.bounds.height * 2)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead, .shaderWrite]
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor),
              let fence = queue.makeCommandBuffer(),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { throw CocoaError(.fileWriteUnknown) }
        let renderer = CARenderer(mtlTexture: texture, options: [kCARendererMetalCommandQueue: queue])
        let original = layer.transform, position = layer.position
        defer {
            renderer.layer = nil
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.transform = original
            layer.position = position
            CATransaction.commit()
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = CATransform3DMakeScale(2, -2, 1)
        layer.position = CGPoint(x: CGFloat(width) * layer.anchorPoint.x, y: CGFloat(height) * (1 - layer.anchorPoint.y))
        renderer.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        CATransaction.commit()
        renderer.layer = layer
        CATransaction.flush()
        renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
        renderer.addUpdate(renderer.bounds)
        renderer.render()
        renderer.endFrame()
        fence.commit()
        fence.waitUntilCompleted()
        precondition(fence.status == .completed)
        texture.getBytes(context.data!, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        let image = NSBitmapImageRep(cgImage: context.makeImage()!)
        image.size = root.bounds.size
        if includeChrome {
            precondition(image.colorAt(x: width - 60, y: height / 2)!.alphaComponent > 0.99, "Empty Settings render")
            // The titlebar is a sibling of the full-size content view.
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
            for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                let button = window.standardWindowButton(type)!
                let icon = bitmap(button.bounds.size)
                button.cacheDisplay(in: button.bounds, to: icon)
                NSGraphicsContext.current!.cgContext.draw(icon.cgImage!, in: button.convert(button.bounds, to: nil))
            }
        }
        return image
    }

    static func settingsScrollSamples(_ app: AppModel, target: URL) async throws {
        var pages = [NSBitmapImageRep](), scrolled = [NSBitmapImageRep]()
        app.settingsRouter.selectTab(.screenshot)
        for scheme in [ColorScheme.light, .dark] {
            NSApp.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            app.preferences.appearance = scheme == .dark ? "dark" : "light"
            let window = SettingsWindow.make(app: app)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            let root = window.contentView!
            window.setContentSize(NSSize(width: SettingsMetrics.windowWidth, height: 790))
            root.layoutSubtreeIfNeeded()
            _ = try await snapshot(window)
            pages.append(try compositedSnapshot(window, includeChrome: true))
            window.setContentSize(SettingsWindow.initialSize)
            _ = try await snapshot(window)
            guard let split = window.contentViewController?.children.first as? NSSplitViewController else {
                fatalError("Missing settings split")
            }
            let panes = split.splitViewItems.map { item in
                let candidates = descendants(NSScrollView.self, in: item.viewController.view)
                guard let pane = candidates.filter({ !$0.isHiddenOrHasHiddenAncestor && !$0.visibleRect.isEmpty })
                    .max(by: { $0.bounds.height < $1.bounds.height }), pane.bounds.height > 500 else {
                    fatalError("Missing scroll view: \(candidates.map { $0.bounds })")
                }
                return pane
            }
            precondition(panes.count == 2, "Expected sidebar and detail")
            let offsets: [CGFloat] = [166, 142]
            for (pane, offset) in zip(panes, offsets) {
                pane.contentView.scroll(to: CGPoint(x: 0, y: offset))
                pane.reflectScrolledClipView(pane.contentView)
            }
            _ = try await snapshot(window)
            for (index, pane) in panes.enumerated() {
                let offset = pane.contentView.bounds.minY
                let total = pane.documentView!.bounds.height
                precondition(offset == offsets[index] && offset + pane.bounds.height < total)
                let fade = ScrollEdgeFade(offset: offset, viewport: pane.bounds.height, total: total,
                    header: index == 0 ? SettingsSidebar.headerInset : SettingsPageLayout.headerHeight, fadesBottom: false)
                checkBlur(pane, in: root, expected: fade)
                try checkSettingsMask(fade, height: pane.bounds.height)
            }
            let sample = try compositedSnapshot(window, includeChrome: true)
            scrolled.append(sample)

            // Move the same icons into the clear interior and compare opaque ink.
            // Ignore the sidebar's stationary background glow and the scroll thumbs.
            for (pane, offset) in zip(panes, offsets) {
                pane.contentView.scroll(to: CGPoint(x: 0, y: offset + 80))
                pane.reflectScrolledClipView(pane.contentView)
            }
            _ = try await snapshot(window)
            let reference = try compositedSnapshot(window)
            for left in [SettingsMetrics.sidebarContentInset, SettingsMetrics.sidebarWidth + 1 +
                         SettingsMetrics.contentHorizontalPadding + SettingsMetrics.rowHorizontalPadding] {
                let x0 = Int(2 * left)
                var matches = 0
                for y in (sample.pixelsHigh - 64)..<sample.pixelsHigh {
                    for x in (x0 + 3)..<(x0 + 29) {
                        let pixel = reference.colorAt(x: x, y: y - 160)!
                        guard pixel.blueComponent - pixel.redComponent > 0.2 else { continue }
                        if sample.colorAt(x: x, y: y) == pixel { matches += 1 }
                    }
                }
                precondition(matches > 100, "Bottom artwork lost contrast at x=\(left): \(matches) matching pixels")
                print("SETTINGS INK", scheme, left, matches, "identical pixels")
            }
        }
        try save([pages], to: target.appending(path: "settings-page-light-dark@2x.png"))
        try save([scrolled], to: target.appending(path: "settings-scroll-top-bleed-no-bottom-fade-light-dark@2x.png"))
    }

    private static func launcherSample(_ app: AppModel, scheme: ColorScheme) async throws -> NSBitmapImageRep {
        let model = LauncherModel(app: app, searchProviders: [], clipboardTextProvider: { "" })
        let state = LauncherPresentationState()
        state.isPresented = true
        state.hasExpanded = true
        model.isPresented = true
        model.query = "screen"
        try await Task.sleep(for: .milliseconds(250))
        // Stable groups for the real Launcher result list without indexing the user's applications.
        let commands = ["quickLinks", "calculatorHistory", "quicklink-create", "screenshotArea", "screenshotFullScreen", "screenshotScroll"]
        model.results = commands.map { key in
            let command = AppModel.searchCommands.first { $0.0 == key }!
            return SearchResult(source: .keyword, target: TargetRef(kind: "search-command", identifier: key),
                                title: command.1, actions: [.open], score: 100)
        }
        let applications = [("截图", "Utilities/Screenshot"), ("屏幕共享", "Utilities/Screen Sharing"),
                            ("脚本编辑器", "Utilities/Script Editor"), ("屏幕使用时间", "System Settings"),
                            ("自动操作", "Automator"), ("文本编辑", "TextEdit")]
        model.results += applications.map { title, path in
            let url = URL(filePath: "/System/Applications/\(path).app")
            return SearchResult(source: .app, target: TargetRef(kind: "app", identifier: url.path),
                                title: title, subtitle: url.deletingLastPathComponent().path, actions: [.open], score: 90)
        }
        model.selection = 4
        let width = LauncherLayout.toolbarWidth, height = LauncherLayout.expandedHeight
        let view = LauncherView(model: model, presentation: state)
            .frame(width: width, height: height)
            .background(SolidWindowPalette.settingsDialogBackground(scheme),
                        in: RoundedRectangle(cornerRadius: LauncherLayout.shellCornerRadius))
        let window = mount(view, scheme, width: width + 32, height: height + 32)
        defer { window.close() }
        _ = try await snapshot(window)
        let root = window.contentView!
        let scroll = descendants(NSScrollView.self, in: root).first { $0.bounds.height == height }!
        scroll.contentView.scroll(to: CGPoint(x: 0, y: 68))
        scroll.reflectScrolledClipView(scroll.contentView)
        _ = try await snapshot(window)
        precondition(scroll.documentVisibleRect.minY == 68 && model.query == "screen")
        checkBlur(scroll, in: root, expected: ScrollEdgeFade(offset: 68, viewport: height, total: scroll.documentView!.bounds.height,
                                                            header: LauncherLayout.inputHeight, footer: LauncherLayout.actionBarHeight))
        return try compositedSnapshot(window)
    }

    static func polishChecks(_ app: AppModel) async throws {
        NSApp.finishLaunching()
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(getpid()), "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        let env = ProcessInfo.processInfo.environment
        let language = env["ASKY_LAYOUT_LANGUAGE"]!
        precondition(Bundle.main.preferredLocalizations.first == language, "\(Bundle.main.preferredLocalizations)")
        let target = URL(filePath: env["ASKY_SCRIPT_IMAGES"]!)
        if language == "zh-Hans" { try await pathChecks(app, target: target) }
        app.preferences.quicklinks = [Quicklink(name: "项目文档", template: "https://example.com/docs", keyword: "docs")]
        var samples: [NSBitmapImageRep] = [], dialogs: [NSBitmapImageRep] = []
        var pages = [[NSBitmapImageRep]](repeating: [], count: 2)
        for scheme in [ColorScheme.light, .dark] {
            NSApp.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            app.preferences.appearance = scheme == .dark ? "dark" : "light"
            let model = LauncherModel(app: app, searchProviders: [], clipboardTextProvider: { "" })
            model.isPresented = true
            let dialog = mount(VStack(spacing: 12) {
                SettingsSubpageHeader(title: L10n.text("快速链接"), onBack: {}).frame(height: SettingsMetrics.headerHeight)
                DialogFields(close: {})
            }, scheme, width: 584, height: 530)
            defer { dialog.close() }
            _ = try await snapshot(dialog)
            let dialogX = choices(dialog).map(\.minX)
            let resize = try await checkResize(scheme)
            print("GEOMETRY", language, scheme, dialogX, resize)
            try await checkOtherColumns(model, scheme: scheme)
            guard language == "zh-Hans" else { continue }
            try await checkNativeFade(scheme)
            try await checkSharedEdges(app, scheme: scheme)
            try await checkDialogKeys()
            samples.append(try await launcherSample(app, scheme: scheme))
            dialogs.append(try await snapshot(dialog))
            try await checkHover("settings", frame("settings-subpage-back", dialog), in: dialog, positive: true)
            app.settingsRouter.selectTab(.quicklinks)
            let page = mount(SettingsView(app: app).environment(\.previewRecordActions, true),
                             scheme, width: 608, height: 630)
            defer { page.close() }
            _ = try await snapshot(page)
            let root = page.contentView!
            let fields = descendants(NSTextField.self, in: root).filter(\.isEditable)
            let boxes = frames(page, role: .checkBox)
            func field(_ keyword: String) -> CGRect {
                guard let input = fields.first(where: { $0.stringValue == keyword }) else { fatalError("Missing \(keyword)") }
                return input.convert(input.bounds, to: root)
            }
            let item = field("docs")
            for keyword in ["ql", "qlc"] {
                let command = field(keyword)
                precondition(boxes.contains { abs($0.midY - command.midY) < 2 && $0.minX > command.maxX }, "\(keyword) \(boxes)")
            }
            precondition(!boxes.contains { abs($0.midY - item.midY) < 2 })
            let recorder = descendants(HotKeyRecorderField.self, in: root).map { $0.convert($0.bounds, to: root) }
                .first { abs($0.midY - item.midY) < 2 }!
            let anchor = descendants(SettingsMoreMenuAnchorView.self, in: root).first {
                abs($0.convert($0.bounds, to: root).midY - item.midY) < 2
            }!
            let menu = anchor.convert(anchor.bounds, to: root)
            precondition(item.maxX < recorder.minX && recorder.maxX < menu.minX)
            precondition(anchor.itemTitles == [L10n.text("编辑"), L10n.text("删除")])
            precondition(root.bounds.contains(menu.insetBy(dx: 0, dy: -18)))
            pages[0].append(try await snapshot(page))
            anchor.openMenu()
            guard let overlay = SettingsMoreMenuPresenter.shared.activeOverlay,
                  overlay.model.entries.compactMap(\.title) == anchor.itemTitles else { fatalError("Menu mismatch") }
            precondition(overlay.model.entries.map(\.isSelectable) == [true, false, true])
            guard case .divider = overlay.model.entries[1].kind else { fatalError("Missing record action divider") }
            let expanded = try await snapshot(page)
            // Pair each full page with the expanded menu detail from the same window.
            let top = min(expanded.size.height - 204, floor(menu.midY - 118))
            let crop = CGRect(x: 0, y: 2 * top, width: CGFloat(expanded.pixelsWide), height: 408)
            let detail = NSBitmapImageRep(cgImage: expanded.cgImage!.cropping(to: crop)!)
            detail.size = CGSize(width: expanded.size.width, height: 204)
            pages[1].append(detail)
            SettingsMoreMenuPresenter.shared.dismiss(animated: false)
        }
        if !samples.isEmpty {
            try save([samples], to: target.appending(path: "launcher-progressive-blur-light-dark@2x.png"))
            try save(pages, to: target.appending(path: "self-created-lists-right-menu-light-dark@2x.png"))
            try save([dialogs], to: target.appending(path: "settings-dialogs-aligned-labels-light-dark@2x.png"))
        }
        precondition(app.keychain.isIsolated && Keychain.systemOperationCount == 0)
        print("PASS form polish", language, "isolated system Keychain operations", Keychain.systemOperationCount)
        precondition(!NSApp.isActive && !NSApp.windows.contains(where: \.isVisible))
    }
}

private struct PathRows: View {
    @Bindable var app: AppModel
    @FocusState private var focus: String?
    @State private var terminal = "~/Projects"
    @State private var plugin = "~/Projects/Studio"
    @State private var downloads: String?

    var body: some View {
        VStack(spacing: 0) {
            LabeledContent(L10n.text("保存位置")) {
                SettingsOutputDirectoryPicker(title: L10n.text("保存位置"),
                    directory: app.preferences.resolvedScreenshotSaveDirectory,
                    defaultDirectory: .downloadsDirectory) { app.preferences.screenshotSaveDirectoryPath = $0 }
            }.settingsCardRow()
            SettingsCardDivider()
            LabeledContent(L10n.text("保存位置")) {
                SettingsOutputDirectoryPicker(title: L10n.text("保存位置"),
                    directory: downloads.map { URL(filePath: $0) } ?? .downloadsDirectory,
                    defaultDirectory: .downloadsDirectory) { downloads = $0 }
            }.settingsCardRow()
            SettingsCardDivider()
            LabeledContent(L10n.text("工作目录")) {
                PathInput(title: L10n.text("工作目录"), text: $terminal, mode: .workingDirectory,
                          focus: $focus, index: "workingDirectory").frame(width: SettingsMetrics.standardInputWidth)
            }.settingsCardRow()
            SettingsCardDivider()
            LabeledContent(L10n.text("插件目录")) {
                PathInput(title: L10n.text("插件目录"), text: $plugin, mode: .pluginDirectory,
                          focus: $focus, index: "plugin").frame(width: SettingsMetrics.standardInputWidth)
            }.settingsCardRow()
        }
        .labeledContentStyle(SettingsLabelStyle())
        .settingsCardSurface()
        .padding(16)
    }
}

extension LauncherSurfacesRegression {
    private static func pathChecks(_ app: AppModel, target: URL) async throws {
        let base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: base)
            SettingsFileSelectionFixture.pathSelection = nil
            app.preferences.screenshotSaveDirectoryPath = nil
        }
        let file = base.appending(path: "file.txt")
        try Data().write(to: file)
        let initial = await PathInputMode.file.initialDirectory(file.path)
        let missing = await PathInputMode.folder.initialDirectory(base.path + "/new/nested")
        precondition(initial.path == base.path && missing.path == base.path)
        let invalid = await PathInputMode.validatedOutput(file.path + "/child", defaultDirectory: base)
        precondition(invalid == nil && PathInputMode.absolute("~/Projects") == NSHomeDirectory() + "/Projects")
        var images = [NSBitmapImageRep]()
        for scheme in [ColorScheme.light, .dark] {
            let window = mount(PathRows(app: app), scheme, width: 520, height: 258)
            defer { window.close() }
            let root = window.contentView!
            let image = try await snapshot(window)
            images.append(image)
            let buttons = descendants(FormButtonAnchor.Anchor.self, in: root)
            let fields = descendants(NSTextField.self, in: root).filter(\.isEditable)
            precondition(buttons.count == 4 && fields.count == 4)
            let rects = buttons.map { $0.convert($0.bounds, to: root) }
            for (i, rect) in rects.enumerated() {
                let text = fields[i].convert(fields[i].bounds, to: root)
                let inputRight = root.bounds.width - 16 - SettingsMetrics.rowHorizontalPadding
                precondition(rect.width == 28 && rect.height == 28 && inputRight - rect.midX == 16)
                precondition(abs(text.midY - rect.midY) <= 1)
                if i > 0 { precondition(abs(rect.midY - rects[i - 1].midY) == 56.5) }
            }
            guard scheme == .dark else { continue }
            let field = fields[0]
            let pasteboard = NSPasteboard.withUniqueName()
            defer { pasteboard.releaseGlobally() }
            precondition(pasteboard.setString("~/My Projects", forType: .string))
            precondition(window.makeFirstResponder(field))
            guard let pasteEditor = field.currentEditor() as? NSTextView else { throw CocoaError(.coderValueNotFound) }
            pasteEditor.selectAll(nil)
            precondition(pasteEditor.readSelection(from: pasteboard, type: .string))
            try await Task.sleep(for: .milliseconds(100))
            window.makeFirstResponder(fields[1])
            _ = try await waitFor("pasted home path") {
                app.preferences.screenshotSaveDirectoryPath == NSHomeDirectory() + "/My Projects" ? true : nil
            }
            let path = base.path + "/new folder"
            let editor = try type(path, into: field)
            try await Task.sleep(for: .milliseconds(100))
            editor.insertNewline(nil)
            try await Task.sleep(for: .milliseconds(180))
            _ = try await waitFor("typed output") { app.preferences.screenshotSaveDirectoryPath == path ? true : nil }
            _ = try type("relative", into: field)
            try await Task.sleep(for: .milliseconds(100))
            window.makeFirstResponder(fields[1])
            try await Task.sleep(for: .milliseconds(150))
            precondition(app.preferences.screenshotSaveDirectoryPath == path && field.stringValue != "relative")
            var selections = 0
            SettingsFileSelectionFixture.pathSelection = { directory, isFile in
                precondition(!isFile && directory.path == base.path)
                selections += 1
                return selections == 1 ? nil : base
            }
            _ = try type(base.path + "/unfinished", into: field)
            try await Task.sleep(for: .milliseconds(100))
            buttons[0].action?()
            try await Task.sleep(for: .milliseconds(150))
            precondition(selections == 1 && app.preferences.screenshotSaveDirectoryPath == path)
            buttons[0].action?()
            _ = try await waitFor("directory selection") { app.preferences.screenshotSaveDirectoryPath == base.path ? true : nil }
            let clear = try type("", into: field)
            try await Task.sleep(for: .milliseconds(100))
            clear.insertNewline(nil)
            _ = try await waitFor("default directory") { app.preferences.screenshotSaveDirectoryPath == nil ? true : nil }
        }
        try save([images], to: target.appending(path: "path-inputs-closeup-1to1@2x.png"))
    }
}
