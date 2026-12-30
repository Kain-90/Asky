import LocalStore

/// Settings are rewritten without the removed AI fields. Keep one untouched copy of what was saved before,
/// next to the chat, memory, model and Keychain data that this version leaves in place.
enum LegacyAISettingsBackup {
    private static let prefix = "backup.beforeAIRemoval."

    static func saveIfNeeded(in store: LocalStore) {
        guard store.setting(prefix + "done") == nil else { return }
        for key in [AppSettings.key, SettingsPreferences.key] {
            if let saved = store.setting(key) { store.setSetting(prefix + key, saved) }
        }
        store.setSetting(prefix + "done", "1")
    }
}
