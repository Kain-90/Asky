import SwiftUI

/// Only editors and plugin configuration push a page. A sidebar destination is always the root.
struct SettingsFeatureStack: View {
    @Bindable var app: AppModel
    let tab: SettingsTab

    var body: some View {
        @Bindable var router = app.settingsRouter
        SettingsSubpageStack(path: router.selectedTab == tab ? $router.extensionPath : .constant([])) {
            switch tab {
            case .search: SearchExtensionSettingsView(app: app)
            case .clipboard: ClipboardExtensionSettingsView(app: app)
            case .screenshot: ScreenshotSettingsView(app: app)
            case .commands, .apps, .quicklinks:
                CommandsAndAliasesSettingsView(app: app, selectedTab: tab.commandsTab)
            case .calculator: CalculatorSettingsView(app: app)
            case .builtIn: WebSearchSettingsView(app: app)
            case .extensions:
                if let id = router.selectedPlugin?.id,
                   let plugin = app.uiPlugins.first(where: { $0.id == id }) {
                    PluginSettingsPage(app: app, plugin: plugin).id(id)
                } else {
                    PluginExtensionSettingsView(app: app)
                }
            case .shortcuts: ShortcutsSettingsView(app: app)
            default: EmptyView()
            }
        } detail: { route in
            SettingsExtensionRegistry.detailView(for: route, app: app) {
                guard router.selectedTab == tab, router.extensionPath.last == route else { return }
                router.extensionPath.removeLast()
            }
        }
    }
}
