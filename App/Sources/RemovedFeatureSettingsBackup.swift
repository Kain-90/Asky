import LocalStore

/// Settings are rewritten without the fields of removed features. Keep one untouched copy of what was saved
/// before each removal, next to the chat, memory, model, notes, MCP, snippet, script, colour and Keychain data that this version leaves in place.
enum RemovedFeatureSettingsBackup {
    private static let prefixes = ["backup.beforeAIRemoval.", "backup.beforeSlimming.", "backup.beforeSlimming2."]

    static func saveIfNeeded(in store: LocalStore) {
        for prefix in prefixes where store.setting(prefix + "done") == nil {
            for key in [AppSettings.key, SettingsPreferences.key] {
                if let saved = store.setting(key) { store.setSetting(prefix + key, saved) }
            }
            store.setSetting(prefix + "done", "1")
        }
    }
}
