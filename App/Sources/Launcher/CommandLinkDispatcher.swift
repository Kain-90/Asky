import AppKit
import Contracts
import CryptoKit
import DirectActions
import Router
import ScreenshotCore
import ToolService

/// Local grants are deliberately outside SettingsPreferences and configuration backups.
@MainActor @Observable
final class CommandLinkGrants {
    private let defaults: UserDefaults
    private static let key = "AskyCommandLinkGrants.v1"
    private(set) var labels: [String: String] {
        didSet { defaults.set(labels, forKey: Self.key) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        labels = defaults.dictionary(forKey: Self.key) as? [String: String] ?? [:]
    }

    func allow(_ key: String, title: String) { labels[key] = title }
    func revoke(_ key: String) { labels.removeValue(forKey: key) }
}

@MainActor
struct CommandLinkDispatcher {
    let app: AppModel
    let model: LauncherModel
    let launcher: LauncherController
    var runScreenshot: ((ScreenshotCommand) async -> OpenRouteOutcome)?

    /// Resolve a second time after the dialog. Changing a target while it is open
    /// must never apply consent to its replacement.
    struct Command {
        let title: String
        let revision: Data
        private let perform: @MainActor () async -> OpenRouteOutcome

        @discardableResult
        @MainActor func run() async -> OpenRouteOutcome { await perform() }

        init(_ title: String, revision: some Encodable = "", run: @escaping @MainActor () async -> OpenRouteOutcome) {
            self.title = title
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            self.revision = (try? encoder.encode(revision)) ?? Data(UUID().uuidString.utf8)
            self.perform = run
        }

        func key(for url: URL) -> String {
            var digest = SHA256()
            digest.update(data: Data(url.absoluteString.utf8))
            digest.update(data: Data([0]))
            digest.update(data: revision)
            return Data(digest.finalize()).base64EncodedString()
        }
    }

    func open(_ link: AskyCommandLink) async -> OpenRouteOutcome {
        let route = AskyURLRoute.command(link)
        if let block = denial(route) { return block }
        guard model.activeForm == nil, !model.isConfirmingPluginCommand, !model.isConfirmingAction else { return .busy }
        if let block = await permissionDenial(link) { return block }
        do {
            guard let command = try await authorizedCommand(link, grants: app.commandLinkGrants, request: Self.askConsent)
            else { return .cancelled }
            if let block = await permissionDenial(link) { return block }
            if let block = denial(route) { return block }
            guard model.activeForm == nil, !model.isConfirmingPluginCommand, !model.isConfirmingAction else { return .busy }
            return await command.run()
        } catch {
            if let block = denial(route) { return block }
            return model.activeForm != nil || model.isConfirmingPluginCommand ? .busy : .notFound
        }
    }

    enum Failure: Error { case unavailable }

    func authorizedCommand(_ link: AskyCommandLink, grants: CommandLinkGrants,
                           request: @MainActor (String, URL, String?) async -> NSApplication.ModalResponse) async throws -> Command? {
        guard model.activeForm == nil, !model.isConfirmingPluginCommand,
              let url = link.url, let command = await resolve(link) else { throw Failure.unavailable }
        guard !Task.isCancelled else { throw CancellationError() }
        let key = command.key(for: url)
        guard Self.requiresConsent(link), grants.labels[key] == nil else { return command }
        let response = await request(command.title, url, link.query)
        guard response == .alertSecondButtonReturn || response == .alertThirdButtonReturn else { return nil }
        guard model.activeForm == nil, !model.isConfirmingPluginCommand,
              let current = await resolve(link), current.key(for: url) == key else { throw Failure.unavailable }
        guard !Task.isCancelled else { throw CancellationError() }
        if response == .alertThirdButtonReturn {
            let label = String(current.title.prefix { !$0.isNewline })
            grants.allow(key, title: label)
        }
        return current
    }

    static func requiresConsent(_ link: AskyCommandLink) -> Bool {
        link.requiresConsent || (link.kind == .command && ScreenshotCommand(rawValue: link.id) != nil)
    }

    private static func askConsent(title: String, url: URL, query: String?) async -> NSApplication.ModalResponse {
        let alert = AppDialog.make()
        alert.messageText = L10n.text("允许外部链接运行此指令？")
        alert.informativeText = [title, url.absoluteString, query,
                                 L10n.text("始终允许后，任何应用或网页都能使用此链接")]
            .compactMap { $0 }.joined(separator: "\n\n")
        // The shared presenter routes Return to the first button.
        alert.addButton(withTitle: L10n.text("取消")).keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: L10n.text("仅运行一次"))
        alert.addButton(withTitle: L10n.text("始终允许"))
        return await AppDialog.present(alert)
    }

    private struct ApplicationRevision: Encodable, Sendable {
        let path: String
        let resolvedPath: String
        let bundleID: String
        let modificationDate: Date?
    }

    func resolve(_ link: AskyCommandLink) async -> Command? {
        let id = link.id
        let text = link.query ?? ""
        let preferences = app.preferences
        switch link.kind {
        case .command:
            return resolveBuiltIn(id, text: text)
        case .application:
            let provider = model.apps
            let aliases = preferences.aliases.filter { $0.kind == "app" && preferences.isAliasEnabled($0) }.map(\.target)
            let entry = await Task.detached(priority: .userInitiated) { () -> ApplicationRevision? in
                let catalog = provider.applicationCatalog()
                let path = catalog.first { AskyCommandLink.catalogID($0.path) == id }?.path
                    ?? aliases.first { AskyCommandLink.catalogID($0) == id }
                guard let path, path.hasSuffix(".app"), let bundle = Bundle(path: path),
                      let bundleID = bundle.bundleIdentifier, let executable = bundle.executableURL else { return nil }
                return ApplicationRevision(path: path, resolvedPath: executable.resolvingSymlinksInPath().path,
                    bundleID: bundleID, modificationDate: try? executable.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
            }.value
            guard let entry, !app.preferences.isApplicationHidden(path: entry.path) else { return nil }
            let path = entry.path
            let result = SearchResult(source: .app, target: TargetRef(kind: "app", identifier: path),
                                      title: (path as NSString).lastPathComponent, actions: [.open], score: 100)
            return Command(result.title + "\n" + path, revision: entry) {
                return await model.launchApplication(result)
            }
        case .fileSearch:
            // Only locate an exact hit in the configured search provider. Never open a supplied path.
            guard app.isSearchCommandEnabled("files"), !text.isEmpty, !text.contains("/"),
                  let hit = await model.files.search(text, limit: LauncherFilter.categoryLimit).first(where: {
                      AskyCommandLink.catalogID($0.target.identifier) == id
                  }) else { return nil }
            return Command(hit.title, revision: hit.target.identifier) {
                launcher.showLauncherFilter(.files, query: text)
                model.searchTask?.cancel()
                model.coordinator.cancel()
                model.isSearching = false
                model.remainingSearchProviders = 0
                model.batches = []
                model.direct = [hit]
                model.selection = 0
                model.publish()
                return shown(launcher.isVisible && model.filter == .files)
            }
        case .quicklinkSelection:
            guard let uuid = UUID(uuidString: id),
                  let item = preferences.quicklinks.first(where: { $0.id == uuid }),
                  item.supportsQuery || text.isEmpty else { return nil }
            return Command(item.name, revision: item) {
                launcher.showCommand(query: "")
                model.enterQuicklink(item, text: text)
                return shown(launcher.isVisible && model.quicklinkScope?.id == item.id)
            }
        case .quicklink:
            guard let uuid = UUID(uuidString: id),
                  let item = preferences.quicklinks.first(where: { $0.id == uuid }),
                  item.supportsQuery || text.isEmpty,
                  item.canOpenFromCommandLink
            else { return nil }
            return Command(item.name + "\n" + item.template, revision: item) {
                launcher.showCommand(query: "")
                if item.supportsQuery && text.isEmpty { model.enterQuicklink(item, text: "") }
                else { return await model.openQuicklinkFromRoute(item, query: text) }
                return shown(launcher.isVisible && model.quicklinkScope?.id == item.id)
            }
        case .plugin:
            guard app.preferences.pluginsEnabled,
                  let entry = await app.tools.plugins.launcherCommands().first(where: { $0.id == id }),
                  [.view,.menuBar].contains(entry.command.mode) || entry.command.queryArgument != nil || text.isEmpty,
                  let plugin = await app.tools.plugins.installed().first(where: { $0.id == entry.pluginID && $0.enabled })
            else { return nil }
            return Command(entry.pluginName + " › " + entry.command.title, revision: plugin) {
                if entry.command.mode == .noView { return await model.runHeadlessPlugin(entry) }
                launcher.showCommand(query: "")
                model.enterPlugin(entry, text: text)
                if entry.command.mode == .action && (entry.command.queryArgument == nil || !text.isEmpty) {
                    return await withCheckedContinuation { continuation in
                        model.runPlugin(entry) { continuation.resume(returning: $0) }
                    }
                }
                return shown(launcher.isVisible && model.pluginScope == entry)
            }
        }
    }

    private func resolveBuiltIn(_ id: String, text: String) -> Command? {
        switch id {
        case AppModel.quicklinkCreate.0:
            guard app.isSearchCommandEnabled(id), text.isEmpty else { return nil }
            return Command(L10n.text(AppModel.quicklinkCreate.1)) {
                launcher.showCommand(query: "")
                model.activeForm = .quicklink(QuicklinkForm(direct: false))
                return shown(launcher.isVisible && model.activeForm != nil)
            }
        case "quit-asky":
            guard text.isEmpty else { return nil }
            return Command(QuitAskyCommand.result.title) {
                launcher.showSearch(query: "asky")
                return shown(launcher.isVisible)
            }
        default: break
        }
        if let entry = AppModel.searchCommands.first(where: { $0.0 == id }) {
            guard app.isSearchCommandEnabled(id) else { return nil }
            let title = L10n.text(entry.1)
            if id == "clipboard" {
                return Command(title) {
                    launcher.showClipboard(query: text.isEmpty ? nil : text, scope: .all, openedDirectly: true)
                    return shown(launcher.isVisible && launcher.isClipboardActive)
                }
            }
            if let filter = LauncherFilter(commandID: id) {
                return Command(title) {
                    launcher.showLauncherFilter(filter, query: text)
                    return shown(launcher.isVisible && model.filter == filter)
                }
            }
            if let screenshotCommand = ScreenshotCommand(rawValue: id) {
                guard text.isEmpty else { return nil }
                return Command(title) {
                    if let runScreenshot { return await runScreenshot(screenshotCommand) }
                    model.onExecuteScreenshot?(screenshotCommand, false)
                    return .pending
                }
            }
            guard id == "link" else { return nil }
            return scopedCommand(id, title, text)
        }
        guard let preset = KeywordCommand.builtIn.first(where: { $0.keyword == id }),
              !app.preferences.disabledBuiltInCommands.contains(id) else { return nil }
        return scopedCommand(id, L10n.text(preset.name), text)
    }

    private func scopedCommand(_ id: String, _ title: String, _ text: String) -> Command? {
        return Command(title) {
            launcher.showCommand(query: "")
            model.enterScopedCommand(id, query: text)
            let active = id == "link" ? model.isLinkScope : model.inputState.command != nil
            return shown(launcher.isVisible && active)
        }
    }
}
