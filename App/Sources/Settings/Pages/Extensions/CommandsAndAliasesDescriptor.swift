import Contracts
import DirectActions
import Foundation
import Router

struct CommandsAndAliasesExtensionDescriptor: SettingsExtensionDescriptor {
    let id = SettingsExtensionID.commands
    let titleKey = "搜索指令"
    let subtitleKey = "搜索指令、内置网站指令与应用别名"
    var iconAsset: String { SettingsTab.commands.iconAsset }

    func legacyTabID(router: SettingsRouter) -> String {
        router.commandsTab == .app ? SettingsPage.aliases.rawValue : SettingsPage.keywords.rawValue
    }

    private func searchCommandPresentation(_ id: String, app: AppModel) -> (breadcrumb: String, iconAsset: String) {
        let launcherCrumb = SettingsSidebarGroup.launcher.title
        let featureCrumb = SettingsSidebarGroup.features.title
        switch id {
        case "clipboard":
            return ("\(featureCrumb) › \(SettingsTab.clipboard.title)", SettingsTab.clipboard.iconAsset)
        case "files":
            return ("\(featureCrumb) › \(SettingsTab.search.title)", SettingsTab.search.iconAsset)
        case "calculator", "conversion", "currency", "calculatorHistory":
            return ("\(featureCrumb) › \(SettingsTab.calculator.title)", SettingsTab.calculator.iconAsset)
        case "screenshotArea", "screenshotFullScreen", "screenshotScroll", "screenshotOCR", "screenshotPin":
            return ("\(featureCrumb) › \(SettingsTab.screenshot.title)", SettingsTab.screenshot.iconAsset)
        case "applications":
            return ("\(launcherCrumb) › \(CommandsAndAliasesTab.app.title)", SettingsTab.apps.iconAsset)
        case _ where AppModel.quicklinkCommandIDs.contains(id):
            return ("\(launcherCrumb) › \(CommandsAndAliasesTab.quicklinks.title)", SettingsTab.quicklinks.iconAsset)
        default:
            return ("\(launcherCrumb) › \(CommandsAndAliasesTab.search.title)", iconAsset)
        }
    }

    func searchItems(app: AppModel, hubBreadcrumb: String) -> [SettingsSearchItem] {
        let crumb = SettingsSidebarGroup.launcher.title
        let featureCrumb = SettingsSidebarGroup.features.title
        var items: [SettingsSearchItem] = []
        for item in app.availableSearchCommands {
            let keyword = app.commandKeyword(item.0)
            let presentation = searchCommandPresentation(item.0, app: app)
            var keywords = [item.0, item.1, item.2, keyword]
            keywords += AppModel.commandAliases(for: item.0)
            if item.0 == "calculatorHistory" { keywords += LauncherModel.legacyHistoryTitles }
            if let panel = (PanelCommand.searches + PanelCommand.standalone).first(where: { $0.id == item.0 }) {
                keywords += [panel.localizedTitle, "快捷键", "hotkey", "shortcut"]
                if let shortcut = panel.hotKey(in: app.preferences) { keywords.append(shortcut.label) }
            }
            items.append(SettingsSearchItem(
                id: "cmd-search-\(item.0)",
                title: L10n.text(item.1),
                breadcrumb: presentation.breadcrumb,
                iconAsset: presentation.iconAsset,
                keywords: keywords,
                destination: app.searchCommandDestination(item.0)
            ))
        }
        for cmd in KeywordCommand.builtIn {
            let keyword = app.commandKeyword(cmd.keyword)
            items.append(SettingsSearchItem(
                id: "cmd-builtin-\(cmd.keyword)",
                title: L10n.text(cmd.name),
                breadcrumb: "\(featureCrumb) › \(SettingsTab.builtIn.title)",
                iconAsset: SettingsTab.builtIn.iconAsset,
                keywords: [cmd.keyword, cmd.name, keyword, "快捷键", "hotkey", "shortcut", app.preferences.searchCommandHotKeys?[cmd.keyword]?.label ?? ""],
                destination: .commands(tab: .builtIn, editCommandID: cmd.keyword)
            ))
        }
        items.append(SettingsSearchItem(
            id: "cmd-quicklinks",
            title: L10n.text("快速链接"),
            breadcrumb: "\(crumb) › \(CommandsAndAliasesTab.quicklinks.title)",
            iconAsset: SettingsTab.quicklinks.iconAsset,
            keywords: ["quicklink", "quicklinks", "url", "deeplink", "链接", "路径", "模板", "{query}", "{clipboard}", "{date}"],
            destination: .commands(tab: .quicklinks)
        ))
        for quicklink in app.preferences.quicklinks {
            items.append(SettingsSearchItem(
                id: "quicklink-\(quicklink.id.uuidString)",
                title: quicklink.normalizedKeyword.map { "\(quicklink.name) (\($0))" } ?? quicklink.name,
                breadcrumb: "\(crumb) › \(CommandsAndAliasesTab.quicklinks.title)",
                iconAsset: SettingsTab.quicklinks.iconAsset,
                keywords: [quicklink.name, quicklink.normalizedKeyword ?? "", app.preferences.quicklinkHotKeys?[quicklink.id.uuidString]?.label ?? "", quicklink.template, "quicklink", "快速链接"].filter { !$0.isEmpty },
                destination: .commands(tab: .quicklinks, editQuicklinkID: quicklink.id)
            ))
        }
        for alias in app.preferences.aliases {
            let display = AliasDraft.displayName(alias.target)
            items.append(SettingsSearchItem(
                id: "alias-\(alias.id.uuidString)",
                title: alias.alias.isEmpty ? display : "\(display) (\(alias.alias))",
                breadcrumb: "\(crumb) › \(CommandsAndAliasesTab.app.title)",
                iconAsset: SettingsTab.apps.iconAsset,
                keywords: [display, alias.alias, alias.kind, app.preferences.applicationHotKey(forPath: alias.target)?.label ?? ""],
                destination: .commands(tab: .app, highlightID: "alias-" + alias.id.uuidString)
            ))
        }
        return items
    }

}
