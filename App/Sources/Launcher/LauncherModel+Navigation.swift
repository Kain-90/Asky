import AppKit
import Contracts
import DirectActions
import LocalStore
import Router
import ScreenshotCore
import Search
import ToolService

/// Normalize once per query rather than once per command and alias.
struct BuiltInCommandMatcher {
    private let trimmed: String
    private let lower: String
    private let isASCII: Bool
    private let length: Int
    private let words: [Substring]
    private let compact: String

    init(_ query: String) {
        trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        lower = trimmed.lowercased()
        isASCII = trimmed.utf8.count == trimmed.utf16.count
        length = trimmed.count
        words = isASCII ? Self.splitWords(lower) : []
        compact = isASCII ? Self.compactASCII(lower) : ""
    }

    static func matches(query: String, in aliases: [String], minASCIILength: Int = 3) -> Bool {
        Self(query).matches(in: aliases, minASCIILength: minASCIILength)
    }

    func matches(in aliases: [String], minASCIILength: Int = 3) -> Bool {
        guard length >= 2 else { return false }
        return aliases.contains { alias in
            if alias.caseInsensitiveCompare(trimmed) == .orderedSame { return true }
            if !isASCII { return alias.localizedStandardContains(trimmed) }
            guard compact.utf8.count >= minASCIILength else { return false }
            let aliasLower = alias.lowercased()
            if aliasLower.hasPrefix(lower) { return true }
            guard let first = lower.first, first.isLetter || first.isNumber else { return false }
            // Multiple query words may share an alias word, so only bound a single token.
            if words.count == 1, compact.utf8.count > aliasLower.utf8.count { return false }
            let aliasWords = Self.splitWords(aliasLower)
            if words.count > 1 {
                return words.allSatisfy { qWord in
                    aliasWords.contains { $0.hasPrefix(qWord) }
                }
            }
            if let qWord = words.first, aliasWords.contains(where: { $0.hasPrefix(qWord) }) {
                return true
            }
            return Self.compactASCII(aliasLower).hasPrefix(compact)
        }
    }

    func matchesKeywordPrefix(_ keyword: String, minASCIILength: Int = 3) -> Bool {
        guard !keyword.isEmpty, isASCII, length >= minASCIILength else { return false }
        return keyword.lowercased().hasPrefix(lower)
    }

    private static func splitWords(_ text: String) -> [Substring] {
        text.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
    }

    private static func compactASCII(_ text: String) -> String {
        String(text.filter { $0.isLetter || $0.isNumber })
    }
}

extension LauncherModel {
    static let preparedSearchCommands: [(id: String, rawTitle: String, localizedTitle: String, rawPinyin: PinyinCandidate?, localizedPinyin: PinyinCandidate?)] = AppModel.searchCommands.map { command in
        let localized = L10n.text(command.1)
        return (command.0, command.1, localized, PinyinCandidate(command.1), localized == command.1 ? nil : PinyinCandidate(localized))
    }

    private static let quicklinkAliasPinyin = AppModel.quicklinkCreateAliases.compactMap { PinyinCandidate($0) }

    static let legacyHistoryTitles = ["计算历史", L10n.text("计算历史")]

    static let defaultExpandedAppLimit = 8

    func move(_ delta: Int) {
        if isActionsMenuPresented {
            let count = filteredSecondaryActions.count
            if let next = MenuSelectionNavigation.clampedIndex(current: actionSelection, count: count, delta: delta),
               next != actionSelection {
                actionSelection = next
                actionNavigation.revealFromKeyboard(next)
            }
            return
        }
        guard !results.isEmpty else { return }
        if let sections = groupedResultSections {
            let order = sections.groups.flatMap(\.indices)
            guard let position = order.firstIndex(of: selection),
                  let next = MenuSelectionNavigation.clampedIndex(current: position, count: order.count, delta: delta),
                  next != position else { return }
            selection = order[next]
        } else if let next = MenuSelectionNavigation.clampedIndex(current: selection, count: results.count, delta: delta),
                  next != selection {
            selection = next
        }
    }

    func toggleTypeMenu() {
        guard showsFileTypeFilter else { return }
        if typeMenu.isPresented { typeMenu.close(); return }
        closeActionsMenu()
        typeMenu.open(LauncherFileType.allCases, selected: fileType)
    }

    func selectFileType(_ type: LauncherFileType) {
        guard showsFileTypeFilter, type != fileType else { return }
        fileType = type
        batches = []
        if filter == .files { configureProviders() }
        update()
    }

    func setFilter(_ value: LauncherFilter, query: String? = nil) {
        typeMenu.close()
        tagMenu.close()
        fileType = .all
        let text = query ?? inputText
        isClipboardScope = false
        clipboardScopeText = ""
        quicklinkScope = nil
        quicklinkText = ""
        pluginScope = nil
        pluginText = ""
        folderStack = []
        folderText = ""
        lastSearchedFolder = nil
        if value != filter { filterOpenedDirectly = false }
        if value != filter { selectedTags.removeAll() }
        filter = value
        filterText = text
        if value == .all { inputState.replaceRawQuery(text, keywords: app.keywords) }
        if value != .all { inputState.leaveCommand() }
        rebuildProviders()
        batches = []
        update()
    }

    func enterLauncherFilter(_ category: LauncherFilter, directly: Bool = false, query: String = "") {
        reset(preservingPresentation: true)
        setFilter(category, query: query)
        filterOpenedDirectly = directly
    }

    func enterClipboardScope(query: String) {
        isClipboardScope = true
        clipboardScopeText = query
        inputState.replaceRawQuery("", keywords: app.keywords)
        update()
        onEnterClipboard(query)
    }

    /// Category prefixes are parsed only at the root, never inside another mode or folder.
    func enterCategoryCommand(_ value: String) -> Bool {
        guard !isClipboardScope, quicklinkScope == nil, pluginScope == nil, filter == .all, folderScope == nil, !inputState.hasScope,
              let separator = value.firstIndex(where: \.isWhitespace) else { return false }
        let token = String(value[..<separator])
        guard !token.isEmpty else { return false }
        let remainder = String(value[value.index(after: separator)...])
        if app.isSearchCommandEnabled("clipboard"),
           app.commandKeyword("clipboard").caseInsensitiveCompare(token) == .orderedSame {
            enterClipboardScope(query: remainder)
            return true
        }
        guard let command = LauncherFilter.commands.first(where: {
            app.isSearchCommandEnabled($0.0) && app.commandKeyword($0.0).caseInsensitiveCompare(token) == .orderedSame
        }), let category = LauncherFilter(commandID: command.0) else { return false }
        setFilter(category, query: remainder)
        return true
    }

    /// Clear search text in place. Arguments, folders and plugin pages own their navigation.
    private var clearsQueryOnEscape: Bool {
        if !hasScope { return true }
        return filter != .all && folderScope == nil && isDirectFilterSession
    }

    func handleEscape() {
        if !inputText.isEmpty && clearsQueryOnEscape {
            inputText = ""
        } else if hasScope {
            leaveCommand()
        } else {
            onHide()
        }
    }

    func leaveCommand() {
        if let pluginUI, (pluginUI.page?.depth ?? 0) > 0 {
            pluginUI.send("back")
            return
        }
        guard hasScope else { return }
        if isClipboardScope {
            isClipboardScope = false
            clipboardScopeText = ""
            onLeaveClipboard()
            update()
            return
        }
        if quicklinkScope != nil {
            let text = quicklinkText
            quicklinkScope = nil
            quicklinkText = ""
            inputState.replaceRawQuery(text, keywords: app.keywords)
            update()
            return
        }
        if pluginScope != nil {
            let text = pluginText
            pluginScope = nil
            pluginText = ""
            inputState.replaceRawQuery(text, keywords: app.keywords)
            update()
            return
        }
        if showsFileTypeFilter && fileType != .all {
            selectFileType(.all)
            return
        }
        if let previous = folderStack.popLast() {
            folderText = folderStack.isEmpty ? "" : previous.previousText
            update()
            return
        }
        if filter != .all {
            setFilter(.all)
            return
        }
        inputState.leaveCommand()
        update()
    }

    func navigateBack() {
        guard showsBackButton else { return }
        typeMenu.close()
        closeActionsMenu()
        if isClipboardScope || pluginScope != nil {
            leaveCommand()
        } else if let previous = folderStack.popLast() {
            if folderStack.isEmpty && filter == .all { fileType = .all }
            folderText = folderStack.isEmpty ? "" : previous.previousText
            update()
        } else if filter != .all {
            setFilter(.all, query: clearsQueryOnEscape ? "" : nil)
        } else {
            inputState.replaceRawQuery("", keywords: app.keywords)
            update()
        }
        if let mainField = typeMenu.mainField, let window = mainField.window {
            window.makeFirstResponder(mainField)
            if let editor = mainField.currentEditor() as? NSTextView {
                editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
            }
        }
    }

    func backspaceOnEmptyInput() -> Bool {
        if isClipboardScope {
            guard clipboardScopeText.isEmpty else { return false }
            leaveCommand()
            return true
        }
        if quicklinkScope != nil {
            guard quicklinkText.isEmpty else { return false }
            leaveCommand()
            return true
        }
        if pluginScope != nil {
            guard pluginText.isEmpty else { return false }
            leaveCommand()
            return true
        }
        if showsFileTypeFilter && fileType != .all && inputText.isEmpty {
            selectFileType(.all)
            return true
        }
        if folderScope != nil {
            guard folderText.isEmpty else { return false }
            if app.preferences.folderBackspaceBehavior == .exitNavigation {
                folderStack = []
                folderText = ""
                filterText = ""
                inputState.replaceRawQuery("", keywords: app.keywords)
                update()
            } else {
                leaveCommand()
            }
            return true
        }
        if filter != .all {
            guard inputText.isEmpty else { return false }
            leaveCommand()
            return true
        }
        guard inputState.backspaceOnEmptyText() else { return false }
        update()
        return true
    }

    @discardableResult
    func enterSelectedFolder() -> Bool {
        guard !isActionsMenuPresented, results.indices.contains(selection) else { return false }
        let result = results[selection]
        guard result.source == .file, result.target.kind != Self.fileSearchKind,
              let folder = ToolService.launcherFolder(at: result.target.identifier) else { return false }
        folderStack.append((folder, inputText))
        folderText = ""
        update()
        return true
    }

    var canEnterSelectedFolder: Bool {
        guard results.indices.contains(selection),
              results[selection].source == .file,
              results[selection].target.kind != Self.fileSearchKind else { return false }
        return ToolService.launcherFolder(at: results[selection].target.identifier) != nil
    }

    func isExactTrigger(_ result: SearchResult, query: String) -> Bool {
        guard result.source == .keyword else { return false }
        let id = result.target.identifier
        let trigger: String?
        switch result.target.kind {
        case "keyword-match", "quicklink-keyword-match", "launcher-alias": return true
        case "search-command": trigger = app.commandKeyword(id)
        case "plugin-command": trigger = pluginCommands.first { $0.id == id }?.command.keyword
        case "quick-action": trigger = keyword(for: result)
        default: return false
        }
        return trigger?.caseInsensitiveCompare(query) == .orderedSame
    }

    func keyword(for result: SearchResult) -> String? {
        guard result.source == .keyword else { return nil }
        if result.target.kind == "search-command",
           AppModel.quicklinkCommandIDs.contains(result.target.identifier) {
            let keyword = app.commandKeyword(result.target.identifier)
            return keyword.isEmpty ? nil : keyword
        }
        if Self.isQuicklinkKind(result.target.kind) {
            return quicklink(for: result)?.normalizedKeyword
        }
        if result.target.kind == "keyword-match" {
            return KeywordCommand.builtIn.first { $0.url(for: "")?.absoluteString == result.target.identifier }?.keyword
        }
        if let command = commandInput?.command {
            return KeywordCommand.builtIn.first { $0.urlTemplate == command.urlTemplate }?.keyword
        }
        return KeywordCommand.builtIn.first {
            $0.url(for: query.trimmingCharacters(in: .whitespacesAndNewlines))?.absoluteString == result.target.identifier
        }?.keyword
    }

    /// Active user-facing trigger keyword or alias rendered as a filled tag on Launcher result rows.
    /// Distinct from `keyword(for:)`, which preserves canonical built-in IDs for brand artwork lookup.
    func commandTag(for result: SearchResult) -> String? {
        let kind = result.target.kind
        let id = result.target.identifier
        if kind == "quicklink-expanded" { return nil }
        if kind == "launcher-alias" {
            return result.title.isEmpty ? nil : result.title
        }
        if result.source == .app {
            let alias = configuredAlias(for: result) ?? ""
            return alias.isEmpty ? nil : alias
        }
        if kind == "search-command" {
            let trigger = app.commandKeyword(id)
            return trigger.isEmpty ? nil : trigger
        }
        if kind == Self.fileSearchKind {
            let trigger = app.commandKeyword("files")
            return trigger.isEmpty ? nil : trigger
        }
        if Self.isQuicklinkKind(kind) {
            let trigger = quicklink(for: result)?.normalizedKeyword ?? ""
            return trigger.isEmpty ? nil : trigger
        }
        if kind == "plugin-command" {
            let trigger = pluginCommands.first { $0.id == id }?.command.keyword ?? ""
            return trigger.isEmpty ? nil : trigger
        }
        if result.source == .keyword {
            if kind == "keyword-match",
               let active = app.keywords.commands.first(where: { $0.url(for: "")?.absoluteString == id })?.keyword,
               !active.isEmpty {
                return active
            }
            if let command = commandInput?.command, !command.keyword.isEmpty {
                return command.keyword
            }
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            if let active = app.keywords.commands.first(where: { $0.url(for: trimmed)?.absoluteString == id })?.keyword,
               !active.isEmpty {
                return active
            }
            return keyword(for: result)
        }
        return nil
    }

    func matchSearchCommands(for trimmed: String, pinyinQuery: [UInt8]?) -> [SearchResult] {
        var exactMatches: [SearchResult] = []
        var exactTitleMatches: [SearchResult] = []
        var nameMatches: [SearchResult] = []
        let matcher = BuiltInCommandMatcher(trimmed)
        for command in Self.preparedSearchCommands where app.isSearchCommandEnabled(command.id) {
            let keyword = app.commandKeyword(command.id)
            let exact = !trimmed.isEmpty && keyword.caseInsensitiveCompare(trimmed) == .orderedSame
            let isCategory = command.id == AppModel.quicklinkCreate.0 || LauncherFilter(commandID: command.id) != nil
                || ["clipboard", "link"].contains(command.id) || ScreenshotCommand(rawValue: command.id) != nil
            var exactTitle = false
            var categoryName = false
            if isCategory && !trimmed.isEmpty {
                if command.rawTitle.caseInsensitiveCompare(trimmed) == .orderedSame
                    || command.localizedTitle.caseInsensitiveCompare(trimmed) == .orderedSame
                    || (command.id == "calculatorHistory" && Self.legacyHistoryTitles.contains { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
                    exactTitle = true
                    categoryName = true
                } else if command.rawTitle.localizedStandardContains(trimmed)
                    || command.localizedTitle.localizedStandardContains(trimmed)
                    || matcher.matchesKeywordPrefix(keyword)
                    || matchesBuiltInCommandAlias(id: command.id, matcher: matcher) {
                    categoryName = true
                } else if let pinyinQuery {
                    if let rawPinyin = command.rawPinyin,
                       PinyinMatcher.matchesCommandName(queryBytes: pinyinQuery, in: rawPinyin) {
                        categoryName = true
                    } else if command.id == AppModel.quicklinkCreate.0, Self.quicklinkAliasPinyin.contains(where: {
                        PinyinMatcher.matchesCommandName(queryBytes: pinyinQuery, in: $0)
                    }) {
                        categoryName = true
                    } else if let localizedPinyin = command.localizedPinyin,
                              PinyinMatcher.matchesCommandName(queryBytes: pinyinQuery, in: localizedPinyin) {
                        categoryName = true
                    }
                }
            }
            guard exact || categoryName else { continue }
            let result = SearchResult(source: .keyword, target: TargetRef(kind: "search-command", identifier: command.id),
                                      title: command.localizedTitle, actions: [.open], score: 100)
            if exact { exactMatches.append(result) }
            else if exactTitle { exactTitleMatches.append(result) }
            else { nameMatches.append(result) }
        }
        return exactMatches + exactTitleMatches + nameMatches
    }

    private func matchesBuiltInCommandAlias(id: String, matcher: BuiltInCommandMatcher) -> Bool {
        let aliases: [String] = switch id {
        case "screenshotArea":
            ["screenshot", "capture", "snip", "截屏", "区域截图", "窗口截图"]
        case "screenshotFullScreen":
            ["full screenshot", "fullscreen", "screen capture", "全屏", "截全屏"]
        case "screenshotScroll":
            ["scroll screenshot", "long screenshot", "scrolling capture", "长截图", "截长图", "滚动截图"]
        case "screenshotOCR":
            ["ocr", "text recognition", "extract text", "文字识别", "识别文字", "取字"]
        case "screenshotPin":
            ["pin", "pin image", "float", "贴图", "置顶图片"]
        case "link", "quickLinks", AppModel.quicklinkCreate.0:
            AppModel.commandAliases(for: id)
        case "clipboard":
            ["clipboard", "clipboard history", "search clipboard"]
        case "plugins":
            ["plugin", "plugins", "search plugins"]
        case "calculator":
            ["calculator", "calculation"]
        case "conversion":
            ["conversion", "conversions", "unit conversion", "units"]
        case "currency":
            ["currency", "exchange rate", "forex"]
        case "calculatorHistory":
            ["calculator", "calculation history", "conversion history"]
        case "files":
            ["files", "search files"]
        case "applications":
            ["applications", "apps", "search apps"]
        default:
            []
        }
        return matcher.matches(in: aliases)
    }

    func executeSearchCommand(_ r: SearchResult) {
        recordSearchCommandUsage(commandID: r.target.identifier, title: r.title)
        guard AppModel.searchCommands.contains(where: { $0.0 == r.target.identifier }),
              app.isSearchCommandEnabled(r.target.identifier) else { return }
        if r.target.identifier == AppModel.quicklinkCreate.0 {
            activeForm = .quicklink(QuicklinkForm(direct: false))
            return
        }
        if r.target.identifier == "clipboard" {
            enterClipboardScope(query: pendingCommandArgument)
            return
        }
        if let screenshotCommand = ScreenshotCommand(rawValue: r.target.identifier) {
            onHide()
            onExecuteScreenshot?(screenshotCommand, true)
            return
        }
        if let category = LauncherFilter(commandID: r.target.identifier) {
            setFilter(category, query: pendingCommandArgument)
            return
        }
        enterScopedCommand(r.target.identifier, query: pendingCommandArgument)
    }

    /// Use the selected identity, since multiple commands can share their typed prefix.
    func enterScopedCommand(_ id: String, query: String) {
        switch id {
        case "link": inputState.enterLinks(query)
        default:
            guard let preset = KeywordCommand.builtIn.first(where: { $0.keyword == id }),
                  let command = app.keywords.commands.first(where: { $0.urlTemplate == preset.urlTemplate }) else { return }
            inputState.enterWebsite(command, query: query)
        }
        update()
    }

    func defaultBuiltInSearchCommands() -> [SearchResult] {
        return AppModel.searchCommands.compactMap { command in
            guard app.isSearchCommandEnabled(command.0) else { return nil }
            return SearchResult(
                source: .keyword,
                target: TargetRef(kind: "search-command", identifier: command.0),
                title: L10n.text(command.1),
                actions: [.open],
                score: 50
            )
        }
    }

    func populateDefaultExpandedResults() {
        isShowingDefaultExpandedResults = true
        batches = []
        isSearching = false
        remainingSearchProviders = 0
        if searchProviders == nil {
            if let cachedApps = apps.cachedDefaultResults(limit: Self.defaultExpandedAppLimit) {
                let feed = buildDefaultExpandedFeed(loadedApps: cachedApps)
                defaultExpandedSectionOverrides = feed.sectionOverrides
                direct = feed.results
                publish()
            } else {
                let initialFeed = buildDefaultExpandedFeed(loadedApps: nil)
                defaultExpandedSectionOverrides = initialFeed.sectionOverrides
                direct = initialFeed.results
                publish()
                let appsProvider = apps
                let revision = inputRevision
                defaultAppsTask = Task { [weak self] in
                    let loadedApps = await appsProvider.defaultResults(limit: Self.defaultExpandedAppLimit)
                    guard !Task.isCancelled, let self,
                          revision == self.inputRevision,
                          self.isShowingDefaultExpandedResults,
                          self.launcherWindowMode == .expanded,
                          self.filter == .all, !self.hasScope,
                          self.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                    let feed = self.buildDefaultExpandedFeed(loadedApps: loadedApps)
                    self.defaultExpandedSectionOverrides = feed.sectionOverrides
                    self.direct = feed.results
                    self.publish()
                }
            }
        } else {
            defaultExpandedSectionOverrides = [:]
            direct = defaultBuiltInSearchCommands()
            publish()
        }
    }

    func searchFolder(_ folder: URL) {
        let text = folderText
        let type = fileType
        let excluded = app.settings.excludedDirectories
        let respectGitignore = app.settings.respectsGitignore
        let revision = inputRevision
        lastSearchedFolder = folder
        batches = []
        isSearching = true
        remainingSearchProviders = 1
        // Rows from the previous query must not stay actionable while the replacement folder query is still debouncing.
        direct = []
        publish()
        searchTask = Task { [weak self] in
            do {
                if !text.isEmpty { try await Task.sleep(for: .milliseconds(60)) }
                let rows = try await ToolService.searchLauncherFolder(
                    folder,
                    query: text,
                    excluded: excluded,
                    respectGitignore: respectGitignore,
                    type: type
                )
                guard let self, !Task.isCancelled, revision == self.inputRevision,
                      self.folderScope == folder, self.folderText == text else { return }
                self.direct = rows
                self.isSearching = false
                self.remainingSearchProviders = 0
                self.publish()
            } catch {
                guard let self, !Task.isCancelled, revision == self.inputRevision else { return }
                self.isSearching = false
                self.remainingSearchProviders = 0
                self.status = L10n.text("无法读取文件夹，请检查访问权限或文件夹是否已移动。")
                self.publish()
            }
        }
    }

    func retainedBatches(for query: String) -> [SearchBatch] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedQuery = FuzzyMatch.normalize(text)
        guard !normalizedQuery.isEmpty else { return [] }
        let pinyinQuery = PinyinMatcher.normalizeQuery(text)
        // Reuse concrete targets that still match the new input. Query-dependent
        // actions (links, keyword URLs, AI prompts) are always rebuilt separately.
        return batches.compactMap { previous in
            guard searchSources.contains(previous.provider),
                  [.app, .file].contains(previous.provider) else { return nil }
            var batch = previous
            batch.results = batch.results.filter { result in
                FuzzyMatch.score(normalizedQuery: normalizedQuery, pinyinQuery: pinyinQuery, in: result.title) != nil
            }
            return batch
        }
    }

    func openApplication(_ result: SearchResult) {
        _ = startApplicationLaunch(result)
    }

    func launchApplication(_ result: SearchResult) async -> OpenRouteOutcome {
        guard let launch = startApplicationLaunch(result) else { return .busy }
        return await launch.value
    }

    private func startApplicationLaunch(_ result: SearchResult) -> Task<OpenRouteOutcome, Never>? {
        guard !pendingApplicationLaunch else { return nil }
        pendingApplicationLaunch = true
        let launchQuery = currentUsageQuery
        let revision = inputRevision
        searchTask?.cancel()
        coordinator.cancel()
        onWillHide()
        let url = URL(filePath: result.target.identifier)
        let apps = self.apps
        let store = app.store
        // Let the field-editor / SwiftUI action finish before tearing down its
        // view tree. The launch must survive reset(), and never write into a
        // later search session if Launch Services reports a delayed failure.
        return Task { [onHide, applicationOpener] in
            defer { if self.inputRevision == revision { self.pendingApplicationLaunch = false } }
            onHide()
            Task.detached(priority: .userInitiated) {
                apps.recordLaunch(path: url.path, title: result.title, query: launchQuery)
                try? ActivityStore(store).append(kind: "launcher", sourceID: "launcher", text: result.title)
            }
            await Task.yield()
            do {
                try await applicationOpener(url)
                return .opened
            } catch {
                let alert = AppDialog.make()
                alert.messageText = L10n.format("无法打开应用“%@”", result.title)
                alert.informativeText = error.localizedDescription
                alert.addButton(withTitle: L10n.text("好"))
                NSApp.activate()
                _ = await AppDialog.present(alert)
                return .failed(error.localizedDescription)
            }
        }
    }

    func confirmQuit() {
        guard !isConfirmingQuit else { return }
        isConfirmingQuit = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isConfirmingQuit = false }
            let alert = QuitAskyCommand.makeAlert()
            NSApp.activate()
            let response = await AppDialog.present(alert)
            alert.window.orderOut(nil)
            if response == .alertFirstButtonReturn { self.onQuit() }
        }
    }
}
