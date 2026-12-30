import AppKit
import Security
import os
import Contracts
import LocalStore
import Search
import ScreenshotCore
import ToolService
import Adapters
import MCPGateway
import MCPLink
import DirectActions
import Router

/// Persisted user settings (non-secret). Secrets stay in Keychain.
struct AppSettings: Codable, Equatable, Sendable {
    static let defaultBuiltinSources: Set<DataSourceID> = [
        .snippets, .quicklinks, .windowManagement, .systemActions, .askySettings,
        .notepad, .launcher
    ]
    static let defaultSafeMCPCapabilities: Set<DataSourceID> = [
        .notepad, .snippets, .quicklinks, .windowManagement, .systemActions, .launcher, .askySettings
    ]
    var mcpEnabled: Bool?
    var mcpCapabilities: Set<DataSourceID>?

    var isMCPEnabled: Bool { mcpEnabled ?? false }
    var resolvedMCPCapabilities: Set<DataSourceID> {
        // Saved selections can still name the removed AI sources.
        (mcpCapabilities ?? Self.defaultSafeMCPCapabilities).subtracting([.memory, .conversations])
    }

    var enabledSources: Set<DataSourceID> = [
        .calendar, .reminders, .notes, .contacts, .chrome, .shortcuts, .messages,
        .snippets, .quicklinks, .windowManagement, .systemActions, .askySettings,
        .notepad, .launcher
    ]
    var fileScopes: [String] = [FileManager.default.homeDirectoryForCurrentUser.path]
    static let legacyDefaultExcludedDirectories = ["Library", ".Trash", "node_modules", ".git"]
    static let v2DefaultExcludedDirectories = [
        "Library", ".Trash", "node_modules", ".git",
        "build", "DerivedData", "dist", "target", "Pods"
    ]
    static let defaultExcludedDirectories = [
        "Library", ".Trash", "node_modules", ".git",
        "build", "DerivedData", "dist", "target", "Pods", "__pycache__",
        "*.tmp", "*.temp",
        "**/tmp/**", "**/temp/**",
        "**/[Cc]ache/**", "**/[Cc]aches/**",
        "**/conductor/workspaces/**"
    ]
    var excludedDirectories: [String] = Self.defaultExcludedDirectories
    /// Excludes files and folders matched by `.gitignore`, `.ignore`, and `.git/info/exclude`; nil (settings saved before this option) means true.
    var respectGitignore: Bool?
    var respectsGitignore: Bool {
        get { respectGitignore ?? true }
        set { respectGitignore = newValue }
    }
    var notesFolders: [NotesFolder] = []
    var chromeBookmarkFolderAccess: Data?
    var clipboardEnabled = true
    var calculatorHistoryRetentionDays: Int?
    var calculatorHistoryRetention: CalculatorHistoryRetention {
        get { calculatorHistoryRetentionDays.flatMap(CalculatorHistoryRetention.init(rawValue:)) ?? .unlimited }
        set { calculatorHistoryRetentionDays = newValue.rawValue }
    }
    var clipboardRetentionHours: Int?
    var clipboardRetention: ClipboardRetention {
        get { clipboardRetentionHours.flatMap(ClipboardRetention.init(rawValue:)) ?? .threeDays }
        set { clipboardRetentionHours = newValue.rawValue }
    }
    var clipboardExcludedApps: [String] = ["com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop",
                                            "com.apple.keychainaccess", "com.apple.Passwords"]
    /// Optional so settings written before terminal selection still decode without resetting.
    var terminalApplicationID: String?
    var terminalWorkingDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path
    /// Token that enters terminal mode; nil (settings saved before this option) means `>`.
    var terminalKeyword: String?
    /// Lets MCP clients search and read public web pages. Older settings leave it on.
    var webSearchEnabled: Bool?
    /// Lets MCP clients read recent SMS/iMessage; nil (settings saved before this option) means off.
    /// Optional so older settings still decode. Also needs Full Disk Access.
    var advisorReadsMessages: Bool?
    /// How many recent days of messages MCP clients may read (3, 7 or 30); nil means the 3-day default.
    var messagesLookbackDays: Int?
    static let key = "app.settings"
    static let messagesLookbackChoices = [3, 7, 30]

    var messagesLookback: Int {
        messagesLookbackDays.flatMap { Self.messagesLookbackChoices.contains($0) ? $0 : nil } ?? 3
    }

    var terminalCommandKeyword: String {
        terminalKeyword.flatMap { LauncherInputState.isValidTerminalKeyword($0) ? $0 : nil }
            ?? LauncherInputState.defaultTerminalKeyword
    }

}

/// Reads settings with a lock-protected revision cache so `@Sendable` policy closures need no main-actor hop or repeated SQLite/JSON work.
struct SettingsReader: Sendable {
    // Allocator reuse can give a newly opened store the address of a closed one.
    private struct Entry: Sendable {
        weak var store: LocalStore?
        let revision: UInt64
        let value: AppSettings
    }
    private static let cache = OSAllocatedUnfairLock<[ObjectIdentifier: Entry]>(initialState: [:])
    let store: LocalStore
    func load() -> AppSettings {
        let key = ObjectIdentifier(store)
        let revision = store.settingsRevision
        if let hit = Self.cache.withLock({ $0[key] }), hit.store === store, hit.revision == revision {
            return hit.value
        }
        let decoded = store.codableSetting(AppSettings.key, as: AppSettings.self) ?? AppSettings()
        Self.cache.withLock {
            if $0.count >= 16 { $0.removeAll() }
            $0[key] = Entry(store: store, revision: revision, value: decoded)
        }
        return decoded
    }
}
