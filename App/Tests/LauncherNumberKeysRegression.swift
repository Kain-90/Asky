import AppKit
import Contracts
import DirectActions
import LocalStore
import Search
import SwiftUI
import ToolService

private struct FixtureProvider: SearchProvider {
    let source: SearchSource
    let count: Int
    func search(_ query: String, limit: Int) async -> [SearchResult] {
        (0..<min(count, limit)).map {
            SearchResult(source: source, target: TargetRef(kind: "fixture", identifier: "\(source)-\($0)"),
                         title: "\(query) \(source) \($0)", actions: [], score: 1 - Double($0) / 1_000)
        }
    }
}

/// ⌘1 to ⌘9 in the real launcher and clipboard views, without showing a window or using the system clipboard.
@main @MainActor
private enum LauncherNumberKeysRegression {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            do {
                try checkLayout()
                for name in [NSAppearance.Name.aqua, .darkAqua] {
                    app.appearance = NSAppearance(named: name)
                    try await checkLauncher(name)
                    try await checkClipboard(name)
                }
                precondition(Keychain.systemOperationCount == 0)
                print("PASS: number keys in the launcher and clipboard history, both appearances")
                exit(0)
            } catch {
                fputs("FAIL: \(error)\n", stderr)
                exit(1)
            }
        }
        app.run()
    }

    static func require(_ condition: Bool, _ message: String, line: Int = #line) throws {
        if !condition {
            throw NSError(domain: "LauncherNumberKeysRegression", code: line,
                          userInfo: [NSLocalizedDescriptionKey: "line \(line): \(message)"])
        }
    }

    static func checkLayout() throws {
        typealias Row = RowNumberKeys.Layout.Row
        let rows = (0..<20).map { Row(id: "\($0)") }
        var viewport = RowNumberKeys.Viewport(offset: 0, height: 480, header: 64, footer: 56)
        func ids(_ layout: RowNumberKeys.Layout) -> [String] { RowNumberKeys.visibleIDs(in: layout, viewport: viewport) }
        try require(ids(.init(rows: rows)) == (0..<9).map(String.init), "a plain list numbers its first nine rows")
        // Two headers leave room for seven rows.
        let grouped = [.header] + rows.prefix(2) + [.header] + rows.dropFirst(2)
        try require(ids(.init(top: 0, rows: grouped)) == (0..<7).map(String.init), "headers take space but no number")
        viewport.offset = 27
        try require(ids(.init(rows: rows)).first == "0", "a row that is half visible keeps its number")
        viewport.offset = 29
        try require(ids(.init(rows: rows)).first == "1", "numbering starts again at the first visible row")
        viewport.offset = 408
        try require(ids(.init(rows: rows)) == (10..<19).map(String.init), "numbers follow a scrolled list")
        viewport = .init()
        try require(ids(.init(rows: rows)).isEmpty, "nothing is numbered before the first layout")
    }

    static func flags(_ modifiers: NSEvent.ModifierFlags) -> NSEvent {
        NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0,
                         context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55)!
    }

    static func key(_ code: UInt16, _ modifiers: NSEvent.ModifierFlags = .command, repeated: Bool = false) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0,
                         context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: repeated, keyCode: code)!
    }

    static func wait(_ what: String, line: Int = #line, until condition: () -> Bool) async throws {
        for _ in 0..<100 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        try require(false, "timed out: \(what)", line: line)
    }

    static func scrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }

    /// An offscreen window can still hold a scroll request from an earlier selection, so ask until the list stays put.
    static func scrollList(in view: NSView, _ keys: RowNumberKeys, toEnd: Bool, line: Int = #line) async throws {
        guard let scroll = scrollView(in: view), let document = scroll.documentView else { throw CocoaError(.coderValueNotFound) }
        let clip = scroll.contentView
        var settled = 0
        var trace: [CGFloat] = []
        for _ in 0..<100 where settled < 4 {
            let target = toEnd ? document.frame.height - clip.bounds.height : 0
            if abs(clip.bounds.minY - target) >= 1 {
                clip.scroll(to: NSPoint(x: 0, y: target))
                scroll.reflectScrolledClipView(clip)
            }
            try await Task.sleep(for: .milliseconds(50))
            view.layoutSubtreeIfNeeded()
            trace.append(clip.bounds.minY)
            settled = abs(clip.bounds.minY - target) < 1 ? settled + 1 : 0
        }
        try require(settled == 4 && abs(keys.viewport.offset - clip.bounds.minY) < 1,
                    "the list must report its scroll: \(keys.viewport), clip \(clip.bounds), document \(document.frame), "
                    + "trace \(trace.suffix(8))", line: line)
    }

    static func picture(_ view: NSView, _ name: String) throws -> Data {
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw CocoaError(.fileWriteUnknown) }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try png.write(to: URL(filePath: "build/number-keys-\(name).png"))
        return png
    }

    static func checkLauncher(_ appearance: NSAppearance.Name) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "Asky-number-keys-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try AppModel(root: root)
        let model = LauncherModel(app: app, searchProviders: [
            FixtureProvider(source: .app, count: 3), FixtureProvider(source: .file, count: 30),
        ])
        let existing = Set(NSApp.windows)
        let controller = LauncherController(model: model)
        guard let panel = NSApp.windows.first(where: { $0 is LauncherPanel && !existing.contains($0) }) as? LauncherPanel
        else { throw CocoaError(.coderValueNotFound) }
        let presentation = LauncherPresentationState()
        presentation.isPresented = true
        presentation.hasExpanded = true
        panel.setContentSize(NSSize(width: LauncherLayout.toolbarWidth, height: LauncherLayout.expandedHeight))
        let view = NSHostingView(rootView: LauncherView(model: model, presentation: presentation)
            .background(Color(nsColor: .windowBackgroundColor)))
        panel.contentView = view
        defer { controller.hide(); panel.close() }

        model.inputText = "report"
        try await wait("search") { !model.isSearching && !model.results.isEmpty }
        view.layoutSubtreeIfNeeded()
        let keys = model.rowNumbers
        try await wait("first layout") { keys.viewport.height > 0 }
        try require(keys.viewport.offset == 0 && keys.viewport.height == LauncherLayout.expandedHeight
                    && keys.viewport.header == LauncherLayout.inputHeight, "viewport \(keys.viewport)")
        let drawn = model.listRows.compactMap { row -> String? in
            if case .result(_, let value) = row { value.id } else { nil }
        }
        let rest = try picture(view, "launcher-rest-\(appearance.rawValue)")

        panel.sendEvent(flags(.command))
        try require(keys.numbers.isEmpty, "labels wait for a hold")
        try await wait("labels") { !keys.numbers.isEmpty }
        let shown = keys.numbers.count
        try require((5...9).contains(shown) && (0..<shown).allSatisfy { keys.numbers[drawn[$0]] == $0 + 1 },
                    "labels follow the drawn order: \(keys.numbers)")
        try await Task.sleep(for: .milliseconds(200))
        try require(try picture(view, "launcher-held-\(appearance.rawValue)") != rest, "labels must be drawn")

        // Late rows wait for the key to come up.
        let held = model.results
        let late = SearchResult(source: .app, target: TargetRef(kind: "fixture", identifier: "late"), title: "late", actions: [], score: 2)
        model.batches.insert(SearchBatch(queryID: QueryID(0), provider: .app, results: [late]), at: 0)
        model.publish()
        try require(model.results == held, "rows must not move while the labels are up")
        panel.sendEvent(flags([]))
        try require(keys.numbers.isEmpty && model.results.contains(late), "letting go hides the labels and shows late rows")
        model.batches.removeAll { $0.results == [late] }
        model.publish()
        try require(model.results == held, "fixture rows must return")

        // A quick chord never shows labels, even if ⌘ stays down afterwards.
        panel.sendEvent(flags(.command))
        panel.sendEvent(key(0))
        try await Task.sleep(for: .milliseconds(350))
        try require(keys.numbers.isEmpty, "⌘A must not flash the labels")
        panel.sendEvent(flags([]))

        // Digits work without waiting for the labels.
        panel.sendEvent(flags(.command))
        try require(model.handleActionKey(key(20)), "⌘3 belongs to the list")
        try require(model.results[model.selection].id == drawn[2], "⌘3 opens the third drawn row")
        try require(model.handleActionKey(key(84)) && model.results[model.selection].id == drawn[1], "the keypad works too")
        try require(!model.handleActionKey(key(20, [.command, .shift])) && !model.handleActionKey(key(20, [])),
                    "only ⌘ with a digit is a row number")
        panel.sendEvent(flags([]))

        // Go to the last row the way ↓ does.
        guard case .result(let last, _) = model.listRows.last else { throw CocoaError(.coderValueNotFound) }
        model.selection = last
        try await scrollList(in: view, keys, toEnd: true)
        panel.sendEvent(flags(.command))
        try await wait("labels after scrolling") { !keys.numbers.isEmpty }
        guard let first = keys.numbers.first(where: { $0.value == 1 })?.key, let position = drawn.firstIndex(of: first)
        else { throw CocoaError(.coderValueNotFound) }
        try require(position > 0, "numbering must follow the scrolled rows")
        _ = try picture(view, "launcher-scrolled-\(appearance.rawValue)")
        try require(model.handleActionKey(key(18)) && model.results[model.selection].id == first, "⌘1 opens the first visible row")
        try require(keys.numbers.isEmpty, "opening a row takes the labels away")
        panel.sendEvent(flags([]))

        // The user's own shortcut wins and its number is left out.
        try require(app.preferences.setShortcut(.fileInfo, .init(code: 19, modifiers: 256, label: "⌘ 2")), "⌘2 must be recordable")
        try require(keys.row(for: key(19)) == nil && keys.row(for: key(18)) != nil, "a recorded ⌘2 is not a row number")
        panel.sendEvent(flags(.command))
        try await wait("labels with a recorded key") { !keys.numbers.isEmpty }
        try require(!keys.numbers.values.contains(2) && keys.numbers.values.contains(3), "only the recorded number goes missing")
        panel.sendEvent(flags([]))

        // Menus own the keyboard.
        model.isActionsMenuPresented = true
        try require(keys.row(for: key(18)) == nil, "the More menu keeps its keys")
        model.isActionsMenuPresented = false

        // Opening means Return: an exact trigger enters its command.
        guard let command = LauncherFilter.commands.first(where: { !$0.2.isEmpty && app.isCommandAvailable($0.0) }) else {
            throw CocoaError(.coderValueNotFound)
        }
        model.inputText = command.2
        try await wait("command") { model.results.first?.target == TargetRef(kind: "search-command", identifier: command.0) }
        try await scrollList(in: view, keys, toEnd: false)
        try require(model.handleActionKey(key(18)) && model.hasScope, "⌘1 must run the first result")
        try require(!panel.isVisible && !NSApp.isActive, "the suite must stay offscreen")
    }

    static func checkClipboard(_ appearance: NSAppearance.Name) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "Asky-number-keys-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try AppModel(root: root)
        for index in 0..<20 {
            let text = "Fixture record \(index) with a title long enough to reach the end of its row"
            try app.clipboardStore.insert(ClipboardItem(kind: .text, text: text, byteSize: text.utf8.count, contentHash: "number-\(index)"))
        }
        let controller = ClipboardController(app: app, pasteTargetProvider: { .unavailable })
        let panel = controller.preparePanel()
        try await wait("history") { controller.items.count == 20 }
        guard let view = panel.contentView else { throw CocoaError(.coderValueNotFound) }
        let keys = controller.rowNumbers
        try await wait("first layout") { view.layoutSubtreeIfNeeded(); return keys.viewport.height > 0 }
        let rest = try picture(view, "clipboard-rest-\(appearance.rawValue)")
        keys.observe(flags(.command))
        try await wait("labels") { !keys.numbers.isEmpty }
        try require(keys.numbers == Dictionary(uniqueKeysWithValues: controller.items.prefix(9).enumerated().map { ($1.id, $0 + 1) }),
                    "history numbers its first nine records: \(keys.numbers.count)")
        try await Task.sleep(for: .milliseconds(200))
        try require(try picture(view, "clipboard-held-\(appearance.rawValue)") != rest, "labels must be drawn")

        let held = controller.items
        try app.clipboardStore.insert(ClipboardItem(kind: .text, text: "Newest", byteSize: 6, contentHash: "number-new"))
        controller.refresh()
        try await wait("refresh") { !controller.isLoading }
        try require(controller.items == held, "a new record waits while the labels are up")
        try require(controller.handleActionKey(key(21)) && controller.selectedItem?.id == held[3].id, "⌘4 picks the fourth record")
        try await wait("new record") { controller.items.count == 21 }
        try require(controller.selectedItem?.id == held[3].id, "the picked record stays selected")
        keys.observe(flags([]))
        try require(!panel.isVisible && !NSApp.isActive, "the suite must stay offscreen")
    }
}
