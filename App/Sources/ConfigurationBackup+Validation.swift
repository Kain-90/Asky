import Contracts
import Foundation
import ToolService
import DirectActions

extension ConfigurationBackupCodec {
    private static let maxCollectionCount = 2_000

    static func validateCollectionCount(_ count: Int, field: String) throws {
        guard count <= maxCollectionCount else {
            throw ConfigurationBackupError.invalidValue(field)
        }
    }

    static func validateQuicklinks(_ links: [Quicklink]) throws {
        let quicklinkProbe = QuicklinkContext(
            query: "query",
            clipboard: "clipboard",
            date: Date(timeIntervalSince1970: 1_700_000_000),
            timeZone: TimeZone(secondsFromGMT: 0) ?? .current,
            homeDirectory: "/Users/asky"
        )
        try validateCollectionCount(links.count, field: "preferences.quicklinks")
        for quicklink in links {
            try validateShortString(quicklink.name, field: "preferences.quicklinks.name", allowEmpty: false)
            try validateBoundedSingleLine(quicklink.template, field: "preferences.quicklinks.template", maxLength: maxPathLength, allowEmpty: false)
            guard case .success(let resolution) = Quicklink.resolve(template: quicklink.template, context: quicklinkProbe) else {
                throw ConfigurationBackupError.invalidValue("preferences.quicklinks.template")
            }
            if let components = URLComponents(url: resolution.url, resolvingAgainstBaseURL: false),
               components.user != nil || components.password != nil {
                throw ConfigurationBackupError.invalidValue("preferences.quicklinks.template")
            }
            if let keyword = quicklink.keyword {
                try validateShortString(keyword, field: "preferences.quicklinks.keyword", allowEmpty: false)
                guard !keyword.contains(where: \.isWhitespace) else {
                    throw ConfigurationBackupError.invalidValue("preferences.quicklinks.keyword")
                }
            }
            if let tag = quicklink.tag {
                try validateShortString(tag, field: "preferences.quicklinks.tag", allowEmpty: false)
            }
            if let symbol = quicklink.iconSymbol, !QuicklinkIconCatalog.symbols.contains(symbol) {
                throw ConfigurationBackupError.invalidValue("preferences.quicklinks.iconSymbol")
            }
            if let appPath = quicklink.applicationPath {
                try validateSafePath(appPath, field: "preferences.quicklinks.applicationPath")
            }
        }
    }

    static func validateSnippets(_ snippets: [Snippet]) throws {
        try validateCollectionCount(snippets.count, field: "snippets")
        var seenIDs: Set<String> = []
        var seenKeywords: Set<String> = []
        for snippet in snippets {
            try validateShortString(snippet.id, field: "snippets.id", allowEmpty: false)
            guard seenIDs.insert(snippet.id).inserted else {
                throw ConfigurationBackupError.invalidValue("snippets.id")
            }
            try validateShortString(snippet.name, field: "snippets.name", allowEmpty: false)
            try validateContentString(snippet.content, field: "snippets.content")
            for (key, value) in snippet.attributes ?? [:] {
                guard key.hasPrefix("extra."), key.count <= 128 else {
                    throw ConfigurationBackupError.invalidValue("snippets.attributes")
                }
                try validateContentString(value, field: "snippets.attributes")
            }
            let normalizedKeyword = snippet.normalizedKeyword
            if !normalizedKeyword.isEmpty {
                guard !normalizedKeyword.contains(where: \.isWhitespace),
                      normalizedKeyword.count <= SnippetKeywordBuffer.maxAllowedLength else {
                    throw ConfigurationBackupError.invalidValue("snippets.keyword")
                }
                guard seenKeywords.insert(normalizedKeyword).inserted else {
                    throw ConfigurationBackupError.invalidValue("snippets.keyword")
                }
            }
        }
    }

    static func validateApplicationSelections(_ backup: AskyConfigurationBackup) throws {
        if let browser = backup.webSearchBrowserID {
            try validateShortString(browser, field: "webSearchBrowserID", allowEmpty: true)
        }
    }

    static func validateCommandShortcut(_ shortcut: LauncherActionShortcut, _ field: String) throws {
        guard (shortcut.code <= 127 && !shortcut.modifierFlags.isEmpty)
                || DoubleTapModifier(keyCode: shortcut.code, modifiers: shortcut.modifiers) != nil else {
            throw ConfigurationBackupError.invalidValue(field + ".shortcut")
        }
        try validateShortString(shortcut.label, field: field + ".label", allowEmpty: false)
    }

    static func validateShortcutPreferences(_ preferences: SettingsPreferences) throws {
        try validateShortString(preferences.hotKeyLabel, field: "preferences.hotKeyLabel",
                                allowEmpty: preferences.launcherHotKey == .unassignedGlobal)
        try validateShortString(preferences.clipboardHotKeyLabel, field: "preferences.clipboardHotKeyLabel",
                                allowEmpty: preferences.clipboardHotKey == .unassignedGlobal)
        try validateShortString(preferences.revealInFinderHotKey.label, field: "preferences.revealInFinderHotKey.label",
                                allowEmpty: preferences.revealInFinderHotKey == .unassignedGlobal)
        try validateShortString(preferences.copyPathHotKey.label, field: "preferences.copyPathHotKey.label",
                                allowEmpty: preferences.copyPathHotKey == .unassignedGlobal)
        try validateCollectionCount(preferences.pluginHotKeys.count, field: "preferences.pluginHotKeys")
        for (id, shortcut) in preferences.pluginHotKeys {
            try validateShortString(id, field: "preferences.pluginHotKeys.key", allowEmpty: false)
            let parts = id.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty }),
                  shortcut.code <= 127, !shortcut.modifierFlags.isEmpty else {
                throw ConfigurationBackupError.invalidValue("preferences.pluginHotKeys")
            }
            try validateShortString(shortcut.label, field: "preferences.pluginHotKeys.label", allowEmpty: false)
        }
        for (id, shortcut) in preferences.searchCommandHotKeys ?? [:] {
            guard PanelCommand.keywordCommands.contains(where: { $0.id == id }) else {
                throw ConfigurationBackupError.invalidValue("preferences.searchCommandHotKeys.key")
            }
            try validateCommandShortcut(shortcut, "preferences.searchCommandHotKeys")
        }
        if let shortcut = preferences.terminalHotKey {
            try validateCommandShortcut(shortcut, "preferences.terminalHotKey")
        }
        let linkIDs = Set(preferences.quicklinks.map { $0.id.uuidString })
        for (id, shortcut) in preferences.quicklinkHotKeys ?? [:] {
            guard linkIDs.contains(id) else {
                throw ConfigurationBackupError.invalidValue("preferences.quicklinkHotKeys.key")
            }
            try validateCommandShortcut(shortcut, "preferences.quicklinkHotKeys")
        }
        for (id, shortcut) in preferences.calculationHotKeys {
            try validateShortString(id, field: "preferences.calculationHotKeys.key", allowEmpty: false)
            try validateShortString(shortcut.label, field: "preferences.calculationHotKeys.label", allowEmpty: false)
        }
        if let menuSearchHotKey = preferences.menuSearchHotKey {
            try validateShortString(menuSearchHotKey.label, field: "preferences.menuSearchHotKey.label", allowEmpty: false)
        }
        if let shortcut = preferences.snippetCreateHotKey {
            try validateShortString(shortcut.label, field: "preferences.snippetCreateHotKey.label", allowEmpty: false)
        }
        if let shortcut = preferences.snippetManageHotKey {
            try validateShortString(shortcut.label, field: "preferences.snippetManageHotKey.label", allowEmpty: false)
        }
        if let snippetsHotKey = preferences.snippetsHotKey {
            try validateShortString(snippetsHotKey.label, field: "preferences.snippetsHotKey.label", allowEmpty: false)
        }
        if let pluginsHotKey = preferences.pluginsHotKey {
            guard pluginsHotKey.code <= 127, !pluginsHotKey.modifierFlags.isEmpty else {
                throw ConfigurationBackupError.invalidValue("preferences.pluginsHotKey")
            }
            try validateShortString(pluginsHotKey.label, field: "preferences.pluginsHotKey.label", allowEmpty: false)
        }

        try validateCollectionCount(preferences.localShortcuts.count, field: "preferences.localShortcuts")
        for (key, shortcut) in preferences.localShortcuts {
            try validateShortString(key, field: "preferences.localShortcuts.key", allowEmpty: false)
            try validateShortString(shortcut.label, field: "preferences.localShortcuts.label",
                                    allowEmpty: shortcut == .unassignedGlobal)
        }
    }
}
