import Contracts
import Foundation

struct LauncherCatalogItem: Identifiable {
    let target: String
    let title: String
    let key: String
    let bindingID = UUID()
    var alias: LauncherAlias?
    var hotKey: LauncherActionShortcut?
    var enabled = true
    private var duplicateSuffix = ""
    var id: String { "app-" + key + duplicateSuffix }
    var aliasID: UUID { alias?.id ?? bindingID }

    init(target: String, title: String? = nil, resolvedPath: String? = nil) {
        self.target = target
        self.title = title ?? AliasDraft.displayName(target)
        key = resolvedPath ?? SettingsPreferences.normalizedApplicationPath(target)
    }

    static func rows(_ installed: [Self], preferences: SettingsPreferences,
                     query: String, resolvedPaths: [String: String]? = nil) -> [Self] {
        // Retain saved targets outside standard installation folders and during refresh failures.
        var targets: [String: Self] = [:]
        for item in installed where targets[item.key] == nil { targets[item.key] = item }
        var saved: [String: [LauncherAlias]] = [:]
        func key(for target: String) -> String {
            if targets[target] != nil { return target }
            let item = Self(target: target, resolvedPath: resolvedPaths.map { $0[target] ?? target })
            if targets[item.key] == nil { targets[item.key] = item }
            return item.key
        }
        for item in preferences.aliases where item.kind == "app" {
            saved[key(for: item.target), default: []].append(item)
        }
        var hotKeys: [String: LauncherActionShortcut] = [:]
        for (path, shortcut) in preferences.applicationHotKeys { hotKeys[key(for: path)] = shortcut }
        let hidden = Set(preferences.hiddenApplicationPaths.map { key(for: $0) })
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var result: [Self] = []
        for var item in targets.values {
            item.enabled = !hidden.contains(item.key)
            // Older configurations may have several separate aliases for the same target.
            let aliases = saved[item.key] ?? []
            for index in 0..<max(1, aliases.count) {
                item.alias = aliases.isEmpty ? nil : aliases[index]
                item.duplicateSuffix = index == 0 ? "" : "-" + aliases[index].id.uuidString
                item.hotKey = hotKeys[item.key]
                if term.isEmpty || item.title.localizedStandardContains(term) || item.target.localizedStandardContains(term)
                    || item.alias?.alias.localizedStandardContains(term) == true
                    || item.hotKey?.label.localizedStandardContains(term) == true
                    || PinyinMatcher.matches(term, in: item.title)
                    || PinyinMatcher.matches(term, in: item.alias?.alias ?? "") {
                    result.append(item)
                }
            }
        }
        return result.sorted {
            let order = $0.title.localizedStandardCompare($1.title)
            return order == .orderedSame ? $0.target < $1.target : order == .orderedAscending
        }
    }

    func setEnabled(_ enabled: Bool, in preferences: inout SettingsPreferences) {
        if enabled { preferences.unhideApplication(path: target) }
        else { preferences.hideApplication(path: target) }
    }

    @MainActor
    func saveAlias(_ raw: String, in app: AppModel) -> Result<String, CommandValidationError> {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.isEmpty, let problem = app.commandCoordinator.aliasProblem(value, excludingAliasID: aliasID) {
            return .failure(.invalid(problem))
        }
        if let index = app.preferences.aliases.firstIndex(where: { $0.id == aliasID }) {
            if value.isEmpty && app.preferences.aliases[index].hotKey == nil {
                app.preferences.aliases.remove(at: index)
            } else {
                app.preferences.aliases[index].alias = value
            }
        } else if !value.isEmpty {
            app.preferences.aliases.append(LauncherAlias(id: aliasID, alias: value, kind: "app", target: target))
        }
        return .success(value)
    }
}
