import Foundation

/// Strictly whitelisted general preferences eligible for cross-device iCloud sync.
/// Machine-local paths (`terminalWorkingDirectory`, `fileScopes`, `excludedDirectories`,
/// `generatedFilesDirectory`, `screenshotSaveDirectoryPath`, `notesFolders`,
/// `chromeBookmarkFolderAccess`), window geometry, OS permissions, clipboard history,
/// and Keychain secrets are intentionally excluded.
public struct SyncedGeneralSettingsPayload: Codable, Equatable, Sendable {
    // Appearance & language
    public var appearance: String?
    public var brandColor: String?
    public var liquidGlass: Bool?
    public var languageRaw: String?

    // Launcher general behavior
    public var launcherWindowModeRaw: String?
    public var launcherPopToRootBehaviorRaw: String?
    public var showFilesInRootSearch: Bool?
    public var folderBackspaceBehaviorRaw: String?
    public var defaultCurrencyCode: String?
    public var defaultTimeZoneIdentifier: String?
    public var useNumberGroupingSeparator: Bool?
    public var screenColorFormatRaw: String?
    public var browserSearchEnabled: Bool?
    public var colorPickerEnabled: Bool?
    public var contactsEnabled: Bool?


    // Retention settings
    public var calculatorHistoryRetentionDays: Int?
    public var clipboardRetentionHours: Int?

    // Clipboard switches & exclusion list (never clipboard history)
    public var clipboardEnabled: Bool?
    public var clipboardExcludedApps: [String]?

    // Snippets & Notepad feature switches
    public var snippetsEnabled: Bool?
    public var snippetAutoExpandEnabled: Bool?
    public var snippetLayoutSettings: [String: String]?
    public var notepadEnabled: Bool?
    public var showNotepadMenuBarIcon: Bool?

    public var updatedAt: Date

    public init(
        appearance: String? = nil,
        brandColor: String? = nil,
        liquidGlass: Bool? = nil,
        languageRaw: String? = nil,
        launcherWindowModeRaw: String? = nil,
        launcherPopToRootBehaviorRaw: String? = nil,
        showFilesInRootSearch: Bool? = nil,
        folderBackspaceBehaviorRaw: String? = nil,
        defaultCurrencyCode: String? = nil,
        defaultTimeZoneIdentifier: String? = nil,
        useNumberGroupingSeparator: Bool? = nil,
        screenColorFormatRaw: String? = nil,
        browserSearchEnabled: Bool? = nil,
        colorPickerEnabled: Bool? = nil,
        contactsEnabled: Bool? = nil,
        calculatorHistoryRetentionDays: Int? = nil,
        clipboardRetentionHours: Int? = nil,
        clipboardEnabled: Bool? = nil,
        clipboardExcludedApps: [String]? = nil,
        snippetsEnabled: Bool? = nil,
        snippetAutoExpandEnabled: Bool? = nil,
        snippetLayoutSettings: [String: String]? = nil,
        notepadEnabled: Bool? = nil,
        showNotepadMenuBarIcon: Bool? = nil,
        updatedAt: Date = Date()
    ) {
        self.appearance = appearance
        self.brandColor = brandColor
        self.liquidGlass = liquidGlass
        self.languageRaw = languageRaw
        self.launcherWindowModeRaw = launcherWindowModeRaw
        self.launcherPopToRootBehaviorRaw = launcherPopToRootBehaviorRaw
        self.showFilesInRootSearch = showFilesInRootSearch
        self.folderBackspaceBehaviorRaw = folderBackspaceBehaviorRaw
        self.defaultCurrencyCode = defaultCurrencyCode
        self.defaultTimeZoneIdentifier = defaultTimeZoneIdentifier
        self.useNumberGroupingSeparator = useNumberGroupingSeparator
        self.screenColorFormatRaw = screenColorFormatRaw
        self.browserSearchEnabled = browserSearchEnabled
        self.colorPickerEnabled = colorPickerEnabled
        self.contactsEnabled = contactsEnabled
        self.calculatorHistoryRetentionDays = calculatorHistoryRetentionDays
        self.clipboardRetentionHours = clipboardRetentionHours
        self.clipboardEnabled = clipboardEnabled
        self.clipboardExcludedApps = clipboardExcludedApps
        self.snippetsEnabled = snippetsEnabled
        self.snippetAutoExpandEnabled = snippetAutoExpandEnabled
        self.snippetLayoutSettings = snippetLayoutSettings
        self.notepadEnabled = notepadEnabled
        self.showNotepadMenuBarIcon = showNotepadMenuBarIcon
        self.updatedAt = updatedAt
    }

    public var sanitized: SyncedGeneralSettingsPayload {
        var copy = self
        return copy
    }

    /// Deterministic SHA-256 hash over all whitelisted setting values (excluding `updatedAt`).
    public func canonicalContentHash() -> String {
        var normalized = self.sanitized
        normalized.updatedAt = Date(timeIntervalSince1970: 0)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = (try? encoder.encode(normalized)) ?? Data()
        return CloudSyncHasher.sha256Hex(data)
    }
}

/// Host bridge implemented by the App layer to export and apply whitelisted general settings.
public protocol CloudSyncSettingsBridge: Sendable {
    func exportWhitelistedSettings() async -> SyncedGeneralSettingsPayload?
    func applyWhitelistedSettings(_ payload: SyncedGeneralSettingsPayload) async throws
}
