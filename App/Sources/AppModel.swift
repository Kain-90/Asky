import AppKit
import os
import Contracts
import LocalStore
import Search
import ScreenshotCore
import ToolService
import DirectActions
import Router

@MainActor @Observable
final class AppModel {
    weak static var active: AppModel?

    let commandLinkGrants = CommandLinkGrants()
    let store: LocalStore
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

    let keychain: Keychain
    let confirmations: ConfirmationCenter
    let exchange: ExchangeRateService

    let settingsRouter = SettingsRouter()
    var shortcutCoordinator: ShortcutCoordinator { ShortcutCoordinator(app: self) }
    var commandCoordinator: CommandCoordinator { CommandCoordinator(app: self) }

    func searchCommandDestination(_ id: String) -> SettingsDestination {
        if Self.quicklinkCommandIDs.contains(id) {
            return .commands(tab: .quicklinks, editCommandID: id)
        }
        if ScreenshotCommand(rawValue: id) != nil {
            return .extensionModule(.screenshot, highlightID: "command-\(id)")
        }
        switch id {
        case "clipboard":
            return .extensionModule(.clipboard, highlightID: "clipboard-launcher-command")
        case "files":
            return .extensionModule(.search, highlightID: "command-files")
        case "calculator", "conversion", "currency", "calculatorHistory":
            return .tab(.calculator, highlightID: "command-\(id)")
        case "plugins":
            return .extensionModule(.plugins, highlightID: "command-plugins")
        case "applications":
            return .commands(tab: .app, editCommandID: id)
        default:
            let tab: CommandsAndAliasesTab = Self.searchCommands.contains { $0.0 == id } ? .search : .builtIn
            return .commands(tab: tab, editCommandID: id)
        }
    }

    func isStandaloneSearchCommand(_ id: String) -> Bool {
        if Self.quicklinkCommandIDs.contains(id) || ScreenshotCommand(rawValue: id) != nil { return false }
        switch id {
        case "clipboard", "files", "calculator", "conversion", "currency", "calculatorHistory", "plugins", "applications":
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
    var panelHotKeyStatuses: [PanelCommand: String] = [:]
    @ObservationIgnored var hotKeyManager: HotKeyManager?

    private func syncHotKeys() {
        hotKeyManager?.syncAll()
    }

    // Standalone regression harnesses inject fake registrations without starting AppDelegate.
    #if DEBUG
    @ObservationIgnored var onHotKeyChange: ((UInt32, UInt32) -> Bool)?
    @ObservationIgnored var onClipboardHotKeyChange: ((UInt32, UInt32) -> Bool)?
    @ObservationIgnored var onPanelHotKeyChange: ((PanelCommand, UInt32, UInt32) -> Bool)?
    @ObservationIgnored var onPanelHotKeyClear: ((PanelCommand) -> Void)?
    @ObservationIgnored var onApplicationHotKeysSync: (() -> Void)?
    @ObservationIgnored var onLocalShortcutChange: (() -> Void)?
    #endif
    @ObservationIgnored var onOpenLauncherForm: ((LauncherForm) -> Void)?
    @ObservationIgnored var onLauncherPopToRootBehaviorChange: (() -> Void)?
    @ObservationIgnored var onScreenshotPreviewPositionChange: ((ScreenshotPreviewPosition) -> Void)?
    var applicationHotKeyErrors: [String: String] = [:]
    @ObservationIgnored lazy var launcherUsage = LauncherUsageStore(database: store.db)
    @ObservationIgnored lazy var launcherApps = AppsProvider(
        cacheURL: store.root.appendingPathComponent("Caches/app-index.json"),
        usageStore: launcherUsage
    )
    var applicationIndexRevision = 0
    @ObservationIgnored var onLauncherVisibilityChange: (() -> Void)?
    @ObservationIgnored var onHotKeyRecordingChange: ((Bool) -> Void)?
    @ObservationIgnored var onMenuBarIconVisibilityChange: ((Bool) -> Void)?
    @ObservationIgnored var onDockIconVisibilityChange: ((Bool) -> Void)?
    @ObservationIgnored var onRebuildFileIndex: (() -> Void)?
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
            let featuresChanged = preferences.screenshotEnabled != oldValue.screenshotEnabled
                || preferences.pluginsEnabled != oldValue.pluginsEnabled
            if featuresChanged {
                let disabled = preferences.disabledFeatureSources
                let snapshot = preferences.disabledFeatures
                disabledModules.withLock { $0 = snapshot }
                for source in disabled.subtracting(oldValue.disabledFeatureSources) {
                    Task { [tools] in await tools.cancelRequests(for: source) }
                }
            }
            #if DEBUG
            if preferences.applicationHotKeys != oldValue.applicationHotKeys
                || preferences.hiddenApplicationPaths != oldValue.hiddenApplicationPaths {
                onApplicationHotKeysSync?()
            }
            #endif
            if preferences.hiddenApplicationPaths != oldValue.hiddenApplicationPaths {
                onLauncherVisibilityChange?()
            }
            if featuresChanged || preferences.launcherHotKey != oldValue.launcherHotKey
                || preferences.clipboardHotKey != oldValue.clipboardHotKey
                || preferences.pluginHotKeys != oldValue.pluginHotKeys
                || preferences.pluginsHotKey != oldValue.pluginsHotKey
                || preferences.applicationHotKeys != oldValue.applicationHotKeys
                || preferences.hiddenApplicationPaths != oldValue.hiddenApplicationPaths
                || preferences.localShortcuts != oldValue.localShortcuts
                || preferences.copyPathHotKey != oldValue.copyPathHotKey
                || preferences.revealInFinderHotKey != oldValue.revealInFinderHotKey
                || preferences.searchCommandHotKeys != oldValue.searchCommandHotKeys
                || preferences.disabledSearchCommands != oldValue.disabledSearchCommands
                || preferences.disabledBuiltInCommands != oldValue.disabledBuiltInCommands
                || preferences.quicklinkHotKeys != oldValue.quicklinkHotKeys
                || preferences.quicklinks != oldValue.quicklinks
                || preferences.aliases != oldValue.aliases
                || preferences.calculationHotKeys != oldValue.calculationHotKeys {
                syncHotKeys()
            }
            store.setCodableSetting(SettingsPreferences.key, preferences)
            if featuresChanged { onLauncherFeaturesChange?() }
            if preferences.appearance != oldValue.appearance {
                AppAppearance.apply(preferences.appearance)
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

    var settings: AppSettings {
        didSet {
            guard settings != oldValue else { return }
            store.setCodableSetting(AppSettings.key, settings)
            if settings.enabledSources != oldValue.enabledSources { syncHotKeys() }
            if settings.calculatorHistoryRetention != oldValue.calculatorHistoryRetention {
                maintainCalculatorHistory(previous: oldValue.calculatorHistoryRetention)
            }
            if settings.clipboardRetention != oldValue.clipboardRetention {
                ClipboardMonitor.cleanup(clipboardStore)
            }
            onSettingsChange?()
        }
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
    @ObservationIgnored var onSettingsChange: (() -> Void)?

    var quicklinks: QuicklinkRegistry {
        QuicklinkRegistry(quicklinks: preferences.quicklinks)
    }

    nonisolated static let standaloneCommands = [
        ("screenshotArea", "截图", "cap"),
        ("screenshotFullScreen", "全屏截图", "capf"),
        ("screenshotScroll", "滚动截长图", "capl"),
        ("screenshotOCR", "截图取字", "capo"),
        ("screenshotPin", "贴图", "capp"),
        ("link", "打开链接", "link"),
    ]

    nonisolated static let quicklinkCreate = ("quicklink-create", "创建快速链接", "qlc")
    nonisolated static let quicklinkCommandIDs = ["quickLinks", quicklinkCreate.0]
    nonisolated static let quicklinkCreateAliases = ["新建快速链接", "Create Quicklink", "New Quicklink", "quicklinks"]

    static func commandAliases(for id: String) -> [String] {
        switch id {
        case "link": ["links", "open link", "search links", "搜索链接", L10n.text("搜索链接")]
        case "quickLinks": ["quicklink", "quicklinks", "search quicklinks", "快速链接", "搜索指令", L10n.text("搜索指令")]
        case quicklinkCreate.0: quicklinkCreateAliases
        default: []
        }
    }

    nonisolated static let searchCommands = [
        ("clipboard", "剪贴板历史", "cb"),
    ] + standaloneCommands
        + LauncherFilter.commands + [quicklinkCreate]

    func commandKeyword(_ id: String) -> String {
        preferences.commandKeywords[id]
            ?? commandCoordinator.defaultLauncherKeyword(for: id)
    }

    func isSearchCommandEnabled(_ id: String) -> Bool {
        guard !preferences.disabledSearchCommands.contains(id) else { return false }
        return isCommandAvailable(id)
    }

    func isCommandAvailable(_ id: String) -> Bool {
        if ScreenshotCommand(rawValue: id) != nil { return preferences.screenshotEnabled }
        return switch id {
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
        self.webSearchBrowserID = WebSearchBrowser.selection(in: store)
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
            PolicySnapshot(enabledSources: reader.load().enabledSources.union([.plugins]),
                                  disabledFeatures: modules.withLock { $0 })
        }, presenter: { request in await confirmations.present(request) },
           pluginRuntime: .legacyCompatibility(bundleResources: Bundle.main.resourceURL))
        uiPlugins = tools.plugins.initialUIPlugins
        let exchangeService = ExchangeRateService(cacheURL: store.root.appending(path: "ecb-rates.json"))
        exchange = exchangeService
        Task { [weak self, changes = tools.plugins.uiPluginChanges] in
            await self?.reloadPluginLogos()
            for await snapshot in changes {
                guard let self else { break }
                self.uiPlugins = snapshot
                await self.reloadPluginLogos()
            }
        }
        Self.active = self
    }

    func start() async {
        permissionSettings.prewarmIfNeeded()
        Task { [exchange] in await ToolService.prefetchLauncherCurrency(service: exchange) }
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
        historyCleanupTask?.cancel()
        historyCleanupTask = nil
    }

    func shutdown() async {
        stopForTermination()
    }
}

