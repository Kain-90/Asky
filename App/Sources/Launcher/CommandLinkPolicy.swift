import AppKit
import Contracts
import DirectActions
import Router
import ScreenshotCore
import ToolService

extension CommandLinkDispatcher {
    func denial(_ route: AskyURLRoute) -> OpenRouteOutcome? {
        if Task.isCancelled { return .cancelled }
        let prefs = app.preferences
        if let feature = route.feature, !prefs[keyPath: feature.enabledKey] {
            return .featureDisabled(feature)
        }
        if let denied = ToolAccess.denial(for: route.targetSource, feature: route.feature) { return denied }
        guard let link = route.commandLink else { return nil }
        let id = link.id
        func disabled(_ tab: String) -> OpenRouteOutcome { .commandDisabled(id, settingsTab: tab) }
        switch link.kind {
        case .command:
            if prefs.disabledBuiltInCommands.contains(id), KeywordCommand.builtIn.contains(where: { $0.keyword == id }) {
                return disabled("builtIn")
            }
            if !app.isSearchCommandEnabled(id) {
                let tabs = ["clipboard": "clipboard", "quickLinks": "quicklinks", "quicklink-create": "quicklinks"]
                return disabled(route.feature?.settingsTab ?? tabs[id] ?? "commands")
            }
        case .fileSearch:
            if !app.isSearchCommandEnabled("files") { return disabled("search") }
        case .application, .quicklink, .quicklinkSelection, .plugin: break
        }
        return nil
    }

    func permissionDenial(_ link: AskyCommandLink) async -> OpenRouteOutcome? {
        guard link.kind == .command, ScreenshotCommand(rawValue: link.id) != nil else { return nil }
        let permission = SystemPermission.screenRecording
        return await SystemPermissions.state(permission) == .authorized ? nil : .permissionDenied(permission.rawValue)
    }

    func shown(_ visible: Bool) -> OpenRouteOutcome {
        visible ? .opened : .failed(CoreLocalization.text("无法打开目标界面"))
    }
}
