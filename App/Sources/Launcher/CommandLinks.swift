import Contracts
import CryptoKit
import DirectActions
import Router
import SwiftUI
import ToolService

extension Quicklink {
    /// Do not let two saved links call each other indefinitely.
    var canOpenFromCommandLink: Bool {
        !template.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("asky:")
    }
}

extension AskyURLSettingsTab {
    var settingsTab: SettingsTab {
        switch self {
        case .general: .general
        case .search: .search
        case .commands: .commands
        case .apps: .apps
        case .builtIn: .builtIn
        case .quicklinks: .quicklinks
        case .calculator: .calculator
        case .clipboard: .clipboard
        case .extensions: .extensions
        case .shortcuts: .shortcuts
        case .permissions: .permissions
        case .screenshot: .screenshot
        case .about: .about
        }
    }
}

/// TargetRef is shared with tools. Keep the Launcher vocabulary closed and exhaustive here.
private enum LauncherLinkTarget: String {
    case app, file, quicklink, clipboard
    case url, calc, unit, tz, fx
    case alias = "launcher-alias"
    case search = "search-command"
    case quit = "asky-command"
    case keyword = "keyword-match"
    case quicklinkKeyword = "quicklink-keyword-match"
    case quicklinkExpanded = "quicklink-expanded"
    case fileSearch = "file-search"
    case plugin = "plugin-command"
    case pluginPage = "plugin-page"
    case pluginRun = "plugin-run"
    case pluginResult = "plugin-result"
    case calculatorHistory = "calculator-history"

    static func classify(_ result: SearchResult) -> Self? {
        switch result.source {
        case .app, .file, .link, .clipboard, .keyword, .calculator, .conversion, .currency, .timeZone:
            return Self(rawValue: result.target.kind)
        }
    }
}

extension AskyCommandLink {
    /// Never accept a caller-supplied filesystem path or CLI option as an executable target.
    static func catalogID(_ value: String) -> String {
        Data(SHA256.hash(data: Data(value.utf8))).base64EncodedString()
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "+", with: "-")
    }
}

extension LauncherModel {
    func commandLinkURL(for result: SearchResult) -> URL? {
        commandLink(for: result)?.url
    }

    func commandLink(for result: SearchResult) -> AskyCommandLink? {
        let id = result.target.identifier
        guard let target = LauncherLinkTarget.classify(result) else { return nil }
        switch target {
        case .app, .alias:
            return .init(.application, AskyCommandLink.catalogID(id))
        case .file:
            // Folder browsing and explicit paths can reach files outside the configured index.
            // Re-enter the path search after consent. Never open or run the file automatically.
            let typed = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
            if folderScope != nil || typed.hasPrefix("/") || typed.hasPrefix("~/") || typed == "~" {
                return .init(.command, "files", query: id)
            }
            return .init(.fileSearch, AskyCommandLink.catalogID(id), query: (id as NSString).lastPathComponent)
        case .keyword, .url:
            if let preset = builtInCommandIDs[result.id] {
                let query = target == .keyword ? pendingCommandArgument : commandInput?.text ?? inputText
                return .init(.command, preset, query: query)
            }
            guard LauncherWebURL.parse(id) != nil else { return nil }
            return .init(.command, "link", query: isLinkScope ? inputText : id)
        case .quicklink, .quicklinkKeyword, .quicklinkExpanded:
            guard let item = quicklink(for: result) else { return nil }
            let argument = quicklinkScope?.id == item.id ? quicklinkText : pendingCommandArgument
            return .init(item.canOpenFromCommandLink ? .quicklink : .quicklinkSelection, id,
                         query: item.supportsQuery ? argument : nil)
        case .search: return .init(.command, id)
        case .fileSearch: return .init(.command, "files", query: id)
        case .plugin: return .init(.plugin, id)
        case .pluginPage, .pluginRun, .pluginResult: return pluginScopeLink
        case .quit: return .init(.command, "quit-asky")
        case .clipboard, .calc, .unit, .tz, .fx, .calculatorHistory:
            // Never serialize private content or transient answers.
            return nil
        }
    }

    var pluginScopeLink: AskyCommandLink? {
        guard let scope = pluginScope else { return nil }
        let acceptsText = [.view, .menuBar].contains(scope.command.mode) || scope.command.queryArgument != nil
        return .init(.plugin, scope.id, query: acceptsText ? pluginText : nil)
    }

    func copyCommandLink(_ url: URL) {
        #if DEBUG
        if let onCopyCommandLink { onCopyCommandLink(url); return }
        #endif
        let copied = ToolService.copyPluginText(url.absoluteString)
        if copied { onHide() }
        showToast(copied ? L10n.text("已复制链接") : L10n.text("复制失败", table: .plugins),
                  kind: copied ? .success : .error)
    }
}

extension View {
    func commandLinkMenu(_ app: AppModel, _ kind: AskyCommandLink.Kind, _ id: String) -> some View {
        commandLinkMenu(app, url: AskyCommandLink(kind, id).url)
    }

    @ViewBuilder
    func commandLinkMenu(_ app: AppModel, url: URL?) -> some View {
        if let url {
            contextMenu {
                Button(L10n.text("复制深层链接")) { app.copyCommandLink(url) }
            }
        } else {
            self
        }
    }
}

extension AppModel {
    func copyCommandLink(_ url: URL) {
        copySettingsLink(url.absoluteString)
    }

    func copySettingsLink(_ text: String) {
        if ToolService.copyPluginText(text) {
            settingsToast.showSuccess(L10n.text("已复制链接"))
        } else {
            settingsToast.showError(L10n.text("复制失败", table: .plugins))
        }
    }
}
