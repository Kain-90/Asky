import SwiftUI
import Theme
import ToolService

struct WebSearchExtensionDescriptor: SettingsExtensionDescriptor {
    let id = SettingsExtensionID.builtIn
    let titleKey = "内置网页搜索"
    let subtitleKey = "用内置指令打开网站或在站内搜索"
    var iconAsset: String { id.sidebarTab.iconAsset }

    func searchItems(app: AppModel, hubBreadcrumb: String) -> [SettingsSearchItem] {
        [SettingsSearchItem(id: "browser-open", title: L10n.text("搜索打开方式", table: .plugins),
                            breadcrumb: title, iconAsset: iconAsset,
                            keywords: [L10n.text("系统默认浏览器", table: .plugins), "默认浏览器", "default browser", "open with"],
                            destination: .extensionModule(id, highlightID: "browser-open"))]
    }
}

struct WebSearchSettingsView: View {
    @Bindable var app: AppModel
    @State private var query = ""
    @FocusState private var focusedCommand: String?

    var body: some View {
        let entries = CommandsAndAliasesSettingsView.filteredWebCommands(app: app, query: query)
        SettingsPageScaffold(tab: .builtIn,
            search: .init(query: $query, prompt: L10n.text("搜索指令或名称"), identifier: "command-search")) {
            SettingsForm {
                if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Section {
                        LabeledContent(L10n.text("搜索打开方式", table: .plugins)) {
                            BrowserOpenChoice(app: app)
                        }
                        .settingsHighlightTarget("browser-open", router: app.settingsRouter)
                    }
                }
                SettingsSection(L10n.text("指令与快捷键")) {
                    if entries.isEmpty {
                        Text(L10n.text("未找到匹配的指令", table: .commands)).foregroundStyle(ThemeColor.kTextSubtle)
                    }
                    ForEach(entries) { command in
                        LauncherSearchCommandRow(app: app, commandID: command.keyword, titleKey: command.name,
                                                 builtIn: true, focus: $focusedCommand)
                            .settingsHighlightID("command-" + command.keyword)
                    }
                }
            }
            .lazyCommandSections(router: app.settingsRouter, lazyRows: true)
            .onChange(of: app.settingsRouter.highlightNonce) { _, _ in query = "" }
        }
    }
}

/// Reuse the last menu while refreshing registrations after activation. The
/// shared launcher worker rasterizes cold artwork off the main actor.
@MainActor
private struct BrowserOpenCatalog {
    private(set) static var cached = Self()
    private var loadedAt: ContinuousClock.Instant?
    private(set) var browsers: [WebSearchBrowser] = []
    private(set) var icons: [String: NSImage] = [:]

    static func load(force: Bool) async -> Self? {
        if !force, let loadedAt = cached.loadedAt, loadedAt.duration(to: .now) < .seconds(30) {
            return nil
        }
        let installed = await WebSearchBrowser.installed()
        var icons: [String: NSImage] = [:]
        for browser in installed {
            guard !Task.isCancelled else { return nil }
            let request = LauncherArtworkRequest.file(path: browser.url.path)
            icons[browser.bundleID] = await ToolService.loadLauncherPresentation(for: request)?.icon
        }
        guard !Task.isCancelled else { return nil }
        cached = Self(loadedAt: .now, browsers: installed, icons: icons)
        return cached
    }
}

private struct BrowserOpenChoice: View {
    @Bindable var app: AppModel
    @State private var catalog = BrowserOpenCatalog.cached
    @State private var refresh = 0

    var body: some View {
        // SettingsChoice displays the first option if a saved application has disappeared.
        SettingsChoice(selection: $app.webSearchBrowserID,
                       options: [("", L10n.text("系统默认浏览器", table: .plugins))] + catalog.browsers.map { ($0.bundleID, $0.name) },
                       images: catalog.icons)
            .accessibilityIdentifier("browser-open-choice")
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                refresh += 1
            }
            .task(id: refresh) {
                if let updated = await BrowserOpenCatalog.load(force: refresh > 0) {
                    catalog = updated
                }
            }
    }
}
