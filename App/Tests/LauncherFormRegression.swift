import AppKit
import Carbon.HIToolbox
import Contracts
import DirectActions
import LocalStore
import SwiftUI
import ToolService

/// Render the editors without showing a window or reading desktop contents.
@main @MainActor
private enum LauncherFormRegression {
    static func main() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        Task { @MainActor in
            do {
                try await check()
                print("PASS: launcher forms in both appearances, system Keychain operations=0")
                exit(0)
            } catch {
                print(error)
                exit(1)
            }
        }
        NSApp.run()
    }

    static func checkLabelAlignment() async throws {
        for launcher in [true, false] {
            let heights: [CGFloat] = [22, launcher ? 34 : 32, 100]
            var centers: [CGFloat: CGFloat] = [:]
            var tops: [CGFloat: CGFloat] = [:]
            let rows = ForEach(heights, id: \.self) { height in
                LabeledContent {
                    Color.clear.frame(width: 120, height: height)
                        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { tops[height] = $0 }
                } label: {
                    Text("Label")
                        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).midY } action: { centers[height] = $0 }
                }
            }
            let panel = LauncherPanel()
            panel.setContentSize(NSSize(width: LauncherLayout.toolbarWidth, height: LauncherLayout.expandedHeight))
            let host = NSHostingView(rootView: Group {
                if launcher { LauncherSingleColumn { rows } }
                else { VStack { rows }.labeledContentStyle(SettingsLabelStyle()) }
            })
            panel.contentView = host
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(150))
            precondition(!panel.isVisible && !NSApp.isActive)
            for height in heights {
                guard let center = centers[height], let top = tops[height] else { throw CocoaError(.coderValueNotFound) }
                let expected = min(height, launcher ? 34 : 32) / 2
                precondition(abs(center - top - expected) <= 1, "Label should align with the first input line")
            }
        }
    }

    static func checkPluginPaths() async throws {
        let panel = LauncherPanel()
        panel.setContentSize(NSSize(width: LauncherLayout.toolbarWidth, height: LauncherLayout.expandedHeight))
        let directory = FileManager.default.temporaryDirectory.standardizedFileURL
        let selected = directory.appending(path: "sample.txt")
        var values = ["source": selected.path, "destination": directory.path]
        var focused: String?
        let fields = PluginFields(nodes: [.init("source", "file", "Source"), .init("destination", "folder", "Destination")],
            focused: Binding(get: { focused }, set: { focused = $0 }),
            binding: { field in Binding(get: { values[field.id]! }, set: { values[field.id] = $0 }) }, submit: {})
        let host = NSHostingView(rootView: fields)
        panel.contentView = host
        host.layoutSubtreeIfNeeded()
        defer { SettingsFileSelectionFixture.pathSelection = nil }
        try await Task.sleep(for: .milliseconds(150))
        let buttons = FormKeyLoop.controls(in: host).compactMap { $0 as? FormButtonAnchor.Anchor }
        precondition(buttons.count == 2)
        var modes = [Bool]()
        SettingsFileSelectionFixture.pathSelection = { initial, isFile in
            precondition(panel.selectingPath && initial.path == directory.path)
            modes.append(isFile)
            return isFile ? directory.appending(path: "next.txt") : nil
        }
        for (index, id) in ["source", "destination"].enumerated() {
            buttons[index].action?()
            try await Task.sleep(for: .milliseconds(180))
            precondition(!panel.selectingPath && focused == id && !panel.isVisible && !NSApp.isActive)
        }
        precondition(modes == [true, false] && values["source"] == directory.appending(path: "next.txt").path)
        precondition(values["destination"] == directory.path)
    }

    static func check() async throws {
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(getpid()), "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        try await checkLabelAlignment()
        try await checkPluginPaths()
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try AppModel(root: root)
        precondition(app.keychain.isIsolated)
        let model = LauncherModel(app: app, searchProviders: [])
        let manifest = try JSONDecoder().decode(PluginManifest.self, from: Data(contentsOf:
            URL(filePath: "examples/plugins/studio/asky-plugin.json")))
        let plugin = InstalledPlugin(manifest: manifest, repository: root.path, commit: "fixture",
                                     enabled: true, configuration: [:])
        guard let list = manifest.settingsList, let command = plugin.availableCommands.first else {
            throw CocoaError(.coderValueNotFound)
        }
        var dismissed = 0
        model.onHide = { dismissed += 1 }
        func press(_ code: Int, _ flags: NSEvent.ModifierFlags = []) -> Bool {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                isARepeat: false, keyCode: UInt16(code))!
            return model.activeForm?.handle(event, model: model) == true
        }

        model.activeForm = .quicklink(QuicklinkForm(direct: false))
        var settingsOpened = 0
        let shortcutPanel = LauncherPanel()
        shortcutPanel.onOpenSettings = { settingsOpened += 1 }
        shortcutPanel.onActionKey = { model.activeForm?.handle($0, model: model) == true }
        shortcutPanel.editingForm = true
        let comma = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
            windowNumber: 0, context: nil, characters: ",", charactersIgnoringModifiers: ",",
            isARepeat: false, keyCode: 43)!
        shortcutPanel.sendEvent(comma)
        precondition(settingsOpened == 1, "Cmd-comma must open Settings from a launcher form")
        shortcutPanel.editingForm = false
        shortcutPanel.typeMenuPresented = { true }
        shortcutPanel.sendEvent(comma)
        precondition(settingsOpened == 2, "Cmd-comma must open Settings from the type menu")

        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            NSApp.appearance = NSAppearance(named: appearance)
            let panel = LauncherPanel()
            let size = NSSize(width: LauncherLayout.toolbarWidth, height: LauncherLayout.expandedHeight)
            panel.setContentSize(size)
            let presentation = LauncherPresentationState()
            presentation.isPresented = true
            model.activeForm = .quicklink(QuicklinkForm(direct: false))
            // A tinted backdrop makes opaque white and near-black input fills detectable.
            let backdrop = appearance == .aqua
                ? [Color(red: 0.87, green: 0.78, blue: 0.73), Color(red: 1, green: 0.83, blue: 0.86)]
                : [Color(red: 0.23, green: 0.21, blue: 0.21), Color(red: 0.19, green: 0.20, blue: 0.22)]
            var view: NSView = NSHostingView(rootView: LauncherView(model: model, presentation: presentation)
                .background(LinearGradient(colors: backdrop, startPoint: .leading, endPoint: .trailing),
                            in: RoundedRectangle(cornerRadius: LauncherLayout.shellCornerRadius, style: .circular)))
            panel.contentView = view
            panel.editingForm = true
            panel.onActionKey = { model.activeForm?.handle($0, model: model) == true }
            func key(_ code: Int, _ modifiers: NSEvent.ModifierFlags = []) async throws {
                let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                    windowNumber: panel.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
                    isARepeat: false, keyCode: UInt16(code))!
                if SettingsChoicePresenter.shared.activeOverlay != nil || FormPickerOverlayController.active != nil {
                    NSApp.sendEvent(event)
                } else {
                    panel.sendEvent(event)
                }
                try await Task.sleep(for: .milliseconds(90))
                precondition(!panel.isVisible && !NSApp.isActive && model.activeForm != nil)
            }
            func tour(_ start: NSTextView, prompts: [String]) async throws {
                let editor = start.enclosingScrollView!
                let fixed = editor.convert(editor.bounds, to: nil)
                precondition(panel.makeFirstResponder(start))
                try await Task.sleep(for: .milliseconds(90))
                for reverse in [false, true] {
                    let order = reverse ? Array(prompts.reversed()) : prompts
                    for prompt in order + ["editor"] {
                        try await key(kVK_Tab, reverse ? .shift : [])
                        precondition(editor.convert(editor.bounds, to: nil) == fixed)
                        let responder = panel.firstResponder
                        if prompt == "editor" {
                            precondition(responder === start, "Expected multiline editor, got \(String(describing: responder))")
                        } else if prompt == "choice" {
                            precondition(responder is SettingsChoiceAnchorView, "Missing application picker")
                        } else {
                            let field = (responder as? NSTextView)?.delegate as? NSTextField
                            let actual = field?.placeholderAttributedString?.string ?? field?.placeholderString
                            precondition(actual == prompt, "Expected \(prompt), got \(String(describing: actual))")
                        }
                        if prompt != "editor" {
                            let control = (responder as? FormButtonAnchor.Anchor) as NSView?
                                ?? (responder as? SettingsChoiceAnchorView)
                                ?? ((responder as? NSTextView)?.delegate as? NSTextField)
                            guard let control else { fatalError("Missing focused control") }
                            let frame = control.convert(control.bounds, to: nil)
                            let halfHeight = max(frame.height, SettingsMetrics.controlHeight) / 2
                            let shell = panel.contentLayoutRect
                            precondition(frame.midY - halfHeight >= shell.minY + LauncherLayout.actionBarHeight &&
                                         frame.midY + halfHeight <= shell.maxY - LauncherLayout.secondaryHeaderHeight,
                                         "Tab reverse=\(reverse) \(prompt) under chrome: \(frame) in \(shell)")
                        }
                    }
                }
            }
            func capture(_ name: String) async throws {
                view.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(150))
                view.layoutSubtreeIfNeeded()
                precondition(!panel.isVisible && !NSApp.isActive && view.bounds.size == size)
                let submit = footerFrame("launcher-form-submit")
                let menu = footerFrame("launcher-app-menu-button")
                precondition(submit.maxX == view.bounds.width - GlassWindowLayout.edgeInset &&
                             menu.minX == GlassWindowLayout.edgeInset, "\(name) submit \(submit) menu \(menu)")
                print("FOOTER", appearance.rawValue, name, submit.maxX, menu.minX)
                guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                view.cacheDisplay(in: view.bounds, to: bitmap)
                if name == "quicklink" {
                    // Compare the empty editor and trailing fields with the backdrop at the same x.
                    func green(_ x: CGFloat, _ y: CGFloat) -> CGFloat {
                        bitmap.colorAt(x: Int(x * CGFloat(bitmap.pixelsWide)),
                                       y: Int(y * CGFloat(bitmap.pixelsHigh)))!.usingColorSpace(.sRGB)!.greenComponent
                    }
                    precondition(abs(green(0.3, 0.5) - green(0.3, 0.15)) < 0.04)
                    // Sample inside the field, away from the Quicklink icon picker.
                    let x: CGFloat = 0.85
                    for y in [0.21, 0.37, 0.53] as [CGFloat] {
                        precondition(abs(green(x, y) - green(x, 0.15)) < 0.04, name)
                    }
                }
                guard let png = bitmap.representation(using: .png, properties: [:]) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                try png.write(to: URL(filePath: "build/form-\(name)-\(appearance.rawValue).png"))
            }

            func tokenButton(in parent: NSView) -> SettingsChoiceAnchorView? {
                if let trigger = parent as? SettingsChoiceAnchorView, !trigger.canFocus { return trigger }
                for child in parent.subviews {
                    if let trigger = tokenButton(in: child) { return trigger }
                }
                return nil
            }

            func footerFrame(_ id: String) -> CGRect {
                var visited = Set<ObjectIdentifier>()
                func find(_ node: NSObject) -> CGRect? {
                    guard visited.insert(ObjectIdentifier(node)).inserted else { return nil }
                    func value(_ selector: Selector) -> AnyObject? {
                        guard node.responds(to: selector) else { return nil }
                        return node.perform(selector)?.takeUnretainedValue()
                    }
                    if value(#selector(NSAccessibilityProtocol.accessibilityIdentifier)) as? String == id,
                       let rect = (node.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue {
                        return view.convert(panel.convertFromScreen(rect), from: nil)
                    }
                    for child in value(#selector(NSAccessibilityProtocol.accessibilityChildren)) as? [NSObject] ?? [] {
                        if let rect = find(child) { return rect }
                    }
                    return (node as? NSView)?.subviews.compactMap(find).first
                }
                guard let rect = find(view), !rect.isEmpty else { fatalError("Missing \(id)") }
                return rect
            }

            let picker = SettingsChoicePresenter.shared
            let outside = NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 10, y: 100), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 1)!
            precondition(press(kVK_Escape) && model.activeForm == nil)
            let link = QuicklinkForm()
            model.activeForm = .quicklink(link)
            try await capture("quicklink")
            var iconSelections = 0
            let grid = QuicklinkIconGrid(form: link) { iconSelections += 1 }
            precondition(link.iconSymbol == nil)
            grid.select("book")
            precondition(link.iconSymbol == "book" && iconSelections == 1)
            // The hover surface uses AppKit, so capture the grid in a hidden hosting view.
            let gridPanel = LauncherPanel()
            let gridView = NSHostingView(rootView: grid.background(Color(nsColor: .windowBackgroundColor)))
            gridPanel.setContentSize(gridView.fittingSize)
            gridPanel.contentView = gridView
            gridView.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(100))
            precondition(!gridPanel.isVisible && !NSApp.isActive)
            guard let bitmap = gridView.bitmapImageRepForCachingDisplay(in: gridView.bounds) else {
                throw CocoaError(.fileWriteUnknown)
            }
            gridView.cacheDisplay(in: gridView.bounds, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            try png.write(to: URL(filePath: "build/quicklink-grid-\(appearance.rawValue).png"))
            grid.select("link")
            precondition(link.iconSymbol == nil && iconSelections == 2)
            guard let linkScroll = link.editor?.enclosingScrollView else { throw CocoaError(.coderValueNotFound) }
            let bounds = linkScroll.convert(linkScroll.bounds, to: view)
            precondition(abs(bounds.minX - (size.width - 640) / 2) <= 1 && abs(bounds.maxX - (size.width - 24) / 2) <= 1,
                         "The editor should occupy the left half of the centered form")
            guard let trigger = tokenButton(in: view) else { preconditionFailure("Missing Quicklink placeholder button") }
            let triggerFrame = trigger.convert(trigger.bounds, to: nil)
            let textFrame = linkScroll.convert(linkScroll.bounds, to: nil)
            precondition(abs(triggerFrame.maxX - (textFrame.maxX - 8)) <= 1.5)
            precondition(abs(triggerFrame.maxY - textFrame.minY) <= 1.5)
            precondition(picker.activeOverlay == nil)
            precondition(!link.canSave(app) && link.nameError != nil && link.templateError != nil)
            precondition(press(kVK_Return, .command) && link.attemptedSave && model.activeForm != nil)
            try await capture("quicklink-errors")
            guard let linkEditor = link.editor else { throw CocoaError(.coderValueNotFound) }
            try await tour(linkEditor, prompts: [L10n.text("例如：Linear 搜索、项目目录", table: .commands),
                "choice", L10n.text("不能包含空格，不区分大小写。", table: .commands), L10n.text("输入或选择标签", table: .snippets)])
            try await key(kVK_Tab)
            try await key(kVK_Tab)
            let application = panel.firstResponder as! SettingsChoiceAnchorView
            // The catalog is loaded asynchronously. Navigate only after there is
            // an installed app below the system default, even on a cold build.
            for _ in 0..<200 where application.itemTitles.count < 2 {
                try await Task.sleep(for: .milliseconds(50))
                view.layoutSubtreeIfNeeded()
            }
            precondition(application.itemTitles.count > 1 && application.showsKeyboardFocusRing)
            try await key(kVK_Space)
            precondition(FormPickerOverlayController.active?.isOpen("quicklink-application") == true)
            // Exercise the return from the actual search editor, not just the opening transition.
            for _ in 0..<80 where !(panel.firstResponder is NSTextView) {
                try await Task.sleep(for: .milliseconds(25))
                view.layoutSubtreeIfNeeded()
            }
            precondition(panel.firstResponder is NSTextView && !application.showsKeyboardFocusRing)
            try await Task.sleep(for: .milliseconds(300))
            guard let apps = panel.menuDocumentProbe?.enclosingScrollView,
                  let linkPage = panel.editorDocumentProbe?.enclosingScrollView else { fatalError("Missing application list") }
            if apps.documentView!.frame.height > apps.contentSize.height {
                let origin = linkPage.contentView.bounds.origin
                let rect = apps.convert(apps.bounds, to: nil)
                let before = apps.contentView.bounds.minY
                let cg = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: -3, wheel2: 0, wheel3: 0)!
                cg.location = CGPoint(x: rect.midX, y: NSScreen.screens[0].frame.maxY - rect.midY)
                panel.sendEvent(NSEvent(cgEvent: cg)!)
                try await Task.sleep(for: .milliseconds(150))
                precondition(apps.contentView.bounds.minY > before && linkPage.contentView.bounds.origin == origin)
            }
            try await key(kVK_DownArrow)
            try await key(kVK_Return)
            precondition(FormPickerOverlayController.active == nil, "App menu stayed open after Return")
            precondition(panel.firstResponder === application, "After Return: \(String(describing: panel.firstResponder)) vs \(application)")
            precondition(!link.applicationPath.isEmpty, "Return did not select the next application")
            try await key(kVK_UpArrow)
            precondition(FormPickerOverlayController.active?.isOpen("quicklink-application") == true)
            try await key(kVK_Escape)
            precondition(FormPickerOverlayController.active == nil, "App menu stayed open after Escape")
            precondition(panel.firstResponder === application, "After Escape: \(String(describing: panel.firstResponder)) vs \(application)")
            precondition(application.showsKeyboardFocusRing)
            try await key(kVK_Space)
            guard let appMenu = FormPickerOverlayController.active else { preconditionFailure("Missing app menu") }
            precondition(!appMenu.handleLocalEvent(outside), "Swallowed outside click")
            precondition(!appMenu.isPresented && panel.firstResponder !== application && !application.showsKeyboardFocusRing)
            link.applicationPath = ""
            panel.makeFirstResponder(linkEditor)
            try await Task.sleep(for: .milliseconds(100))
            link.pasteClipboard(" \thttps://example.com/?q=\r\n")
            link.insert("{query}")
            precondition(link.template == "https://example.com/?q={query}" && link.templateError == nil)
            linkEditor.selectAll(nil)
            link.pasteClipboard("  ~/My Projects/Notes.txt\n")
            precondition(link.template == "~/My Projects/Notes.txt" && link.templateError == nil)
            linkEditor.selectAll(nil)
            link.insert("https://example.com/key?x=1")
            linkEditor.setSelectedRange((linkEditor.string as NSString).range(of: "key"))
            precondition(press(kVK_ANSI_P, .command))
            guard let menu = picker.activeOverlay?.model else { preconditionFailure("Missing Quicklink menu") }
            precondition(menu.searchable && menu.placement.expandsUpward && !menu.placement.isScrollable)
            precondition(menu.selectedIndex == -1)
            precondition(menu.options.map(\.searchKeywords) == Quicklink.supportedPlaceholders)
            try await Task.sleep(for: .seconds(SettingsChoiceLayout.openFrameDelay + SettingsChoiceLayout.openAnimationDuration))
            try await capture("quicklink-placeholders")
            menu.searchQuery = "query"
            precondition(menu.filteredOptions.map(\.title) == [L10n.text("搜索词", table: .commands)])
            menu.onSelect(menu.filteredOptions[0].id)
            precondition(link.template == "https://example.com/{query}?x=1")
            precondition(menu.isClosing || picker.activeOverlay == nil)
            picker.dismiss(animated: false)
            link.name = " Search "
            for invalid in ["javascript:alert(1)", "https://example.org/a b", "~/../etc"] {
                link.template = invalid
                precondition(link.templateError != nil && !link.canSave(app))
            }
            link.iconSymbol = "book"
            link.applicationPath = "/Applications/Safari.app"
            link.template = "https://example.com/{query}"
            link.tag = "工作"
            link.keyword = "qlc"
            precondition(app.commandCoordinator.isSharedQuicklinkKeyword(link.keyword, excluding: link.id))
            try await capture("quicklink-shared")
            link.keyword = "bad keyword"
            precondition(link.keywordError(app) != nil && !link.canSave(app))
            precondition(press(kVK_Return, .command) && model.activeForm != nil)
            link.keyword = "Web"
            precondition(press(kVK_Return, .command) && model.activeForm == nil)
            guard let item = app.preferences.quicklinks.last else { throw CocoaError(.coderValueNotFound) }
            precondition(item.name == "Search" && item.keyword == "web" && item.iconSymbol == "book")
            precondition(WindowRoomHUD.shared.current?.message == L10n.text("已创建快速链接", table: .commands))
            let edit = QuicklinkForm(item)
            model.activeForm = .quicklink(edit)
            precondition(edit.iconSymbol == "book" && edit.applicationPath == link.applicationPath && edit.tag == "工作")
            try await capture("quicklink-edit")
            guard let editTrigger = tokenButton(in: view) else { preconditionFailure("Missing edit menu") }
            editTrigger.openMenu()
            precondition(picker.activeOverlay?.model.options.map(\.searchKeywords) == Quicklink.supportedPlaceholders)
            picker.dismiss(animated: false)
            edit.iconSymbol = nil
            edit.name = "Updated"
            precondition(press(kVK_Return, .command) && model.activeForm == nil)
            precondition(app.preferences.quicklinks.last?.id == item.id && app.preferences.quicklinks.last?.name == "Updated")
            precondition(app.preferences.quicklinks.last?.iconSymbol == nil)
            precondition(WindowRoomHUD.shared.current?.message == L10n.text("已保存快速链接", table: .commands))
            app.preferences.quicklinks.removeAll()
            model.activeForm = .pluginItem(PluginItemForm(plugin: plugin, list: list, original: nil, direct: false))
            try await capture("plugin-item")
            model.reset()
            precondition(model.activeForm == nil)

            // Host the plugin page directly so the fixture never starts a plugin process.
            let page = try JSONDecoder().decode(PluginPage.self, from: Data(#"{"type":"form"}"#.utf8))
            let session = PluginUISession(command, model: model)
            view = NSHostingView(rootView: PluginFormView(model: model, session: session, page: page)
                .overlayPreferenceValue(LauncherAppMenuAnchorKey.self) { anchor in
                    if let anchor {
                        LauncherAppMenuOverlay(anchor: anchor, isPresented: .constant(false),
                            actions: .standard(app: app, beforeOpen: {}), onWillOpen: {}, onMenuFrameChange: { _ in })
                    }
                })
            panel.contentView = view
            try await capture("plugin-form")
        }
        precondition(dismissed == 4)
        model.activeForm = .quicklink(QuicklinkForm())
        precondition(press(kVK_Escape) && dismissed == 5)

        model.isPresented = true
        model.query = "qlc"
        guard let create = model.results.first(where: { $0.target.identifier == "quicklink-create" }) else {
            throw CocoaError(.coderValueNotFound)
        }
        model.execute(create, action: .open)
        guard case .quicklink(let draft) = model.activeForm, !draft.direct else { throw CocoaError(.coderValueNotFound) }
        draft.name = "Draft"
        draft.template = "https://example.org"
        precondition(press(kVK_Return, .command) && model.activeForm == nil && model.query == "qlc" && dismissed == 5)
        precondition(app.preferences.quicklinks.map(\.name) == ["Draft"])
        precondition(Keychain.systemOperationCount == 0)
    }
}
