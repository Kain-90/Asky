import AppKit
import os
import Contracts
import LocalStore
import Search
import ScreenshotCore
import ToolService
import Adapters
import DirectActions
import Router

@MainActor @Observable
final class AppModel {
    weak static var active: AppModel?

    let commandLinkGrants = CommandLinkGrants()
    let store: LocalStore
    let colorHistory: ColorHistory
    let tools: ToolService
    // Share decoded images (including missing artwork) across settings and launcher rows.
    // Local reinstallations can change the commit without bumping the manifest version.
    private struct PluginLogo {
        let version, commit, path: String
        let image: NSImage?
    }
    private var pluginLogos: [String: PluginLogo] = [:]

    func pluginLogo(_ id: String) -> NSImage? { pluginLogos[id]?.image }

    private func reloadPluginLogos() async {
        var current: [String: PluginLogo] = [:]
        for plugin in await tools.plugins.installed() {
            guard let path = plugin.manifest.icon else { continue }
            let version = plugin.manifest.version
            if let cached = pluginLogos[plugin.id], cached.version == version,
               cached.commit == plugin.commit, cached.path == path {
                current[plugin.id] = cached
            } else {
                let data = await tools.plugins.iconData(for: plugin.id)
                let image = data.flatMap { NSImage(data: $0) }
                current[plugin.id] = PluginLogo(version: version, commit: plugin.commit, path: path,
                                                image: image?.isValid == true ? image : nil)
            }
        }
        pluginLogos = current
    }

    @ObservationIgnored var onLauncherFeaturesChange: (() -> Void)?
    // Tool authorization runs off the main actor. Keep the snapshot in sync with live switches.
    private let disabledModules: OSAllocatedUnfairLock<Set<AskyFeature>>
    private(set) var uiPlugins: [InstalledPlugin] {
        didSet {
            guard oldValue != uiPlugins else { return }
            let removed = Set(oldValue.map(\.id)).subtracting(uiPlugins.map(\.id))
            let live = Set(uiPlugins.flatMap { plugin in
                (plugin.manifest.commands ?? []).map { plugin.id + "/" + $0.name }
            })
            let updated = preferences.pluginHotKeys.filter { entry in
                let parts = entry.key.split(separator: "/", maxSplits: 1)
                guard let id = parts.first, !removed.contains(String(id)) else { return false }
                return parts.last?.contains(".") != true || live.contains(entry.key)
            }
            if updated != preferences.pluginHotKeys { preferences.pluginHotKeys = updated }
            else { syncHotKeys() }
            onLauncherFeaturesChange?()
        }
    }

    let native: NativeTools
    let keychain: Keychain
    let confirmations: ConfirmationCenter
    let exchange: ExchangeRateService
    let terminal: TerminalRunner

    let settingsRouter = SettingsRouter()
    @ObservationIgnored lazy var cloudSync = CloudSyncController(app: self)
    var shortcutCoordinator: ShortcutCoordinator { ShortcutCoordinator(app: self) }
    var commandCoordinator: CommandCoordinator { CommandCoordinator(app: self) }

    func searchCommandDestination(_ id: String) -> SettingsDestination {
        if Self.quicklinkCommandIDs.contains(id) {
            return .commands(tab: .quicklinks, editCommandID: id)
        }
        if CalendarCommand(rawValue: id) != nil {
            return .extensionModule(.calendar, highlightID: "command-\(id)")
        }
        if let owner = BuiltInSearchFeature.owner(of: id) {
            return .extensionModule(owner.module, highlightID: "command-\(id)")
        }
        switch id {
        case "clipboard":
            return .extensionModule(.clipboard, highlightID: "clipboard-launcher-command")
        case "files":
            return .extensionModule(.search, highlightID: "command-files")
        case "calculator", "conversion", "currency", "calculatorHistory":
            return .tab(.calculator, highlightID: "command-\(id)")
        case "contacts", "contacts-create", "contacts-manage":
            return .tab(.contacts, highlightID: "command-\(id)")
        case "script-search", "script-history", Self.scriptCreate.0:
            return .tab(.scriptCommands, highlightID: "command-\(id)")
        case "snippets", "snippet-create", "snippet-manage":
            return .extensionModule(.snippets, highlightID: "command-\(id)")
        case "plugins":
            return .extensionModule(.plugins, highlightID: "command-plugins")
        case "applications":
            return .commands(tab: .app, editCommandID: id)
        case "shortcuts":
            return .commands(tab: .shortcut, editCommandID: id)
        default:
            let tab: CommandsAndAliasesTab = Self.searchCommands.contains { $0.0 == id } ? .search : .builtIn
            return .commands(tab: tab, editCommandID: id)
        }
    }

    func isStandaloneSearchCommand(_ id: String) -> Bool {
        if Self.quicklinkCommandIDs.contains(id) || BuiltInSearchFeature.owner(of: id) != nil { return false }
        switch id {
        case "clipboard", "files", "calculator", "conversion", "currency", "calculatorHistory", "snippets", "snippet-create", "snippet-manage", "plugins",
             "applications", "shortcuts", "contacts", "contacts-create", "contacts-manage", "script-search", "script-history", Self.scriptCreate.0:
            return false
        default:
            return true
        }
    }

    func editCommand(_ id: String) {
        settingsRouter.navigate(to: searchCommandDestination(id))
        if settingsRouter.pendingCommandEditID == nil {
            settingsRouter.pendingCommandEditID = id
            settingsRouter.pendingCommandEditToken = UUID()
        }
        openSettings()
    }

    func editApplicationAlias(path: String) {
        settingsRouter.navigate(to: .commands(tab: .app))
        settingsRouter.pendingAppAliasTarget = path
        settingsRouter.pendingAppAliasToken = UUID()
        openSettings()
    }

    func editApplicationHotKey(path: String) {
        settingsRouter.navigate(to: .commands(tab: .app))
        settingsRouter.pendingAppHotKeyTarget = path
        settingsRouter.pendingAppHotKeyToken = UUID()
        openSettings()
    }

    var settingsTab: String {
        get { settingsRouter.activeLegacyTabID }
        set { settingsRouter.navigate(legacyTabID: newValue) }
    }
    let settingsToast = SettingsToastModel()
    var settingsLoginItem = LaunchAtLoginModel.shared
    let permissionSettings: PermissionSettingsModel
    var hotKeyStatus = ""
    var clipboardHotKeyStatus = ""
    var menuSearchHotKeyStatus = ""
    var panelHotKeyStatuses: [PanelCommand: String] = [:]
    @ObservationIgnored var hotKeyManager: HotKeyManager?

    private func syncHotKeys() {
        guard !isApplyingImportedConfiguration else { return }
        hotKeyManager?.syncAll()
    }

    // Standalone regression harnesses inject fake registrations without starting AppDelegate.
    #if DEBUG
    @ObservationIgnored var onScriptOutput: ((ScriptPresentation) -> Void)?
    @ObservationIgnored var onHotKeyChange: ((UInt32, UInt32) -> Bool)?
    @ObservationIgnored var onClipboardHotKeyChange: ((UInt32, UInt32) -> Bool)?
    @ObservationIgnored var onMenuSearchHotKeyChange: ((UInt32, UInt32) -> Bool)?
    @ObservationIgnored var onMenuSearchHotKeyClear: (() -> Void)?
    @ObservationIgnored var onPanelHotKeyChange: ((PanelCommand, UInt32, UInt32) -> Bool)?
    @ObservationIgnored var onPanelHotKeyClear: ((PanelCommand) -> Void)?
    @ObservationIgnored var onApplicationHotKeysSync: (() -> Void)?
    @ObservationIgnored var onLocalShortcutChange: (() -> Void)?
    #endif
    @ObservationIgnored var onOpenScriptHistory: ((UUID?) -> Void)?
    @ObservationIgnored var onOpenLauncherForm: ((LauncherForm) -> Void)?
    @ObservationIgnored var onLauncherPopToRootBehaviorChange: (() -> Void)?
    @ObservationIgnored var onScreenshotPreviewPositionChange: ((ScreenshotPreviewPosition) -> Void)?
    var snippetHotKeyErrors: [String: String] = [:]
    var applicationHotKeyErrors: [String: String] = [:]
    var settingsPageHotKeyErrors: [String: String] = [:]
    @ObservationIgnored lazy var launcherUsage = LauncherUsageStore(database: store.db)
    @ObservationIgnored lazy var launcherApps = AppsProvider(
        cacheURL: store.root.appendingPathComponent("Caches/app-index.json"),
        usageStore: launcherUsage
    )
    let launcherShortcuts = ShortcutsProvider()
    var applicationIndexRevision = 0
    @ObservationIgnored var onLauncherVisibilityChange: (() -> Void)?
    @ObservationIgnored var onSnippetsConfigChange: (() -> Void)?
    @ObservationIgnored var onHotKeyRecordingChange: ((Bool) -> Void)?
    @ObservationIgnored var onMenuBarIconVisibilityChange: ((Bool) -> Void)?
    @ObservationIgnored var onDockIconVisibilityChange: ((Bool) -> Void)?
    @ObservationIgnored var onRebuildFileIndex: (() -> Void)?
    @ObservationIgnored var onConfigurationImported: (() -> Void)?
    @ObservationIgnored private var isApplyingImportedConfiguration = false
    var pluginHotKeyErrors: [String: String] = [:]
    var preferences: SettingsPreferences {
        didSet {
            if preferences.showMenuBarIcon != oldValue.showMenuBarIcon {
                onMenuBarIconVisibilityChange?(preferences.showMenuBarIcon)
            }
            if preferences.showDockIcon != oldValue.showDockIcon {
                onDockIconVisibilityChange?(preferences.showDockIcon)
            }
            if preferences.liquidGlass != oldValue.liquidGlass {
                SurfaceCompatibility.state.liquidGlassEnabled = preferences.liquidGlass
            }
            if preferences.brandColor != oldValue.brandColor {
                BrandTheme.shared.color = brandColor
            }
            if preferences.language != oldValue.language {
                ToolService.setApplicationLanguage(preferences.language)
            }
            if preferences.launcherPopToRootBehavior != oldValue.launcherPopToRootBehavior {
                onLauncherPopToRootBehaviorChange?()
            }
            if preferences.screenshotPreviewPosition != oldValue.screenshotPreviewPosition {
                onScreenshotPreviewPositionChange?(preferences.screenshotPreviewPosition)
            }
            let browserChanged = preferences.browserSearchEnabled != oldValue.browserSearchEnabled
            let featuresChanged = browserChanged || preferences.contactsEnabled != oldValue.contactsEnabled
                || preferences.colorPickerEnabled != oldValue.colorPickerEnabled
                || preferences.screenshotEnabled != oldValue.screenshotEnabled
                || preferences.snippetsEnabled != oldValue.snippetsEnabled
                || preferences.pluginsEnabled != oldValue.pluginsEnabled
            if featuresChanged {
                let disabled = preferences.disabledFeatureSources
                let snapshot = preferences.disabledFeatures
                disabledModules.withLock { $0 = snapshot }
                for source in disabled.subtracting(oldValue.disabledFeatureSources) where source != .chrome {
                    Task { [tools] in await tools.cancelRequests(for: source) }
                }
            }
            if !isApplyingImportedConfiguration, preferences.snippetAutoExpandEnabled != oldValue.snippetAutoExpandEnabled
                || preferences.snippetsEnabled != oldValue.snippetsEnabled {
                onSnippetsConfigChange?()
            }
            #if DEBUG
            if !isApplyingImportedConfiguration, preferences.applicationHotKeys != oldValue.applicationHotKeys
                || preferences.hiddenApplicationPaths != oldValue.hiddenApplicationPaths {
                onApplicationHotKeysSync?()
            }
            #endif
            if preferences.hiddenApplicationPaths != oldValue.hiddenApplicationPaths
                || preferences.hiddenShortcutNames != oldValue.hiddenShortcutNames {
                onLauncherVisibilityChange?()
            }
            if featuresChanged || preferences.menuSearchHotKey != oldValue.menuSearchHotKey
                || preferences.launcherHotKey != oldValue.launcherHotKey
                || preferences.clipboardHotKey != oldValue.clipboardHotKey
                || preferences.pluginHotKeys != oldValue.pluginHotKeys
                || preferences.pluginsHotKey != oldValue.pluginsHotKey
                || preferences.snippetHotKeys != oldValue.snippetHotKeys
                || preferences.applicationHotKeys != oldValue.applicationHotKeys
                || preferences.hiddenApplicationPaths != oldValue.hiddenApplicationPaths
                || preferences.settingsPageHotKeys != oldValue.settingsPageHotKeys
                || preferences.disabledSettingsPageCommands != oldValue.disabledSettingsPageCommands
                || preferences.localShortcuts != oldValue.localShortcuts
                || preferences.copyPathHotKey != oldValue.copyPathHotKey
                || preferences.revealInFinderHotKey != oldValue.revealInFinderHotKey
                || preferences.searchCommandHotKeys != oldValue.searchCommandHotKeys
                || preferences.disabledSearchCommands != oldValue.disabledSearchCommands
                || preferences.disabledBuiltInCommands != oldValue.disabledBuiltInCommands
                || preferences.terminalHotKey != oldValue.terminalHotKey
                || preferences.scriptHotKeys != oldValue.scriptHotKeys
                || preferences.quicklinkHotKeys != oldValue.quicklinkHotKeys
                || preferences.quicklinks != oldValue.quicklinks
                || preferences.aliases != oldValue.aliases
                || preferences.hiddenShortcutNames != oldValue.hiddenShortcutNames
                || preferences.calculationHotKeys != oldValue.calculationHotKeys
                || preferences.snippetsHotKey != oldValue.snippetsHotKey
                || preferences.snippetCreateHotKey != oldValue.snippetCreateHotKey
                || preferences.snippetManageHotKey != oldValue.snippetManageHotKey {
                syncHotKeys()
            }
            if !isApplyingImportedConfiguration {
                store.setCodableSetting(SettingsPreferences.key, preferences); notifyCloudSyncSettingsChanged()
            }
            if featuresChanged { onLauncherFeaturesChange?() }
            if preferences.appearance != oldValue.appearance {
                AppAppearance.apply(preferences.appearance)
            }
            if browserChanged {
                chromeConfigurationChanged()
            } else if !preferences.disabledSearchCommands.symmetricDifference(oldValue.disabledSearchCommands)
                .isDisjoint(with: BuiltInSearchFeature.browserSearch.commandIDs) {
                onChromeConfigurationChange?()
            }
            if preferences.showFilesInRootSearch != oldValue.showFilesInRootSearch {
                onSettingsChange?()
            }
        }
    }
    let launchLanguage: ApplicationLanguage
    @ObservationIgnored var onOpenSettings: (() -> Void)?

    func openSettings(permissions: Bool = false) {
        if permissions { settingsRouter.navigate(to: .tab(.permissions)) }
        onOpenSettings?()
    }

    var brandColor: BrandColor {
        get { BrandColor(rawValue: preferences.brandColor) ?? .purple }
        set { preferences.brandColor = newValue.rawValue }
    }

    func openSettings(_ page: SettingsPage) {
        openSettings(page.destination)
    }

    func openSettings(_ destination: SettingsDestination) {
        settingsRouter.navigate(to: destination)
        onOpenSettings?()
    }

    var webSearchBrowserID: String {
        didSet {
            if oldValue != webSearchBrowserID { WebSearchBrowser.save(webSearchBrowserID, in: store) }
        }
    }

    var browserSearch: BrowserSearchSettings {
        didSet {
            guard oldValue != browserSearch else { return }
            store.setCodableSetting(BrowserSearchSettings.key, browserSearch)
            chromeConfigurationChanged(previous: oldValue)
            syncHotKeys()
        }
    }
    private(set) var browserBookmarkStates: [SearchBrowser: ChromeBookmarkService.AccessState] = [:]
    private(set) var browserHistoryStates: [SearchBrowser: BrowserHistoryService.AccessState] = [:]
    var hasBrowserHistory: Bool {
        chromeEnabled && browserSearch.historySources.contains { browserHistoryStates[$0] == .authorized }
    }

    func refreshBrowserHistoryAccess() async {
        guard chromeEnabled, !browserSearch.historySources.isEmpty else { return }
        let revision = chromeRevision
        let sources = browserSearch
        let chromeAccess = settings.chromeBookmarkFolderAccess
        let states = await Task.detached(priority: .userInitiated) {
            var result: [SearchBrowser: BrowserHistoryService.AccessState] = [:]
            for browser in sources.historySources {
                result[browser] = sources.historyAccess(for: browser, chromeAccess: chromeAccess)
            }
            return result
        }.value
        guard !Task.isCancelled, revision == chromeRevision, states != browserHistoryStates else { return }
        BrowserHistoryService.clearCache()
        browserHistoryStates = states
        syncHotKeys()
        onChromeConfigurationChange?()
    }

    var hasBrowserBookmarks: Bool {
        chromeEnabled && browserSearch.bookmarkSources.contains { browserBookmarkStates[$0] == .authorized }
    }

    var chromeEnabled: Bool { preferences.browserSearchEnabled && settings.enabledSources.contains(.chrome) }
    @ObservationIgnored var onChromeConfigurationChange: (() -> Void)?
    @ObservationIgnored private(set) var chromeRevision = 0

    private func chromeConfigurationChanged(previous: BrowserSearchSettings? = nil) {
        chromeRevision += 1
        // A switch change must not clear other rows' verified access while providers rebuild.
        if let previous {
            browserBookmarkStates = browserBookmarkStates.filter { browser, _ in
                browserSearch.bookmarkSources.contains(browser) && previous.folders[browser] == browserSearch.folders[browser]
            }
            browserHistoryStates = browserHistoryStates.filter { browser, _ in
                browserSearch.historySources.contains(browser) &&
                    previous.historyGrant(for: browser, chromeAccess: settings.chromeBookmarkFolderAccess) ==
                    browserSearch.historyGrant(for: browser, chromeAccess: settings.chromeBookmarkFolderAccess)
            }
        } else {
            browserBookmarkStates = [:]
            browserHistoryStates = [:]
        }
        BrowserHistoryService.clearCache()
        if !chromeEnabled { Task { [tools] in await tools.cancelRequests(for: .chrome) } }
        registerLocalFaviconProvider()
        onChromeConfigurationChange?()
    }

    private struct LocalFaviconSource: Sendable {
        let browser: SearchBrowser
        let root: URL
        let grant: Data?
    }

    /// Let rows answer site icons from each browser's own favicon database before any network request.
    /// Safari has no readable icon database, so it keeps using the network path.
    func registerLocalFaviconProvider() {
        let sources = browserSearch
        let chromeAccess = settings.chromeBookmarkFolderAccess
        let entries = sources.enabled.filter { $0 != .safari }.map { browser in
            LocalFaviconSource(browser: browser, root: browser.bookmarkRoot,
                               grant: browser == .chrome ? chromeAccess : sources.folders[browser])
        }
        guard !entries.isEmpty else {
            ChatLinkService.shared.setLocalIconProvider(nil)
            return
        }
        ChatLinkService.shared.setLocalIconProvider { url in
            for entry in entries {
                let icons = ChromiumFaviconService.icons(for: [url], browser: entry.browser,
                                                         root: entry.root, accessBookmark: entry.grant)
                if let icon = icons[url.absoluteString] { return icon }
            }
            return nil
        }
    }

    var chromeBookmarkAccessState: ChromeBookmarkService.AccessState? { browserBookmarkStates[.chrome] }

    @discardableResult
    func refreshChromeBookmarkAccess() async -> ChromeBookmarkService.AccessState {
        guard chromeEnabled else { return .denied }
        let revision = chromeRevision
        let access = settings.chromeBookmarkFolderAccess
        let sources = browserSearch
        let states = await Task.detached(priority: .userInitiated) {
            var result: [SearchBrowser: ChromeBookmarkService.AccessState] = [:]
            for browser in sources.bookmarkSources {
                result[browser] = sources.bookmarkAccess(for: browser, chromeAccess: access)
            }
            return result
        }.value
        guard !Task.isCancelled, revision == chromeRevision, chromeEnabled, access == settings.chromeBookmarkFolderAccess else {
            return hasBrowserBookmarks ? .authorized : .denied
        }
        if browserBookmarkStates != states {
            browserBookmarkStates = states
            syncHotKeys()
        }
        return hasBrowserBookmarks ? .authorized : .denied
    }

    var settings: AppSettings {
        didSet {
            guard settings != oldValue else { return }
            if !isApplyingImportedConfiguration {
                store.setCodableSetting(AppSettings.key, settings); notifyCloudSyncSettingsChanged()
            }
            if settings.enabledSources.contains(.chrome) != oldValue.enabledSources.contains(.chrome)
                || settings.chromeBookmarkFolderAccess != oldValue.chromeBookmarkFolderAccess {
                chromeConfigurationChanged()
            }
            if settings.enabledSources != oldValue.enabledSources { syncHotKeys() }
            if settings.calculatorHistoryRetention != oldValue.calculatorHistoryRetention {
                maintainCalculatorHistory(previous: oldValue.calculatorHistoryRetention)
            }
            if settings.clipboardRetention != oldValue.clipboardRetention {
                ClipboardMonitor.cleanup(clipboardStore)
            }
            if !isApplyingImportedConfiguration, settings.clipboardExcludedApps != oldValue.clipboardExcludedApps {
                onSnippetsConfigChange?()
            }
            onSettingsChange?()
        }
    }

    /// Synchronizes in-memory model state and notifies runtime subsystems after an atomic configuration import.
    func applyImportedConfiguration(
        settings newSettings: AppSettings,
        preferences newPreferences: SettingsPreferences
    ) {
        isApplyingImportedConfiguration = true
        settings = newSettings
        preferences = newPreferences
        snippetsRevision &+= 1
        isApplyingImportedConfiguration = false
        hotKeyManager?.unregisterAll()
        hotKeyManager?.syncAll()
        onSnippetsConfigChange?()
        onSettingsChange?()
        onConfigurationImported?()
    }
    @ObservationIgnored private var historyCleanupTask: Task<Void, Never>?
    @ObservationIgnored private var shuttingDown = false
    private(set) var calculatorHistoryRevision = 0

    private func maintainCalculatorHistory(previous: CalculatorHistoryRetention = .unlimited) {
        // Extending the window must not bring back entries that expired since the last sweep.
        let current = settings.calculatorHistoryRetention
        let retention = previous != .unlimited && (current == .unlimited || previous.rawValue < current.rawValue)
            ? previous : current
        if (try? ToolService.cleanupCalculatorHistory(in: store, retention: retention)) == true {
            calculatorHistoryRevision &+= 1
        }
    }

    func clearCalculatorHistory() throws {
        try ToolService.clearCalculatorHistory(in: store)
        calculatorHistoryRevision &+= 1
    }

    var clipboardStore: ClipboardStore { ClipboardStore(store, retention: settings.clipboardRetention) }
    @ObservationIgnored var desktopScripts: [ScriptInvocation: ScriptActivity] = [:]
    @ObservationIgnored var scriptResultCopier: @MainActor (String) -> Bool = ToolService.copyPluginText
    var scriptStore: ScriptCommandStore { ScriptCommandStore(store) }
    private(set) var scriptCommands: [ScriptCommand] = [] { didSet { syncHotKeys() } }

    func reloadScriptCommands() {
        do { scriptCommands = try scriptStore.all() }
        catch { WindowRoomHUD.shared.show(error.localizedDescription, kind: .error) }
    }

    var snippetStore: SnippetStore { SnippetStore(store) }
    private(set) var snippetsRevision = 0 { didSet { syncHotKeys() } }

    var snippets: [Snippet] {
        _ = snippetsRevision
        return snippetStore.all()
    }

    func upsertSnippet(_ snippet: Snippet) {
        snippetStore.upsert(snippet); snippetsRevision &+= 1; onSnippetsConfigChange?(); notifyCloudSyncSnippetsChanged()
    }
    func deleteSnippet(id: String) {
        snippetStore.delete(id: id); preferences.snippetHotKeys.removeValue(forKey: id)
        snippetsRevision &+= 1; onSnippetsConfigChange?(); notifyCloudSyncSnippetsChanged()
    }
    func snippetKeywordProblem(_ value: String, excludingSnippetID id: String? = nil) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.contains(where: \.isWhitespace) {
            return NSLocalizedString("别名不能包含空格", comment: "")
        }
        if trimmed.count > SnippetKeywordBuffer.maxAllowedLength {
            return String(format: NSLocalizedString("别名不能超过 %d 个字符", comment: ""), SnippetKeywordBuffer.maxAllowedLength)
        }
        return commandCoordinator.validateKeyword(trimmed, for: .snippet(id))
    }
    @ObservationIgnored var onSettingsChange: (() -> Void)?

    var quicklinks: QuicklinkRegistry {
        QuicklinkRegistry(quicklinks: preferences.quicklinks)
    }

    nonisolated static let standaloneCommands = [
        ("colorPicker", "屏幕取色", "co"),
        ("screenshotArea", "截图", "cap"),
        ("screenshotFullScreen", "全屏截图", "capf"),
        ("screenshotScroll", "滚动截长图", "capl"),
        ("screenshotOCR", "截图取字", "capo"),
        ("screenshotPin", "贴图", "capp"),
        ("tabs", "搜索开启的标签页", "st"),
        ("bookmark", "搜索书签", "bm"),
        ("browserHistory", "搜索浏览器历史记录", LauncherInputState.browserHistoryKeyword),
        ("link", "打开链接", "link"),
    ]

    nonisolated static let scriptCreate = ("script-create", "新建快捷脚本", "scrc")
    nonisolated static let scriptCommandIDs = [LauncherFilter.scriptSearch.rawValue, scriptCreate.0, LauncherFilter.scriptHistory.rawValue]
    nonisolated static let quicklinkCreate = ("quicklink-create", "创建快速链接", "qlc")
    nonisolated static let quicklinkCommandIDs = ["quickLinks", quicklinkCreate.0]
    nonisolated static let quicklinkCreateAliases = ["新建快速链接", "Create Quicklink", "New Quicklink", "quicklinks"]

    static func commandAliases(for id: String) -> [String] {
        switch id {
        case "link": ["links", "open link", "search links", "搜索链接", L10n.text("搜索链接")]
        case "quickLinks": ["quicklink", "quicklinks", "search quicklinks", "快速链接", "搜索指令", L10n.text("搜索指令")]
        case quicklinkCreate.0: quicklinkCreateAliases
        case scriptCreate.0: ["新建脚本", "Create Script Command", "New Script Command"]
        default: []
        }
    }

    nonisolated static let searchCommands = [
        ("clipboard", "剪贴板历史", "cb"),
    ] + standaloneCommands
        + LauncherFilter.commands + [quicklinkCreate, scriptCreate, SnippetCommand.create.entry, SnippetCommand.manage.entry,
                                     ContactsCommand.create.entry, ContactsCommand.manage.entry]
        + CalendarCommand.allCases.map(\.entry)

    func commandKeyword(_ id: String) -> String {
        preferences.commandKeywords[id]
            ?? commandCoordinator.defaultLauncherKeyword(for: id)
    }

    func isSearchCommandEnabled(_ id: String) -> Bool {
        guard !preferences.disabledSearchCommands.contains(id) else { return false }
        if id == "browserHistory" { return chromeEnabled && !browserSearch.historySources.isEmpty }
        if id == "tabs" { return chromeEnabled && !browserSearch.tabSources.isEmpty }
        if id == "bookmark" { return chromeEnabled && !browserSearch.bookmarkSources.isEmpty }
        return isCommandAvailable(id)
    }

    var calendarEnabled: Bool {
        get { settings.enabledSources.contains(.calendar) }
        set {
            if newValue { settings.enabledSources.insert(.calendar) }
            else { settings.enabledSources.remove(.calendar) }
        }
    }

    func isCommandAvailable(_ id: String) -> Bool {
        if CalendarCommand(rawValue: id) != nil { return calendarEnabled }
        if let feature = BuiltInSearchFeature.owner(of: id) { return preferences[keyPath: feature.enabledKey] }
        return switch id {
        case "contacts", "contacts-create", "contacts-manage": preferences.contactsEnabled
        case "snippets", "snippet-create", "snippet-manage": preferences.snippetsEnabled
        case "plugins": preferences.pluginsEnabled
        default: true
        }
    }

    var availableSearchCommands: [(String, String, String)] {
        Self.searchCommands.filter { isCommandAvailable($0.0) }
    }

    func commandKeywordProblem(_ value: String, id: String) -> String? {
        commandCoordinator.launcherKeywordProblem(value, excludingCommandID: id)
    }

    /// Apply the fresh-install default once; never re-enable a user's disabled login item.
    func initializeLaunchAtLogin(register: () throws -> Void = { try ToolService.enableDefaultLaunchAtLogin() }) throws {
        guard !preferences.hasInitializedLoginItem else { return }
        try register()
        preferences.hasInitializedLoginItem = true
    }

    init(root: URL = LocalStore.defaultRoot, permissionSettings: PermissionSettingsModel = .init()) throws {
        self.permissionSettings = permissionSettings
        self.keychain = Keychain(root: root)
        AppDialogPresenter.installIfNeeded()
        let store = try LocalStore(root: root)
        RemovedFeatureSettingsBackup.saveIfNeeded(in: store)
        try SettingsPreferences.migrateBuiltInFeatures(in: store)
        self.store = store
        self.scriptCommands = try ScriptCommandStore(store).all()
        self.webSearchBrowserID = WebSearchBrowser.selection(in: store)
        if let saved = store.codableSetting(BrowserSearchSettings.key, as: BrowserSearchSettings.self) {
            self.browserSearch = saved
        } else {
            var initial = BrowserSearchSettings()
            // Older installations using only the default Chrome source never saved a browser record.
            if store.setting(AppSettings.key) != nil {
                initial.bookmarkEnabled = [.chrome]
                initial.tabsEnabled = [.chrome]
            }
            store.setCodableSetting(BrowserSearchSettings.key, initial)
            self.browserSearch = initial
        }
        colorHistory = ColorHistory(store: store)
        let reader = SettingsReader(store: store)
        var loadedSettings = reader.load()
        if store.setting("migration.excludedDirectories.v2") == nil {
            if loadedSettings.excludedDirectories == AppSettings.legacyDefaultExcludedDirectories {
                loadedSettings.excludedDirectories = AppSettings.defaultExcludedDirectories
                store.setCodableSetting(AppSettings.key, loadedSettings)
            }
            store.setSetting("migration.excludedDirectories.v2", "1")
        }
        if store.setting("migration.excludedDirectories.v3") == nil {
            if loadedSettings.excludedDirectories == AppSettings.legacyDefaultExcludedDirectories
                || loadedSettings.excludedDirectories == AppSettings.v2DefaultExcludedDirectories {
                loadedSettings.excludedDirectories = AppSettings.defaultExcludedDirectories
                store.setCodableSetting(AppSettings.key, loadedSettings)
            }
            store.setSetting("migration.excludedDirectories.v3", "1")
        }
        if store.setting("migration.builtinAISources.v1") == nil {
            loadedSettings.enabledSources.formUnion(AppSettings.defaultBuiltinSources)
            store.setCodableSetting(AppSettings.key, loadedSettings)
            store.setSetting("migration.builtinAISources.v1", "1")
        }
        if store.setting("migration.builtinAISources.v2") == nil {
            loadedSettings.enabledSources.formUnion([.notepad, .launcher])
            store.setCodableSetting(AppSettings.key, loadedSettings)
            store.setSetting("migration.builtinAISources.v2", "1")
        }
        settings = loadedSettings
        let savedPreferences = store.codableSetting(SettingsPreferences.key, as: SettingsPreferences.self) ?? SettingsPreferences()
        preferences = savedPreferences
        SurfaceCompatibility.state.liquidGlassEnabled = savedPreferences.liquidGlass
        BrandTheme.shared.color = BrandColor(rawValue: savedPreferences.brandColor) ?? .purple
        launchLanguage = savedPreferences.language

        let confirmations = ConfirmationCenter()
        self.confirmations = confirmations
        let modules = OSAllocatedUnfairLock(initialState: savedPreferences.disabledFeatures)
        disabledModules = modules
        tools = ToolService(store: store, policy: {
            PolicySnapshot(enabledSources: reader.load().enabledSources.union([.plugins, .terminal]),
                                  disabledFeatures: modules.withLock { $0 })
        }, presenter: { request in await confirmations.present(request) },
           pluginRuntime: .legacyCompatibility(bundleResources: Bundle.main.resourceURL),
           authorize: { source, origin in try await SystemPermissions.require(source, origin: origin) })
        LoginShellPath.loadIfNeeded()
        uiPlugins = tools.plugins.initialUIPlugins
        let exchangeService = ExchangeRateService(cacheURL: store.root.appending(path: "ecb-rates.json"))
        exchange = exchangeService
        native = NativeTools()
        terminal = TerminalRunner(spillDirectory: store.outputDirectory)
        Task { [weak self, changes = tools.plugins.uiPluginChanges] in
            await self?.reloadPluginLogos()
            for await snapshot in changes {
                guard let self else { break }
                self.uiPlugins = snapshot
                await self.reloadPluginLogos()
            }
        }
        registerLocalFaviconProvider()
        Self.active = self
    }

    func start() async {
        permissionSettings.prewarmIfNeeded()
        Task { [exchange] in await ToolService.prefetchLauncherCurrency(service: exchange) }
        await native.register(into: tools)
        ClipboardMonitor.cleanup(clipboardStore)
        maintainCalculatorHistory()
        _ = try? ActivityStore(store).purgeExpired()
        historyCleanupTask?.cancel()
        historyCleanupTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(86400)) } catch { return }
                guard let self else { return }
                self.maintainCalculatorHistory()
                _ = try? ActivityStore(self.store).purgeExpired()
                Task.detached(priority: .utility) {
                    _ = ManagedStorageSweeper.sweepScreenshotBackdropStaging(in: ScreenshotBackdropStore.defaultRoot)
                }
            }
        }
    }

    func stopForTermination() {
        guard !shuttingDown else { return }
        shuttingDown = true
        terminal.stop()
        chromeRevision += 1
        browserHistoryStates = [:]
        BrowserHistoryService.clearCache()
        historyCleanupTask?.cancel()
        historyCleanupTask = nil
    }

    func shutdown() async {
        stopForTermination()
        await terminal.stopAndWait()
    }

    func notifySnippetsChangedFromSync() {
        snippetsRevision &+= 1; onSnippetsConfigChange?(); notifyCloudSyncSnippetsChanged()
    }
}

