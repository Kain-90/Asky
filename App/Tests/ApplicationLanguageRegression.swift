import AppKit
import SwiftUI
import ToolService
import Contracts
import Search
import DirectActions
import LocalStore
import Security

@main @MainActor
enum ApplicationLanguageRegression {
    private static func snapshot(_ window: NSWindow, name: String) throws {
        guard let view = window.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            fatalError("missing native snapshot")
        }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to: URL(filePath: "build/\(name).png"))
    }

    private static let textOnly = CommandLine.arguments.contains("--text-only")

    private static func checkOtherInterfaces(english: Bool, app: AppModel) async throws {
        let language = english ? "en" : "zh-Hans"
        let missing = await app.tools.submit(ActionRequest(tool: "missing 工具", arguments: [:], origin: .launcher, intent: .explicitRequest))
        precondition(missing.error?.code == .unknownTool)
        precondition(missing.error?.message == (english ? "Unknown tool: missing 工具" : "未知工具：missing 工具"))
        precondition(Keychain.KeychainError.status(errSecUserCanceled).localizedDescription.hasPrefix(english ? "Keychain authorization was cancelled" : "钥匙串授权已取消"))
        do {
            _ = try PluginManifest.resource("../中文.md", at: app.store.root)
            fatalError("invalid plugin path was accepted")
        } catch let error as ToolError {
            precondition(error.code == .invalidArguments && error.message.contains("../中文.md"))
            precondition(error.message.hasPrefix(english ? "The plugin file is missing" : "插件文件不存在"))
        }
        let requests: [(String, String, [String], String?)] = [
            ("plugin_create", "Notes", ["标题：Review", "地点：Room 3"], nil),
            ("plugin_delete", "Review", [], nil),
        ]
        for (tool, target, changes, note) in requests {
            let request = ConfirmationRequest(requestID: UUID().uuidString, tool: tool, target: target, changes: changes,
                note: note, argumentsDigest: "test", origin: .launcher)
            let body = ConfirmationCenter.message(for: request, remaining: 2)
            if english { precondition(!body.contains { $0.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) } }, body) }
        }
        let preserved = ConfirmationRequest(requestID: "preserve", tool: "plugin_create", target: "「中文标题」",
            changes: ["标题：中文内容：A → B"], argumentsDigest: "test", origin: .launcher)
        let body = ConfirmationCenter.message(for: preserved, remaining: 0)
        precondition(body.contains("中文标题") && body.contains("中文内容：A → B"))
        guard !textOnly else { return }
        AppDialogPresenter.installIfNeeded()
        let owner = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480), styleMask: [.titled], backing: .buffered, defer: false)
        owner.isReleasedWhenClosed = false
        owner.center()
        owner.makeKeyAndOrderFront(nil)
        let center = ConfirmationCenter()
        let task = Task { await center.present(preserved) }
        var overlay: AppDialogOverlay?
        for _ in 0..<40 {
            if let found = AppDialogPresenter.shared.activeOverlay(in: owner),
               found.button(at: 0) != nil, found.button(at: 1) != nil {
                overlay = found
                break
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        guard overlay != nil else {
            fatalError("missing confirmation dialog overlay")
        }
        try await Task.sleep(for: .milliseconds(400))
        try snapshot(owner, name: "confirmation-\(language)")
        center.rejectAll()
        _ = await task.value
        owner.close()
        print("PASS: runtime errors, all built-in confirmation bodies, user content preservation and confirmation native snapshot")
    }

    static func main() {
        let application = NSApplication.shared
        application.setActivationPolicy(textOnly ? .prohibited : .accessory)
        Task { @MainActor in
            do {
                let english = Bundle.main.preferredLocalizations.first == "en"
                let legacy = Data(#"{"appearance":"dark","hotKeyLabel":"custom shortcut"}"#.utf8)
                let migrated = try JSONDecoder().decode(SettingsPreferences.self, from: legacy)
                guard migrated.language == .system, migrated.appearance == "dark",
                      migrated.hotKeyLabel == "custom shortcut" else { fatalError("legacy preferences lost") }
                let unknown = try JSONDecoder().decode(SettingsPreferences.self, from: Data(#"{"language":"unknown","appearance":"light"}"#.utf8))
                guard unknown.language == .system, unknown.appearance == "light" else { fatalError("unsupported language didn't fall back") }
                let root = FileManager.default.temporaryDirectory.appending(path: "Asky-language-\(UUID())")
                defer { try? FileManager.default.removeItem(at: root) }
                let model = try AppModel(root: root)
                let coreAtLaunch = CoreLocalization.text("未知工具：%@")
                precondition(coreAtLaunch == (english ? "Unknown tool: %@" : "未知工具：%@"))
                model.preferences.language = .english
                let restored = try AppModel(root: root)
                guard restored.preferences.language == .english, model.launchLanguage == .system else {
                    fatalError("language didn't persist or changed the running language")
                }
                model.preferences.language = .system
                guard let identifier = Bundle.main.bundleIdentifier,
                      UserDefaults.standard.persistentDomain(forName: identifier)?["AppleLanguages"] == nil else {
                    fatalError("Follow System retained an app-specific override")
                }
                guard SettingsPage.general.title == (english ? "General" : "通用"),
                      NSLocalizedString("应用语言", comment: "") == (english ? "App language" : "应用语言"),
                      NSLocalizedString("退出 Asky", comment: "") == (english ? "Quit Asky" : "退出 Asky") else {
                    fatalError("native bundle localization mismatch")
                }
                precondition(CoreLocalization.text("未知工具：%@") == coreAtLaunch)
                try await checkOtherInterfaces(english: english, app: model)
                let appLanguage = english ? "App language" : "应用语言"
                precondition(SettingsSearchIndex.search(appLanguage, app: model).contains {
                    $0.title == appLanguage && $0.destination == .tab(.general, highlightID: "general-language")
                })
                model.preferences.disabledBuiltInCommands = []
                let launcher = LauncherModel(app: model, searchProviders: [])
                for (trigger, expected) in [("file", "Search Files"), ("link", "Open link")] {
                    launcher.query = trigger
                    try await Task.sleep(for: .milliseconds(200))
                    guard let row = launcher.results.first, let action = launcher.primaryLauncherAction,
                          row.target.kind == "search-command",
                          row.title == (english ? expected : AppModel.searchCommands.first { $0.2 == trigger }!.1),
                          NSLocalizedString(action.title, tableName: "Launcher", comment: "") == row.title else {
                        fatalError("search entry/action localization mismatch: \(trigger)")
                    }
                }
                for command in KeywordCommand.builtIn {
                    let name = NSLocalizedString(command.name, comment: "")
                    launcher.query = command.keyword
                    try await Task.sleep(for: .milliseconds(200))
                    guard launcher.results.contains(where: { $0.target.kind == "keyword-match" && $0.title == name }),
                          !english || !name.contains(where: { $0.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) } }) else {
                        fatalError("website suggestion localization mismatch: \(command.keyword)")
                    }
                    launcher.query = command.keyword + " 原样 query"
                    let title = english ? "\(name): 原样 query" : "\(name)：原样 query"
                    guard launcher.results.first?.title == title else { fatalError("website result localization mismatch") }
                }
                if textOnly {
                    print("PASS: settings, errors, confirmation text and launcher search (\(Bundle.main.preferredLocalizations))")
                    application.terminate(nil)
                    return
                }
                let controller = LauncherController(model: launcher)
                controller.show()
                guard let panel = NSApp.windows.first(where: { $0 is LauncherPanel && $0.isVisible }) as? LauncherPanel else {
                    fatalError("missing launcher language panel")
                }
                panel.onBlur = {}
                try await Task.sleep(for: .milliseconds(200))
                guard let view = panel.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                    fatalError("missing launcher snapshot")
                }
                view.cacheDisplay(in: view.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])!.write(to: URL(filePath: "build/launcher-language-\(english ? "en" : "zh-Hans").png"))
                controller.hide()
                print("PASS: all search entry actions, website suggestions and query results, launcher snapshot")
                EditMenu.install()
                guard NSApp.mainMenu?.items.last?.submenu?.title == (english ? "Edit" : "编辑") else {
                    fatalError("AppKit edit menu didn't localize")
                }
                let window = SettingsWindow.make(app: model)
                window.center()
                window.makeKeyAndOrderFront(nil)
                try await Task.sleep(for: .milliseconds(800))
                for page in SettingsPage.allCases {
                    model.settingsTab = page.rawValue
                    try await Task.sleep(for: .milliseconds(100))
                    let suffix = english ? "Asky Settings" : "Asky 设置"
                    guard window.title == "\(page.title) — \(suffix)" else { fatalError("window title didn't localize") }
                    try snapshot(window, name: "settings-\(page.rawValue)-\(english ? "en" : "zh-Hans")")
                }
                model.settingsTab = SettingsPage.general.rawValue
                try await Task.sleep(for: .milliseconds(300))
                guard let view = window.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                    fatalError("missing native window snapshot")
                }
                view.cacheDisplay(in: view.bounds, to: bitmap)
                let png = try bitmap.representation(using: .png, properties: [:]).unwrap()
                try png.write(to: URL(filePath: "build/application-language-\(english ? "en" : "zh-Hans").png"))
                print("PASS: legacy migration, language persistence, system reset, native localization, all settings titles, native snapshot (\(Bundle.main.preferredLocalizations))")
                window.close()
                application.terminate(nil)
            } catch { fatalError("language regression: \(error)") }
        }
        application.run()
    }
}

private extension Optional {
    func unwrap() throws -> Wrapped {
        guard let value = self else { throw CocoaError(.fileWriteUnknown) }
        return value
    }
}
