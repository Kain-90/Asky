import AppKit
import Carbon.HIToolbox
import Contracts
import DirectActions
import LocalStore
import ScreenshotCore
import ToolService

extension ScreenshotBeautifySettings {
    // The preference is a style recipe. Only the editor can enable it for a capture.
    var preferredStyle: Self {
        var style = self
        style.isEnabled = false
        return style
    }
}

enum FolderBackspaceBehavior: String, Codable, Sendable { case parent, exitNavigation }
enum LauncherWindowMode: String, Codable, CaseIterable, Sendable { case compact, expanded }
enum LauncherPopToRootBehavior: String, Codable, CaseIterable, Sendable {
    case immediately
    case oneMinute
    case fiveMinutes
    case tenMinutes
    case never

    var timeout: TimeInterval? {
        switch self {
        case .immediately: 0
        case .oneMinute: 60
        case .fiveMinutes: 5 * 60
        case .tenMinutes: 10 * 60
        case .never: nil
        }
    }
}

struct SettingsPreferences: Codable, Equatable, Sendable {
    var folderBackspaceBehavior: FolderBackspaceBehavior = .parent
    var showFilesInRootSearch = true
    var launcherWindowMode: LauncherWindowMode = .compact
    var launcherPopToRootBehavior: LauncherPopToRootBehavior = .fiveMinutes
    var launcherInputSourceID: String?
    var screenshotBeautifySettings = ScreenshotBeautifySettings()
    var screenshotEnabled = true
    var screenshotExportFormat: ScreenshotExportFormat = .png
    var screenshotSaveDirectoryPath: String?

    var resolvedScreenshotSaveDirectory: URL {
        guard let path = screenshotSaveDirectoryPath, !path.isEmpty else { return .downloadsDirectory }
        return URL(filePath: (path as NSString).expandingTildeInPath, directoryHint: .isDirectory).standardizedFileURL
    }

    var screenshotDefaultAction: ScreenshotDefaultAction = .copyOnly
    var screenshotIncludeWindowShadow = true
    var screenshotIncludeCursor = false
    var screenshotPreviewPosition: ScreenshotPreviewPosition = .bottomLeft {
        didSet { screenshotShowPreviewOverlay = screenshotPreviewPosition.isEnabled }
    }
    // Older clients and backups only know the switch. Preserve an already enabled corner.
    var screenshotShowPreviewOverlay = true {
        didSet {
            if screenshotShowPreviewOverlay != screenshotPreviewPosition.isEnabled {
                screenshotPreviewPosition = screenshotShowPreviewOverlay ? .bottomLeft : .off
            }
        }
    }
    var screenshotPreviewAutoDismissSeconds: Double = 6.0
    var screenColorFormat: ScreenColorFormat = .hex
    var defaultCurrencyCode = CurrencyPresentation.defaultCode
    var defaultTimeZoneIdentifier = TimeZonePresentation.defaultIdentifier
    var useNumberGroupingSeparator = false
    // Absent in older selective backups and until the first search shortcut is assigned.
    var searchCommandHotKeys: [String: LauncherActionShortcut]?
    var quicklinkHotKeys: [String: LauncherActionShortcut]?
    var calculationHotKeys: [String: LauncherActionShortcut] = [:]
    var brandColor = BrandColor.purple.rawValue
    var appearance = "system"
    var showMenuBarIcon = true
    var showDockIcon = false
    var hasInitializedLoginItem = false
    var liquidGlass = true
    var language = ApplicationLanguage.system
    var hotKeyCode: UInt32 = UInt32(kVK_Space)
    var hotKeyModifiers: UInt32 = UInt32(optionKey)
    var hotKeyLabel = "⌥ Space"
    var clipboardHotKeyCode: UInt32 = Self.defaultClipboardHotKey.code
    var clipboardHotKeyModifiers: UInt32 = Self.defaultClipboardHotKey.modifiers
    var clipboardHotKeyLabel = Self.defaultClipboardHotKey.label
    var revealInFinderHotKey = LauncherActionShortcut.revealInFinder
    var copyPathHotKey = LauncherActionShortcut.copyPath
    var localShortcuts: [String: LauncherActionShortcut] = [:]
    var aliases: [LauncherAlias] = []
    var applicationHotKeys: [String: LauncherActionShortcut] = [:]
    var hiddenApplicationPaths: Set<String> = []
    var quicklinks: [Quicklink] = []
    var commandKeywords: [String: String] = [:]
    static let defaultDisabledBuiltInCommands: Set<String> = ["yt", "bd", "hb", "zh", "xhs", "wb"]
    var disabledBuiltInCommands = Self.defaultDisabledBuiltInCommands
    /// Search commands (screen picker, tabs, categories…) stay enabled by default.
    var disabledSearchCommands: Set<String> = []
    /// Master switch for all installed plugins.
    var pluginsEnabled = true
    /// Plugin command shortcuts keyed by plugin ID and command name.
    var pluginHotKeys: [String: LauncherActionShortcut] = [:]
    /// Optional global hotkey for the launcher plugin search panel.
    var pluginsHotKey: LauncherActionShortcut? = nil

    static let key = "app.preferences.v1"

    /// Removed commands and pages can still appear in saved settings and older backups.
    private static let retiredCommandIDs = [
        "quickActions", "newChat", "ai", "screenshotAskAI", "notepad", "notepad-create", "notepad-search", "windows",
        "windowManagement", "windowPreviousDisplay", "windowNextDisplay", "systemActions", "systemSettings",
        "snippets", "snippet-create", "snippet-manage", "contacts", "contacts-create", "contacts-manage",
        "calendar", "calendar-create", "calendar-search", "tabs", "bookmark", "browserHistory",
        "script-search", "script-history", "script-create", "menuItems", "shortcuts", "colorPicker", "colorHistory",
    ]

    /// Run before the first settings write and before PluginManager takes its snapshot.
    static func migrateBuiltInFeatures(in store: LocalStore) throws {
        let marker = "migration.builtInFeatures.v2"
        guard store.setting(marker) == nil else { return }
        let previous = "migration.builtInFeatures.v1"
        let installedKey = "plugins.installed"
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        let installed = store.setting(installedKey)
        var updates: [(key: String, value: String?)] = [(marker, "1"), (previous, "1")]
        if let installed {
            var records = try decoder.decode([InstalledPlugin].self, from: Data(installed.utf8))
            if records.contains(where: { PluginManifest.retiredIDs.contains($0.id) }) {
                records.removeAll { PluginManifest.retiredIDs.contains($0.id) }
                updates.append((installedKey, String(decoding: try encoder.encode(records), as: UTF8.self)))
            }
        }
        try store.replaceSettings(updates)
    }

    func activeSources(in enabled: Set<DataSourceID>) -> Set<DataSourceID> {
        enabled.subtracting(disabledFeatureSources)
    }

    var disabledFeatures: Set<AskyFeature> {
        Set(AskyFeature.allCases.filter { !self[keyPath: $0.enabledKey] })
    }

    var disabledFeatureSources: Set<DataSourceID> {
        Set(disabledFeatures.compactMap(\.source))
    }

    static let defaultClipboardHotKey = (code: UInt32(kVK_ANSI_C), modifiers: UInt32(controlKey | shiftKey), label: "⌃⇧ C")

    var launcherHotKey: LauncherActionShortcut {
        .init(code: hotKeyCode, modifiers: hotKeyModifiers, label: hotKeyLabel)
    }

    var clipboardHotKey: LauncherActionShortcut {
        .init(code: clipboardHotKeyCode, modifiers: clipboardHotKeyModifiers, label: clipboardHotKeyLabel)
    }

    enum CodingKeys: String, CodingKey {
        case folderBackspaceBehavior, showFilesInRootSearch, launcherWindowMode, launcherPopToRootBehavior, launcherInputSourceID
        case screenColorFormat
        case screenshotBeautifySettings, screenshotEnabled, screenshotExportFormat, screenshotSaveDirectoryPath
        case screenshotDefaultAction, screenshotIncludeWindowShadow, screenshotIncludeCursor
        case screenshotShowPreviewOverlay, screenshotPreviewPosition, screenshotPreviewAutoDismissSeconds
        case defaultCurrencyCode, defaultTimeZoneIdentifier, useNumberGroupingSeparator
        case searchCommandHotKeys, quicklinkHotKeys, calculationHotKeys
        case brandColor, appearance, showMenuBarIcon, showDockIcon
        case hasInitializedLoginItem, liquidGlass, language
        case hotKeyCode, hotKeyModifiers, hotKeyLabel
        case clipboardHotKeyCode, clipboardHotKeyModifiers, clipboardHotKeyLabel
        case revealInFinderHotKey, copyPathHotKey, localShortcuts, aliases, applicationHotKeys
        case hiddenApplicationPaths, quicklinks, commandKeywords
        case disabledBuiltInCommands, disabledSearchCommands
        case pluginsEnabled, pluginHotKeys, pluginsHotKey
    }

    init() {}

    // Saved preferences from older builds lack newer fields; fill defaults instead of discarding everything.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = SettingsPreferences()
        folderBackspaceBehavior = try c.decodeIfPresent(FolderBackspaceBehavior.self, forKey: .folderBackspaceBehavior) ?? d.folderBackspaceBehavior
        showFilesInRootSearch = try c.decodeIfPresent(Bool.self, forKey: .showFilesInRootSearch) ?? d.showFilesInRootSearch
        launcherWindowMode = try c.decodeIfPresent(LauncherWindowMode.self, forKey: .launcherWindowMode) ?? d.launcherWindowMode
        launcherPopToRootBehavior = try c.decodeIfPresent(LauncherPopToRootBehavior.self, forKey: .launcherPopToRootBehavior) ?? d.launcherPopToRootBehavior
        launcherInputSourceID = try c.decodeIfPresent(String.self, forKey: .launcherInputSourceID)
        let beautify = try c.decodeIfPresent(ScreenshotBeautifySettings.self, forKey: .screenshotBeautifySettings)
        screenshotBeautifySettings = beautify?.preferredStyle ?? d.screenshotBeautifySettings
        screenshotEnabled = try c.decodeIfPresent(Bool.self, forKey: .screenshotEnabled) ?? d.screenshotEnabled
        screenshotExportFormat = try c.decodeIfPresent(ScreenshotExportFormat.self, forKey: .screenshotExportFormat) ?? d.screenshotExportFormat
        screenshotSaveDirectoryPath = try c.decodeIfPresent(String.self, forKey: .screenshotSaveDirectoryPath)
        screenshotDefaultAction = try c.decodeIfPresent(ScreenshotDefaultAction.self, forKey: .screenshotDefaultAction) ?? d.screenshotDefaultAction
        screenshotIncludeWindowShadow = try c.decodeIfPresent(Bool.self, forKey: .screenshotIncludeWindowShadow) ?? d.screenshotIncludeWindowShadow
        screenshotIncludeCursor = try c.decodeIfPresent(Bool.self, forKey: .screenshotIncludeCursor) ?? d.screenshotIncludeCursor
        let showPreview = try c.decodeIfPresent(Bool.self, forKey: .screenshotShowPreviewOverlay) ?? d.screenshotShowPreviewOverlay
        screenshotPreviewPosition = try c.decodeIfPresent(ScreenshotPreviewPosition.self, forKey: .screenshotPreviewPosition)
            ?? (showPreview ? .bottomLeft : .off)
        screenshotShowPreviewOverlay = screenshotPreviewPosition.isEnabled
        screenshotPreviewAutoDismissSeconds = try c.decodeIfPresent(Double.self, forKey: .screenshotPreviewAutoDismissSeconds) ?? d.screenshotPreviewAutoDismissSeconds
        let savedFormat = try c.decodeIfPresent(String.self, forKey: .screenColorFormat)
        screenColorFormat = savedFormat.flatMap(ScreenColorFormat.init(rawValue:)) ?? d.screenColorFormat
        let savedCurrency = try c.decodeIfPresent(String.self, forKey: .defaultCurrencyCode)
        defaultCurrencyCode = savedCurrency.map(CurrencyPresentation.normalizedCode) ?? d.defaultCurrencyCode
        let savedTimeZone = try c.decodeIfPresent(String.self, forKey: .defaultTimeZoneIdentifier)
        defaultTimeZoneIdentifier = savedTimeZone.map(TimeZonePresentation.normalizedIdentifier) ?? d.defaultTimeZoneIdentifier
        searchCommandHotKeys = try c.decodeIfPresent([String: LauncherActionShortcut].self, forKey: .searchCommandHotKeys)
        quicklinkHotKeys = try c.decodeIfPresent([String: LauncherActionShortcut].self, forKey: .quicklinkHotKeys)
        calculationHotKeys = try c.decodeIfPresent([String: LauncherActionShortcut].self, forKey: .calculationHotKeys) ?? [:]
        useNumberGroupingSeparator = try c.decodeIfPresent(Bool.self, forKey: .useNumberGroupingSeparator) ?? d.useNumberGroupingSeparator
        brandColor = try c.decodeIfPresent(String.self, forKey: .brandColor) ?? d.brandColor
        appearance = try c.decodeIfPresent(String.self, forKey: .appearance) ?? d.appearance
        showMenuBarIcon = try c.decodeIfPresent(Bool.self, forKey: .showMenuBarIcon) ?? d.showMenuBarIcon
        showDockIcon = try c.decodeIfPresent(Bool.self, forKey: .showDockIcon) ?? d.showDockIcon
        // Existing installations retain their system login-item choice.
        hasInitializedLoginItem = try c.decodeIfPresent(Bool.self, forKey: .hasInitializedLoginItem) ?? true
        liquidGlass = try c.decodeIfPresent(Bool.self, forKey: .liquidGlass) ?? d.liquidGlass
        let savedLanguage = try c.decodeIfPresent(String.self, forKey: .language)
        language = savedLanguage.flatMap(ApplicationLanguage.init(rawValue:)) ?? .system
        hotKeyCode = try c.decodeIfPresent(UInt32.self, forKey: .hotKeyCode) ?? d.hotKeyCode
        hotKeyModifiers = try c.decodeIfPresent(UInt32.self, forKey: .hotKeyModifiers) ?? d.hotKeyModifiers
        hotKeyLabel = try c.decodeIfPresent(String.self, forKey: .hotKeyLabel) ?? d.hotKeyLabel
        clipboardHotKeyCode = try c.decodeIfPresent(UInt32.self, forKey: .clipboardHotKeyCode) ?? d.clipboardHotKeyCode
        clipboardHotKeyModifiers = try c.decodeIfPresent(UInt32.self, forKey: .clipboardHotKeyModifiers) ?? d.clipboardHotKeyModifiers
        clipboardHotKeyLabel = try c.decodeIfPresent(String.self, forKey: .clipboardHotKeyLabel) ?? d.clipboardHotKeyLabel
        revealInFinderHotKey = try c.decodeIfPresent(LauncherActionShortcut.self, forKey: .revealInFinderHotKey) ?? d.revealInFinderHotKey
        copyPathHotKey = try c.decodeIfPresent(LauncherActionShortcut.self, forKey: .copyPathHotKey) ?? d.copyPathHotKey
        localShortcuts = try c.decodeIfPresent([String: LauncherActionShortcut].self, forKey: .localShortcuts) ?? [:]
        aliases = try c.decodeIfPresent([LauncherAlias].self, forKey: .aliases) ?? d.aliases
        // Aliases of Apple shortcuts are no longer searchable.
        aliases.removeAll { $0.kind == "shortcut" }
        applicationHotKeys = try c.decodeIfPresent([String: LauncherActionShortcut].self, forKey: .applicationHotKeys) ?? [:]
        hiddenApplicationPaths = try c.decodeIfPresent(Set<String>.self, forKey: .hiddenApplicationPaths) ?? []
        quicklinks = try c.decodeIfPresent([Quicklink].self, forKey: .quicklinks) ?? d.quicklinks
        commandKeywords = try c.decodeIfPresent([String: String].self, forKey: .commandKeywords) ?? [:]
        disabledBuiltInCommands = try c.decodeIfPresent(Set<String>.self, forKey: .disabledBuiltInCommands) ?? d.disabledBuiltInCommands
        disabledSearchCommands = try c.decodeIfPresent(Set<String>.self, forKey: .disabledSearchCommands) ?? d.disabledSearchCommands
        for command in Self.retiredCommandIDs {
            commandKeywords.removeValue(forKey: command)
            disabledSearchCommands.remove(command)
            searchCommandHotKeys?.removeValue(forKey: command)
        }
        pluginsEnabled = try c.decodeIfPresent(Bool.self, forKey: .pluginsEnabled) ?? d.pluginsEnabled
        pluginHotKeys = try c.decodeIfPresent([String: LauncherActionShortcut].self, forKey: .pluginHotKeys) ?? [:]
        pluginsHotKey = try c.decodeIfPresent(LauncherActionShortcut.self, forKey: .pluginsHotKey) ?? d.pluginsHotKey
        // Move saved legacy defaults without overwriting custom bindings or creating conflicts.
        if revealInFinderHotKey.hasSameKeys(as: .init(code: UInt32(kVK_Return), modifiers: UInt32(cmdKey), label: "")) {
            _ = setShortcut(.reveal, .revealInFinder)
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(folderBackspaceBehavior, forKey: .folderBackspaceBehavior)
        try c.encode(showFilesInRootSearch, forKey: .showFilesInRootSearch)
        try c.encode(launcherWindowMode, forKey: .launcherWindowMode)
        try c.encode(launcherPopToRootBehavior, forKey: .launcherPopToRootBehavior)
        try c.encodeIfPresent(launcherInputSourceID, forKey: .launcherInputSourceID)
        try c.encode(screenshotBeautifySettings.preferredStyle, forKey: .screenshotBeautifySettings)
        try c.encode(screenshotEnabled, forKey: .screenshotEnabled)
        try c.encode(screenshotExportFormat, forKey: .screenshotExportFormat)
        try c.encodeIfPresent(screenshotSaveDirectoryPath, forKey: .screenshotSaveDirectoryPath)
        try c.encode(screenshotDefaultAction, forKey: .screenshotDefaultAction)
        try c.encode(screenshotIncludeWindowShadow, forKey: .screenshotIncludeWindowShadow)
        try c.encode(screenshotIncludeCursor, forKey: .screenshotIncludeCursor)
        try c.encode(screenshotPreviewPosition, forKey: .screenshotPreviewPosition)
        try c.encode(screenshotPreviewPosition.isEnabled, forKey: .screenshotShowPreviewOverlay)
        try c.encode(screenshotPreviewAutoDismissSeconds, forKey: .screenshotPreviewAutoDismissSeconds)
        try c.encode(screenColorFormat, forKey: .screenColorFormat)
        try c.encode(defaultCurrencyCode, forKey: .defaultCurrencyCode)
        try c.encode(defaultTimeZoneIdentifier, forKey: .defaultTimeZoneIdentifier)
        try c.encode(useNumberGroupingSeparator, forKey: .useNumberGroupingSeparator)
        try c.encodeIfPresent(searchCommandHotKeys, forKey: .searchCommandHotKeys)
        try c.encodeIfPresent(quicklinkHotKeys, forKey: .quicklinkHotKeys)
        try c.encode(calculationHotKeys, forKey: .calculationHotKeys)
        try c.encode(brandColor, forKey: .brandColor)
        try c.encode(appearance, forKey: .appearance)
        try c.encode(showMenuBarIcon, forKey: .showMenuBarIcon)
        try c.encode(showDockIcon, forKey: .showDockIcon)
        try c.encode(hasInitializedLoginItem, forKey: .hasInitializedLoginItem)
        try c.encode(liquidGlass, forKey: .liquidGlass)
        try c.encode(language, forKey: .language)
        try c.encode(hotKeyCode, forKey: .hotKeyCode)
        try c.encode(hotKeyModifiers, forKey: .hotKeyModifiers)
        try c.encode(hotKeyLabel, forKey: .hotKeyLabel)
        try c.encode(clipboardHotKeyCode, forKey: .clipboardHotKeyCode)
        try c.encode(clipboardHotKeyModifiers, forKey: .clipboardHotKeyModifiers)
        try c.encode(clipboardHotKeyLabel, forKey: .clipboardHotKeyLabel)
        try c.encode(revealInFinderHotKey, forKey: .revealInFinderHotKey)
        try c.encode(copyPathHotKey, forKey: .copyPathHotKey)
        try c.encode(localShortcuts, forKey: .localShortcuts)
        try c.encode(aliases, forKey: .aliases)
        try c.encode(applicationHotKeys, forKey: .applicationHotKeys)
        try c.encode(hiddenApplicationPaths, forKey: .hiddenApplicationPaths)
        try c.encode(quicklinks, forKey: .quicklinks)
        try c.encode(commandKeywords, forKey: .commandKeywords)
        try c.encode(disabledBuiltInCommands, forKey: .disabledBuiltInCommands)
        try c.encode(disabledSearchCommands, forKey: .disabledSearchCommands)
        try c.encode(pluginsEnabled, forKey: .pluginsEnabled)
        try c.encode(pluginHotKeys, forKey: .pluginHotKeys)
        try c.encodeIfPresent(pluginsHotKey, forKey: .pluginsHotKey)
    }

    static func normalizedApplicationPath(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
    }

    func isAliasEnabled(_ item: LauncherAlias) -> Bool {
        guard !item.alias.isEmpty else { return false }
        switch item.kind {
        case "app": return !isApplicationHidden(path: item.target)
        default: return true
        }
    }

    func hasApplicationAlias(forPath path: String) -> Bool {
        let normalized = Self.normalizedApplicationPath(path)
        return aliases.contains {
            $0.kind == "app" && ($0.target == path || Self.normalizedApplicationPath($0.target) == normalized)
        }
    }

    func applicationHotKey(forPath path: String) -> LauncherActionShortcut? {
        if let direct = applicationHotKeys[path] { return direct }
        let normalized = Self.normalizedApplicationPath(path)
        if let hit = applicationHotKeys[normalized] { return hit }
        return applicationHotKeys.first { Self.normalizedApplicationPath($0.key) == normalized }?.value
    }

    mutating func setApplicationHotKey(_ shortcut: LauncherActionShortcut?, forPath path: String) {
        let normalized = Self.normalizedApplicationPath(path)
        let matchingKeys = applicationHotKeys.keys.filter {
            $0 == path || Self.normalizedApplicationPath($0) == normalized
        }
        for key in matchingKeys {
            applicationHotKeys.removeValue(forKey: key)
        }
        if let shortcut {
            applicationHotKeys[path] = shortcut
        }
    }

    func isApplicationHidden(path: String) -> Bool {
        guard !hiddenApplicationPaths.isEmpty else { return false }
        if hiddenApplicationPaths.contains(path) { return true }
        let normalized = Self.normalizedApplicationPath(path)
        return hiddenApplicationPaths.contains(normalized)
            || hiddenApplicationPaths.contains { Self.normalizedApplicationPath($0) == normalized }
    }

    mutating func hideApplication(path: String) {
        hiddenApplicationPaths.insert(path)
    }

    mutating func unhideApplication(path: String) {
        let normalized = Self.normalizedApplicationPath(path)
        hiddenApplicationPaths = hiddenApplicationPaths.filter {
            $0 != path && Self.normalizedApplicationPath($0) != normalized
        }
    }
}

/// Local launcher actions share the recorder's Carbon representation, without global registration.
struct LauncherActionShortcut: Codable, Equatable, Sendable {
    var code: UInt32
    var modifiers: UInt32
    var label: String

    // The original global slots store a nonoptional code. Missing keys load the factory
    // binding, so an explicitly cleared slot needs a code outside the hardware key range.
    static let unassignedGlobal = Self(code: .max, modifiers: 0, label: "")

    static let revealInFinder = Self(code: UInt32(kVK_ANSI_F), modifiers: UInt32(cmdKey), label: "⌘ F")
    static let copyPath = Self(code: UInt32(kVK_ANSI_C), modifiers: UInt32(optionKey | cmdKey), label: "⌥⌘ C")

    var modifierFlags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        for (carbon, flag) in [(cmdKey, NSEvent.ModifierFlags.command), (optionKey, .option), (controlKey, .control), (shiftKey, .shift)] {
            if modifiers & UInt32(carbon) != 0 { flags.insert(flag) }
        }
        return flags
    }

    func matches(_ event: NSEvent) -> Bool {
        event.type == .keyDown && (UInt32(event.keyCode) == code || (code == 36 && event.keyCode == 76))
            && event.modifierFlags.intersection([.command, .option, .control, .shift]) == modifierFlags
    }
}

struct LauncherAlias: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var alias: String
    var kind: String
    var target: String
    var hotKey: LauncherActionShortcut?
}

extension AskyFeature {
    var enabledKey: WritableKeyPath<SettingsPreferences, Bool> {
        switch self {
        case .screenshot: \.screenshotEnabled
        case .plugins: \.pluginsEnabled
        }
    }
}
