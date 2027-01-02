import AppKit
import Contracts
import DirectActions
import LocalStore
import Router
import ScreenshotCore
import Search
import ToolService

/// Core Launcher coordinator. Domain-specific search, presentation helpers, and actions live in
/// `App/Sources/Launcher/LauncherModel+<Domain>.swift` and plug into `domainHandlers`.
@MainActor @Observable
final class LauncherModel {
    static let domainHandlers: [any LauncherDomainHandler] = [
        ApplicationsLauncherDomain(),
        QuicklinksLauncherDomain(),
        PluginsLauncherDomain(),
    ]

    static let fileSearchKind = "file-search"

    let applicationOpener: @MainActor (URL) async throws -> Void
    #if DEBUG
    @ObservationIgnored var onCopyCommandLink: ((URL) -> Void)?
    #endif
    let resultCopier: @MainActor (String) -> Bool
    let urlOpener: @MainActor (URL) -> Bool
    let resolveWebBrowser: @Sendable (String) async -> URL?
    let quicklinkTargetOpener: @MainActor (URL, URL) async throws -> Void
    let clipboardTextProvider: @MainActor () -> String

    let typeMenu = LauncherTypeMenu<LauncherFileType>()
    var fileType: LauncherFileType = .all
    var showsFileTypeFilter: Bool { filter == .files || folderScope != nil }
    var filter = LauncherFilter.all
    var filterText = ""
    var quicklinkScope: Quicklink?
    var quicklinkText = ""

    var pluginCommands: [PluginLauncherCommand] = []
    var preparedPluginCommands: [(entry: PluginLauncherCommand, candidate: FuzzyMatch.PreparedCandidate)] = []
    var pluginUI: PluginUISession?
    var headlessPlugin: PluginUISession?
    var pluginScope: PluginLauncherCommand? {
        didSet {
            if oldValue != pluginScope {
                pluginUI?.close()
                pluginUI = nil
            }
        }
    }
    var pluginText = ""
    @ObservationIgnored var pluginCatalogTask: Task<Void, Never>?
    @ObservationIgnored var pluginTask: Task<Void, Never>?
    var pluginRunID: UUID?

    @ObservationIgnored var quicklinkClipboard: (count: Int, text: String)?
    @ObservationIgnored private var appliedHiddenPaths: Set<String> = []
    @ObservationIgnored var isPresented = false
    @ObservationIgnored private var needsProviderRefresh = false
    var isConfirmingAction = false

    var filterOpenedDirectly = false
    var onFormChange: (Bool) -> Void = { _ in }
    var activeForm: LauncherForm? {
        didSet { onFormChange(activeForm != nil) }
    }
    let tagMenu = LauncherTagMenu()
    /// Tag selections belong to the current browser and reset when switching scopes.
    var selectedTags: Set<String> = []
    /// The app and field in front when the launcher opened. Plugins read from it and paste into it.
    var pasteTarget: ClipboardPasteTarget = .unavailable
    var isClipboardScope = false
    var clipboardScopeText = ""

    var folderStack: [(url: URL, previousText: String)] = []
    var folderText = ""
    var lastSearchedFolder: URL?
    var folderScope: URL? { folderStack.last?.url }

    var storedInputState = LauncherInputState()
    /// Always parse with the current link keyword from settings.
    var inputState: LauncherInputState {
        get {
            var state = storedInputState
            state.linkToken = app.isSearchCommandEnabled("link") ? app.commandKeyword("link") : ""
            return state
        }
        set { storedInputState = newValue }
    }

    /// A space may enter a unique scope. Shared triggers stay in the result list until selected.
    private func enterRootCommand(_ value: String) -> Bool {
        guard !hasScope else { return false }
        if prepareCommandChoices(value) {
            update()
            return true
        }
        return enterQuicklinkCommand(value) || enterPluginCommand(value) || enterCategoryCommand(value)
    }

    private func prepareCommandChoices(_ value: String) -> Bool {
        let input = value.drop(while: \.isWhitespace)
        guard let separator = input.firstIndex(where: \.isWhitespace) else { return false }
        let token = String(input[..<separator])
        // Reuse the rows already displayed when the user presses Space. Pasted input
        // needs a fresh lookup, but ordinary typing after the first space does not.
        if inputState.pendingKeyword != token {
            if !hasScope, !hasStaleResults, case .search = cachedRoute {
                if inputState.text == token {
                    guard results.lazy.filter({ self.isExactTrigger($0, query: token) }).prefix(2).count == 2 else { return false }
                } else if inputState.text.hasPrefix(token + " ") {
                    return false
                } else if commandChoices(for: token).count < 2 { return false }
            } else if commandChoices(for: token).count < 2 { return false }
        }
        inputState.showChoices(for: token, input: String(input))
        return true
    }

    private func commandChoices(for token: String) -> [SearchResult] {
        let matches = commandResults(for: token).filter { isExactTrigger($0, query: token) && isPermitted($0) }
        return matches + pluginCommands.compactMap {
            $0.command.keyword?.caseInsensitiveCompare(token) == .orderedSame ? pluginEntry($0, kind: "plugin-command") : nil
        }
    }

    var pendingCommandArgument: String {
        guard let token = inputState.pendingKeyword else { return "" }
        return String(inputState.text.dropFirst(token.count + 1))
    }

    var query: String {
        get {
            isClipboardScope ? clipboardScopeText : quicklinkScope != nil ? quicklinkText : pluginScope != nil ? pluginText : folderScope != nil ? folderText : filter == .all ? inputState.rawQuery : filterText
        }
        set {
            let newValue = CompletionTextField.searchText(newValue)
            if inputState.hasScope { inputState.leaveCommand() }
            if enterRootCommand(newValue) { return }
            if isClipboardScope { clipboardScopeText = newValue }
            else if quicklinkScope != nil { quicklinkText = newValue }
            else if pluginScope != nil { pluginText = newValue }
            else if folderScope != nil { folderText = newValue }
            else if filter == .all { inputState.replaceRawQuery(newValue, keywords: app.keywords) }
            else { filterText = newValue }
            update()
        }
    }

    var results: [SearchResult] = [] {
        didSet { rowNumbers.refresh() }
    }
    @ObservationIgnored private(set) lazy var rowNumbers = makeRowNumbers()
    /// Rows found while the numbers are showing wait, so a number never moves to another row under the user's finger.
    @ObservationIgnored var hasDeferredResults = false
    @ObservationIgnored private var publishedAnswerCard = false
    var isSearching = false
    /// Bumped on every input change. Rows published for an older revision belong to a
    /// superseded query, so they must neither stay on screen nor be executed.
    var inputRevision = 0
    /// Revision the rows currently held in `results` were published for.
    var publishedRevision = 0

    var currencyConversion: CurrencyResult?
    var timeZoneConversion: TimeZoneConversionResult? { timeZoneConversions.first }
    var timeZoneConversions: [TimeZoneConversionResult] = []

    var selection = 0 {
        didSet { if selection != oldValue { closeActionsMenu() } }
    }
    @ObservationIgnored var actionsMenuFrame = CGRect.zero
    var isActionsMenuPresented = false
    @ObservationIgnored var appMenuFrame = CGRect.zero
    var isAppMenuPresented = false {
        didSet {
            guard oldValue != isAppMenuPresented else { return }
            if !isAppMenuPresented, activeForm == nil, !isActionsMenuPresented, !typeMenu.isPresented, !tagMenu.isPresented,
               let mainField = typeMenu.mainField,
               let window = mainField.window, window.isKeyWindow {
                window.makeFirstResponder(mainField)
                if let editor = mainField.currentEditor() as? NSTextView, !editor.hasMarkedText() {
                    editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
                }
            }
        }
    }
    var actionSelection = 0
    var actionNavigation = MoreActionsNavigation()
    var actionSearchQuery = "" {
        didSet {
            if actionSearchQuery != oldValue {
                actionSelection = 0
            }
        }
    }
    var applicationStateRevision: UInt64 = 0
    var actionMenuTarget: SearchResult?
    var status: String?
    /// Transient feedback shown above the shell, like the clipboard panel's toast.
    var toast: StatusToast?
    @ObservationIgnored var toastTask: Task<Void, Never>?

    var actionPreferences: SettingsPreferences { app.preferences }
    var launcherWindowMode: LauncherWindowMode { app.preferences.launcherWindowMode }

    let app: AppModel
    let apps: AppsProvider
    let files: SpotlightProvider
    var coordinator: SearchCoordinator
    let searchProviders: [any SearchProvider]?
    var searchProviderCount = 0
    var searchSources: Set<SearchSource> = []
    private var configuredShowFilesInRootSearch = false
    var remainingSearchProviders = 0
    var batches: [SearchBatch] = []
    var direct: [SearchResult] = []
    var builtInCommandIDs: [String: String] = [:]
    var isShowingDefaultExpandedResults = false
    var defaultExpandedSectionOverrides: [String: String] = [:]
    @ObservationIgnored var searchTask: Task<Void, Never>?
    @ObservationIgnored var fileIndexRefreshTask: Task<Void, Never>?
    @ObservationIgnored var defaultAppsTask: Task<Void, Never>?
    @ObservationIgnored var currencyTask: Task<Void, Never>?
    var pendingApplicationLaunch = false
    var isConfirmingQuit = false
    var cachedRoute: Route = .empty
    var calculatorSnapshot: CalculatorHistorySnapshot?
    @ObservationIgnored var calculatorHistoryTask: Task<Void, Never>?
    @ObservationIgnored var historySelectionAfterDelete: Int?
    @ObservationIgnored var fileAvailability: [String: Bool] = [:]
    @ObservationIgnored var fileAvailabilityTask: Task<Void, Never>?

    var onQuit: () -> Void = { NSApp.terminate(nil) }
    var onWillHide: () -> Void = {}
    var onHide: () -> Void = {}
    var onHidePreservingState: (() -> Void)?
    var onQuickPreview: (LauncherQuickPreview) -> Void = { _ in }
    var onExecuteScreenshot: ((ScreenshotCommand, Bool) -> Void)?
    var onEnterClipboard: (String) -> Void = { _ in }
    var onLeaveClipboard: () -> Void = {}

    init(app: AppModel, searchProviders: [any SearchProvider]? = nil,
         applicationOpener: @escaping @MainActor (URL) async throws -> Void = { try await ToolService.openLauncherApplication($0) },
         resultCopier: @escaping @MainActor (String) -> Bool = { ToolService.copyCalculatorResult($0) },
         urlOpener: @escaping @MainActor (URL) -> Bool = { ToolService.openLauncherURL($0) },
         resolveWebBrowser: @escaping @Sendable (String) async -> URL? = { id in
             WebSearchBrowser.resolve(id, in: await WebSearchBrowser.installed())
         },
         quicklinkTargetOpener: @escaping @MainActor (URL, URL) async throws -> Void = { try await ToolService.openLauncherTarget($0, withApplicationAt: $1) },
         clipboardTextProvider: @escaping @MainActor () -> String = { ClipboardAccess.currentText() }) {
        self.app = app
        self.applicationOpener = applicationOpener
        self.urlOpener = urlOpener
        self.resolveWebBrowser = resolveWebBrowser
        self.resultCopier = resultCopier
        self.quicklinkTargetOpener = quicklinkTargetOpener
        self.clipboardTextProvider = clipboardTextProvider
        self.searchProviders = searchProviders
        apps = searchProviders == nil ? app.launcherApps : AppsProvider()
        appliedHiddenPaths = app.preferences.hiddenApplicationPaths
        apps.setHiddenPaths(appliedHiddenPaths)
        let reader = SettingsReader(store: app.store)
        files = SpotlightProvider(
            cacheDirectory: searchProviders == nil
                ? app.store.root.appendingPathComponent("Caches/FileIndex", isDirectory: true)
                : nil,
            usageStore: searchProviders == nil ? app.launcherUsage : nil,
            respectGitignore: {
                reader.load().respectsGitignore
            },
            settings: {
                let s = reader.load()
                return (s.fileScopes.map { URL(filePath: $0) }, s.excludedDirectories)
            }
        )
        coordinator = SearchCoordinator(providers: [])
        if searchProviders == nil {
            app.launcherUsage.onChanged = { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, self.isPresented, self.isShowingDefaultExpandedResults else { return }
                    self.populateDefaultExpandedResults()
                }
            }
            apps.onIndexChanged = { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.app.applicationIndexRevision &+= 1
                    let hasQuery = !self.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    guard hasQuery || self.isShowingDefaultExpandedResults || self.filter == .applications else { return }
                    self.refreshProvidersIfPresented()
                }
            }
            files.onIndexChanged = { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    // Folder browsing reads the folder directly, not the index.
                    if self.folderScope != nil { return }
                    let hasQuery = !self.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    // A stream of filesystem events must not restart a pending recents query or
                    // pull selection back to the first row while the user browses it.
                    if self.filter == .files, !hasQuery {
                        if self.isSearching || !self.results.isEmpty { return }
                        self.refreshProvidersIfPresented()
                        return
                    }
                    guard self.filter == .files
                        || (self.filter == .all && self.app.preferences.showFilesInRootSearch && hasQuery) else {
                        return
                    }
                    // Replacing cached file rows in place keeps the selection, scroll position
                    // and running search; update() would snap the list back to the first row.
                    self.scheduleFileIndexRefresh()
                }
            }
        }
        rebuildProviders()
        if searchProviders == nil { prewarm() }
        // Locale tables are independent of provider indexing. A simultaneous read of
        // a Swift static would block the main thread until initialization finishes.
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            TimeZoneConverter.prewarm()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.timeZonesReady = true
                guard self.deferredZoneRevision == self.inputRevision,
                      TimeZoneConverter.parse(self.query, defaultTarget: self.app.preferences.defaultTimeZoneIdentifier) != nil
                else { return }
                self.update()
            }
        }
    }

    /// Pays every per-process first-use cost in the background so the first search after
    /// launch is as fast as later ones.
    private func prewarm() {
        app.launcherUsage.prewarm()
        apps.prewarm()
        files.prewarm()
        Task.detached(priority: .userInitiated) {
            PinyinMatcher.prewarm()
            CurrencyQuery.prewarm()
        }
        let apps = apps
        Task.detached(priority: .utility) {
            ToolService.prewarmLauncherIcons(filePaths: Array(apps.applicationPaths().prefix(12)))
        }
    }

    func rebuildProviders() {
        pluginCatalogTask?.cancel()
        pluginCatalogTask = Task { [weak self] in
            guard let self else { return }
            let loaded = await self.app.tools.plugins.launcherCommands()
            let commands = self.app.preferences.pluginsEnabled ? loaded : []
            guard !Task.isCancelled, commands != self.pluginCommands else { return }
            self.pluginCommands = commands
            self.preparedPluginCommands = commands.map { entry in
                let text = [entry.command.title, entry.command.keyword ?? "", entry.pluginName].joined(separator: " ")
                return (entry, FuzzyMatch.PreparedCandidate(text))
            }
            if let scope = self.pluginScope, !commands.contains(where: { $0 == scope }) {
                self.pluginTask?.cancel()
                self.pluginRunID = nil
                self.pluginScope = nil
                self.pluginText = ""
            }
            guard self.isPresented else { self.needsProviderRefresh = true; return }
            if self.pluginUI != nil { return }
            if self.pluginRunID == nil, !self.enterRootCommand(self.query) { self.update() }
        }
        if searchProviders == nil {
            apps.prewarm()
            let files = files
            Task.detached(priority: .userInitiated) {
                files.refreshIndex()
            }
        }
        configureProviders()
    }

    private func refreshProvidersIfPresented() {
        guard isPresented else { needsProviderRefresh = true; return }
        update()
    }

    /// FSEvents deliver bursts when the index catches up at launch and updates while the user
    /// is scrolling. Coalesce them into an in-place refresh of cached file rows.
    private func scheduleFileIndexRefresh() {
        guard isPresented else { needsProviderRefresh = true; return }
        fileIndexRefreshTask?.cancel()
        let revision = inputRevision
        fileIndexRefreshTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            guard let self, self.isCurrentAction(revision), self.isPresented else { return }
            self.refreshFileRowsInPlace()
        }
    }

    private func refreshFileRowsInPlace() {
        guard filter == .all || filter == .files,
              folderScope == nil, quicklinkScope == nil, pluginScope == nil, !isClipboardScope,
              !inputState.hasScope, inputState.pendingKeyword == nil,
              filter.includes(.file), searchSources.contains(.file),
              !isShowingDefaultExpandedResults else { return }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let activeType = filter == .files ? fileType : .all
        let fileLimit = filter == .all ? 5 : filter.providerLimit
        guard let warmFiles = files.searchCached(trimmed, limit: fileLimit, type: activeType,
                                                 requireRootThreshold: filter == .all) else { return }
        // Without full-disk coverage Spotlight supplements the file rows; leave those
        // rows to the running query instead of replacing them with cache-only matches.
        let cacheOwnsFileRows = files.isAuthoritativeCache || warmFiles.count >= fileLimit
            || (filter == .all && !LocalFileIndex.satisfiesRootSearchThreshold(trimmed))
        guard cacheOwnsFileRows else { return }
        let currentFiles = batches.first { $0.provider == .file }?.results ?? []
        guard currentFiles != warmFiles else { return }
        batches.removeAll { $0.provider == .file }
        batches.append(SearchBatch(queryID: QueryID(0), provider: .file, results: warmFiles))
        publish()
    }

    func configureProviders() {
        coordinator.cancel()
        if let searchProviders {
            let general = searchProviders.filter { filter.includes($0.source) }
            searchProviderCount = general.count
            searchSources = Set(general.map(\.source))
            coordinator = SearchCoordinator(providers: general, perProviderLimit: filter.providerLimit)
            return
        }
        configuredShowFilesInRootSearch = app.preferences.showFilesInRootSearch
        var providers: [any SearchProvider] = [apps]
        if filter == .files || configuredShowFilesInRootSearch {
            providers.append(filter == .files ? files.filtered(by: fileType) : files)
        }
        // An address typed at the root can be opened directly.
        providers.append(LinksProvider())
        providers = providers.filter { filter.includes($0.source) }
        searchProviderCount = providers.count
        searchSources = Set(providers.map(\.source))
        coordinator = SearchCoordinator(providers: providers, perProviderLimit: filter.providerLimit)
    }

    var hasRetainableState: Bool {
        activeForm != nil || pluginUI != nil || hasScope
            || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || status != nil
    }

    /// Suspends transient overlays and background tasks while keeping the current query, scope, or form intact across a passive hide.
    func suspendForHide() {
        deferredZoneRevision = nil
        isPresented = false
        closeActionsMenu()
        closeAppMenu()
        typeMenu.close()
        tagMenu.close()
        if isSearching || searchTask != nil {
            searchTask?.cancel()
            searchTask = nil
            coordinator.cancel()
            isSearching = false
            remainingSearchProviders = 0
            if activeForm == nil { needsProviderRefresh = true }
        }
        fileAvailabilityTask?.cancel()
        fileAvailabilityTask = nil
        toastTask?.cancel()
        toast = nil
    }

    /// Switching scopes also clears transient state, but keeps the visible panel active.
    func reset(preservingPresentation: Bool = false) {
        let wasPresented = isPresented
        isPresented = preservingPresentation && wasPresented
        needsProviderRefresh = false
        typeMenu.close()
        fileType = .all
        inputRevision += 1
        quicklinkScope = nil
        quicklinkText = ""
        pluginCatalogTask?.cancel()
        pluginTask?.cancel()
        quicklinkClipboard = nil
        fileAvailability = [:]
        fileAvailabilityTask?.cancel()
        fileAvailabilityTask = nil
        pluginRunID = nil
        pluginScope = nil
        pluginText = ""
        filterOpenedDirectly = false
        folderStack = []
        folderText = ""
        lastSearchedFolder = nil
        closeActionsMenu()
        filter = .all
        filterText = ""
        coordinator.cancel()
        searchTask?.cancel()
        fileIndexRefreshTask?.cancel()
        fileIndexRefreshTask = nil
        defaultAppsTask?.cancel()
        defaultAppsTask = nil
        currencyTask?.cancel()
        batches = []
        direct = []
        results = []
        currencyConversion = nil
        timeZoneConversions = []
        isShowingDefaultExpandedResults = false
        defaultExpandedSectionOverrides = [:]
        pendingApplicationLaunch = false
        activeForm = nil
        tagMenu.close()
        selectedTags.removeAll()
        isClipboardScope = false
        clipboardScopeText = ""
        isSearching = false
        remainingSearchProviders = 0
        status = nil
        toastTask?.cancel()
        toast = nil
        cachedRoute = .empty
        inputState.replaceRawQuery("", keywords: app.keywords)
    }

    func isCurrentAction(_ revision: Int) -> Bool {
        !Task.isCancelled && inputRevision == revision
    }

    func prepareForPresentation(resuming: Bool = false) {
        isPresented = true
        let refresh = needsProviderRefresh
        needsProviderRefresh = false
        guard !(resuming && activeForm != nil) else { return }
        if refresh, pluginUI == nil, pluginRunID == nil, enterRootCommand(query) { return }
        if refresh || (!resuming && launcherWindowMode == .expanded) { update() }
    }

    func refreshForWindowModeChange() {
        guard filter == .all, !hasScope,
              query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        update()
    }

    var router: IntentRouter {
        IntentRouter(
            keywords: app.keywords,
            defaultCurrencyCode: app.preferences.defaultCurrencyCode,
            defaultTimeZoneIdentifier: app.preferences.defaultTimeZoneIdentifier,
            useNumberGroupingSeparator: app.preferences.useNumberGroupingSeparator
        )
    }

    var commandInput: (command: KeywordCommand, text: String)? {
        inputState.command.map { (command: $0, text: inputState.text) }
    }

    /// One rule for both display and execution.
    func isPermitted(_ result: SearchResult) -> Bool {
        if result.target.kind == "launcher-alias" {
            return app.preferences.aliases.contains {
                $0.target == result.target.identifier && $0.alias == result.title && app.preferences.isAliasEnabled($0)
            }
        }
        switch result.source {
        case .app:
            if app.preferences.hiddenApplicationPaths.isEmpty { return true }
            if appliedHiddenPaths == app.preferences.hiddenApplicationPaths,
               let visible = apps.cachedVisibility(forPath: result.target.identifier) { return visible }
            return !app.preferences.isApplicationHidden(path: result.target.identifier)
        case .link: return app.isSearchCommandEnabled("link") || inputState.links
        default: return true
        }
    }

    var isLinkScope: Bool { inputState.links }
    var isDirectFilterSession: Bool { filterOpenedDirectly }
    var hasScope: Bool { isClipboardScope || quicklinkScope != nil || pluginScope != nil || filter != .all || folderScope != nil || inputState.hasScope }
    var showsBackButton: Bool {
        isClipboardScope || filter != .all || folderScope != nil || pluginScope != nil
    }
    var showsScopeIcon: Bool { hasScope && !showsBackButton }
    var usesSplitResultLayout: Bool {
        folderScope != nil || filter == .files || filter == .calculatorHistory || filter == .quickLinks
    }
    var selectedSplitResult: SearchResult? {
        guard usesSplitResultLayout, results.indices.contains(selection) else { return nil }
        return results[selection]
    }

    func calculatorHistoryRecord(for result: SearchResult) -> CalculatorHistoryRecord? {
        guard result.target.kind == "calculator-history" else { return nil }
        return calculatorSnapshot?.record(id: result.target.identifier)
    }

    func configuredAlias(for result: SearchResult) -> String? {
        if result.target.kind == "launcher-alias" { return result.title }
        guard result.source == .app else { return nil }
        return app.preferences.aliases.first { $0.kind == "app" && $0.target == result.target.identifier }?.alias
    }

    var inputText: String {
        get {
            isClipboardScope ? clipboardScopeText : quicklinkScope != nil ? quicklinkText : pluginScope != nil ? pluginText : folderScope != nil ? folderText : filter == .all ? inputState.text : filterText
        }
        set {
            let newValue = CompletionTextField.searchText(newValue)
            if enterRootCommand(newValue) { return }
            if isClipboardScope { clipboardScopeText = newValue }
            else if quicklinkScope != nil { quicklinkText = newValue }
            else if pluginScope != nil { pluginText = newValue }
            else if folderScope != nil { folderText = newValue }
            else if filter == .all { inputState.edit(newValue, keywords: app.keywords) }
            else { filterText = newValue }
            update()
        }
    }

    @ObservationIgnored private var timeZonesReady = false
    @ObservationIgnored private var deferredZoneRevision: Int?

    func update() {
        if appliedHiddenPaths != app.preferences.hiddenApplicationPaths {
            appliedHiddenPaths = app.preferences.hiddenApplicationPaths
            apps.setHiddenPaths(appliedHiddenPaths)
        }
        if searchProviders == nil, configuredShowFilesInRootSearch != app.preferences.showFilesInRootSearch {
            configureProviders()
        }
        inputRevision += 1
        historySelectionAfterDelete = nil
        pluginTask?.cancel()
        pluginRunID = nil
        cachedRoute = .empty
        closeActionsMenu()
        builtInCommandIDs = [:]
        currencyConversion = nil
        timeZoneConversions = []
        status = nil
        selection = 0
        searchTask?.cancel()
        fileIndexRefreshTask?.cancel()
        fileIndexRefreshTask = nil
        defaultAppsTask?.cancel()
        defaultAppsTask = nil
        isShowingDefaultExpandedResults = false
        defaultExpandedSectionOverrides = [:]
        coordinator.cancel()
        currencyTask?.cancel()

        if isClipboardScope {
            batches = []
            direct = []
            isSearching = false
            remainingSearchProviders = 0
            publish()
            return
        }
        if let scope = quicklinkScope { updateQuicklinkScope(scope); return }
        if let scope = pluginScope { updatePluginScope(scope); return }
        if let folder = folderScope { searchFolder(folder); return }
        if filter == .quickLinks { searchQuicklinks(); return }
        if filter == .plugins { searchPlugins(); return }
        let emptyInput = inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if filter == .calculatorHistory || (emptyInput && [.calculator, .conversion, .currency].contains(filter)) {
            searchCalculatorHistory()
            return
        }

        if filter == .all, let token = inputState.pendingKeyword {
            batches = []
            isSearching = false
            remainingSearchProviders = 0
            direct = commandChoices(for: token)
            publish()
            return
        }

        if inputState.links {
            batches = []
            isSearching = false
            remainingSearchProviders = 0
            direct = []
            if let url = LauncherWebURL.parse(inputState.text) {
                direct = [SearchResult(source: .link, target: TargetRef(kind: "url", identifier: url.absoluteString),
                                       title: L10n.text("打开链接"), subtitle: url.absoluteString,
                                       actions: [.openURL(url), .copy(url.absoluteString)], score: 100)]
            }
            publish()
            return
        }
        if filter == .all, !hasScope, query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           launcherWindowMode == .expanded {
            populateDefaultExpandedResults()
            return
        }

        let browsing = emptyInput && [.applications, .files].contains(filter)
        let route: Route
        if browsing {
            route = .search(query: "")
        } else if let scopedCalculationRoute {
            route = scopedCalculationRoute
        } else if filter != .all {
            route = query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .empty : .search(query: query)
        } else {
            // During cold start even ordinary mixed text may hit the locale tables.
            // Entry commands stay immediate. Recheck only the current revision.
            let raw = query
            let deferZone = !timeZonesReady && commandInput == nil && !raw.isEmpty
                && !TimeZoneConverter.isEntryKeyword(raw)
            if deferZone { deferredZoneRevision = inputRevision }
            route = commandInput.map { .keyword($0.command, query: $0.text) }
                ?? router.route(raw, includeTimeZone: !deferZone)
        }
        cachedRoute = route
        isSearching = router.includesSearch(route) && searchProviderCount > 0
        remainingSearchProviders = isSearching ? searchProviderCount : 0
        if case .timeZone(let q) = route {
            handleTimeZoneRoute(q)
        } else {
            direct = router.directResults(for: route)
        }

        // Core routing keeps stable command names; presentation uses the app's bundle.
        if case .keyword(let command, let text) = route {
            let name = L10n.text(command.name, comment: "Built-in website command")
            direct = direct.map { result in
                var result = result
                if let preset = KeywordCommand.builtIn.first(where: { $0.urlTemplate == command.urlTemplate }) {
                    builtInCommandIDs[result.id] = preset.keyword
                }
                result.title = L10n.format("%@：%@", comment: "Website search result", name, text)
                return result
            }
        }
        if case .search(let text) = route, !browsing {
            populateSearchRouteDirectResults(for: text)
        }

        batches = router.includesSearch(route) ? retainedBatches(for: query) : []
        var excludedSources: Set<SearchSource> = []
        if router.includesSearch(route), searchProviders == nil {
            if filter.includes(.app), let warmApps = browsing
                ? apps.cachedDefaultResults(limit: filter.providerLimit)
                : apps.searchCached(query, limit: filter.providerLimit) {
                batches.removeAll { $0.provider == .app }
                batches.append(SearchBatch(queryID: QueryID(0), provider: .app, results: warmApps))
                excludedSources.insert(.app)
            }
            if !browsing, filter.includes(.file), searchSources.contains(.file) {
                let activeType = filter == .files ? fileType : .all
                let fileLimit = filter == .all ? 5 : filter.providerLimit
                if let warmFiles = files.searchCached(
                    query,
                    limit: fileLimit,
                    type: activeType,
                    requireRootThreshold: filter == .all
                ) {
                    batches.removeAll { $0.provider == .file }
                    batches.append(SearchBatch(queryID: QueryID(0), provider: .file, results: warmFiles))
                    if files.isAuthoritativeCache
                        || warmFiles.count >= fileLimit
                        || (filter == .all && !LocalFileIndex.satisfiesRootSearchThreshold(query)) {
                        excludedSources.insert(.file)
                    }
                }
            }
        }
        if case .currency(let q) = route { handleCurrencyRoute(q) }
        if router.includesSearch(route) {
            let pendingCount = searchProviderCount - excludedSources.intersection(searchSources).count
            if pendingCount <= 0 {
                isSearching = false
                remainingSearchProviders = 0
                coordinator.cancel()
            } else {
                remainingSearchProviders = pendingCount
                let text = query
                let revision = inputRevision
                let debounce: Duration = searchProviders == nil ? .milliseconds(25) : .milliseconds(60)
                searchTask = Task { [weak self] in
                    do { if !browsing { try await Task.sleep(for: debounce) } }
                    catch { return }
                    guard let self, !Task.isCancelled, revision == self.inputRevision else { return }
                    self.coordinator.query(text, excluding: excludedSources, allowEmpty: browsing, onPreview: { [weak self] previewBatch in
                        guard let self, revision == self.inputRevision else { return }
                        self.batches.removeAll { $0.provider == previewBatch.provider }
                        self.batches.append(previewBatch)
                        self.publish()
                    }) { [weak self] batch in
                        guard let self, revision == self.inputRevision else { return }
                        self.batches.removeAll { $0.provider == batch.provider }
                        self.batches.append(batch)
                        self.remainingSearchProviders = max(0, self.remainingSearchProviders - 1)
                        self.isSearching = self.remainingSearchProviders > 0
                        self.publish()
                    }
                }
            }
        } else {
            coordinator.cancel()
        }
        publish()
    }

    private func websiteResults(for text: String, allowExactMatch: Bool) -> [SearchResult] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return app.keywords.commands.compactMap { command in
            let exact = allowExactMatch && command.keyword.caseInsensitiveCompare(trimmed) == .orderedSame
            guard exact || command.urlTemplate.contains("{query}"),
                  let url = command.url(for: exact ? "" : text) else { return nil }
            let result = SearchResult(source: .keyword, target: TargetRef(kind: exact ? "keyword-match" : "url", identifier: url.absoluteString),
                                      title: L10n.text(command.name, comment: "Built-in website command"), actions: exact ? [.open] : [.openURL(url)], score: 0)
            if let preset = KeywordCommand.builtIn.first(where: { $0.urlTemplate == command.urlTemplate }) {
                builtInCommandIDs[result.id] = preset.keyword
            }
            return result
        }
    }

    private func commandResults(for text: String) -> [SearchResult] {
        var direct: [SearchResult] = []
        if filter == .all, QuitAskyCommand.matches(text) { direct.append(QuitAskyCommand.result) }
        if filter == .all {
            direct += quicklinkSearchResults(for: text, includeAllWhenEmpty: false)
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        direct += websiteResults(for: text, allowExactMatch: true)
        direct += app.preferences.aliases.compactMap { item in
            guard item.alias.caseInsensitiveCompare(trimmed) == .orderedSame, app.preferences.isAliasEnabled(item) else { return nil }
            return SearchResult(source: .keyword, target: TargetRef(kind: "launcher-alias", identifier: item.target),
                                title: item.alias, subtitle: AliasDraft.displayName(item.target),
                                actions: [.open, .revealInFinder], score: 100)
        }
        if filter == .all {
            let pinyinQuery = PinyinMatcher.normalizeQuery(trimmed)
            direct += matchSearchCommands(for: trimmed, pinyinQuery: pinyinQuery)
            for handler in Self.domainHandlers {
                direct += handler.rootSearchResults(for: trimmed, pinyinQuery: pinyinQuery, in: self)
            }
        }
        return direct
    }

    private func populateSearchRouteDirectResults(for text: String) {
        direct += commandResults(for: text)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasExactSearchCommand = direct.contains { $0.target.kind == "search-command" }
        if filter == .all, !hasExactSearchCommand, !trimmed.isEmpty,
           searchProviders == nil, !searchSources.contains(.file),
           app.isSearchCommandEnabled("files"), !app.settings.fileScopes.isEmpty {
            direct.append(SearchResult(source: .file, target: TargetRef(kind: Self.fileSearchKind, identifier: trimmed),
                                       title: L10n.text("搜索文件"), subtitle: trimmed, actions: [.open], score: 0))
        }
    }

    /// These rows offer to search elsewhere for any input. Every other root result
    /// represents a match, including commands added by new launcher domains.
    private static func isGenericSearch(_ result: SearchResult) -> Bool {
        switch (result.source, result.target.kind) {
        case (.keyword, "url"), (.file, fileSearchKind):
            true
        default:
            false
        }
    }

    private func isPriorityMatch(_ result: SearchResult, query: String) -> Bool {
        switch result.target.kind {
        case "keyword-match", "quicklink-keyword-match", "launcher-alias": true
        default: false
        }
    }

    func publish() {
        // A new answer card changes the first row in place, so it cannot wait.
        if !rowNumbers.numbers.isEmpty, !hasStaleResults, hasAnswerCard == publishedAnswerCard {
            hasDeferredResults = true
            return
        }
        hasDeferredResults = false
        publishedAnswerCard = hasAnswerCard
        publishedRevision = inputRevision
        var merged = direct + ResultMerger.merge(batches, limit: filter.displayLimit)
        // The unit converter also accepts timestamps, whose copy and history actions are calculator actions.
        let resultFilter: LauncherFilter = filter == .conversion && timestampConversion != nil ? .calculator : filter
        merged.removeAll { !resultFilter.includes($0.source) || !isPermitted($0) }
        var rootSearch = false
        if filter == .all, !hasScope, case .search(let text) = cachedRoute {
            let normalizedText = FuzzyMatch.normalize(text)
            let pinyinText = PinyinMatcher.normalizeQuery(text)
            merged += preparedPluginCommands.compactMap { prepared in
                guard FuzzyMatch.score(normalizedQuery: normalizedText, pinyinQuery: pinyinText, in: prepared.candidate) != nil else { return nil }
                return pluginEntry(prepared.entry, kind: "plugin-command")
            }
            rootSearch = true
            // Website searches wait until the local providers have finished without a match.
            if isSearching && merged.allSatisfy(Self.isGenericSearch) { merged = [] }
        }
        if isShowingDefaultExpandedResults {
            let expanded = direct.filter { filter.includes($0.source) && isPermitted($0) }
            if expanded.isEmpty { closeActionsMenu() }
            if results != expanded { results = expanded }
            selection = min(selection, max(0, results.count - 1))
            return
        }
        let order: [SearchSource] = [.app, .link, .file, .keyword, .calculator, .conversion, .currency, .timeZone]
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // Preserve the order within each group. In particular, exact triggers own
        // Return even if a built-in command also matches by prefix.
        var triggers: [SearchResult] = []
        var commands: [SearchResult] = []
        var priority: [SearchResult] = []
        var generic: [SearchSource: [SearchResult]] = [:]
        var bySource: [SearchSource: [SearchResult]] = [:]
        for result in merged {
            let kind = result.target.kind
            if rootSearch && Self.isGenericSearch(result) {
                generic[result.source, default: []].append(result)
            } else if rootSearch && isExactTrigger(result, query: trimmed) {
                triggers.append(result)
            } else if !isShowingDefaultExpandedResults && (kind == "search-command" || kind == "plugin-command") {
                commands.append(result)
            } else if isPriorityMatch(result, query: trimmed) {
                priority.append(result)
            } else {
                bySource[result.source, default: []].append(result)
            }
        }
        if rootSearch && !trimmed.isEmpty {
            commands = rankWithPersistentUsage(commands, query: trimmed)
            if let keywordRows = bySource[.keyword], keywordRows.count > 1 {
                bySource[.keyword] = rankWithPersistentUsage(keywordRows, query: trimmed)
            }
        }
        merged = triggers + commands + priority + order.flatMap { bySource[$0] ?? [] }
        merged += order.flatMap { generic[$0] ?? [] }
        // An alias and its provider result open the same target. Keep the alias
        // in its priority position instead of listing that application twice.
        let aliases = merged.filter { $0.target.kind == "launcher-alias" }
        merged.removeAll { result in
            result.source == .app && aliases.contains { $0.target.identifier == result.target.identifier }
        }
        merged = merged.filter(QuitAskyCommand.isResult) + merged.filter { !QuitAskyCommand.isResult($0) }
        // Keep the answer first, ahead of website searches.
        if filter == .all, hasAnswerCard {
            merged += websiteResults(for: query.trimmingCharacters(in: .whitespacesAndNewlines), allowExactMatch: false)
        }
        if isActionsMenuPresented, merged.indices.contains(selection), merged[selection] != actionMenuTarget {
            closeActionsMenu()
        }
        if merged.isEmpty { closeActionsMenu() }
        if filter != .all { merged = Array(merged.prefix(filter.displayLimit)) }
        if results != merged { results = merged }
        selection = min(selection, max(0, results.count - 1))
    }

    var groupedResultSections: LauncherResultSections? {
        guard !hasScope, !hasAnswerCard else { return nil }
        return LauncherResultSections(
            results,
            sectionOverrides: isShowingDefaultExpandedResults ? defaultExpandedSectionOverrides : [:]
        )
    }

    /// Return executes the selection.
    func submit() {
        if isActionsMenuPresented { performHighlightedAction(); return }
        if let pluginUI { pluginUI.invoke(0); return }
        if results.isEmpty, !hasStaleResults, !isSearching, activeForm == nil,
           filter == .quickLinks || emptyCreationQuery != nil,
           let action = primaryLauncherAction {
            performLauncherAction(action)
            return
        }
        // A row that belongs to a superseded query must never be opened, even if the
        // replacement search is still debouncing or waiting on its provider.
        guard !hasStaleResults, results.indices.contains(selection) else { return }
        execute(results[selection], action: results[selection].primaryAction)
    }

    func execute(_ r: SearchResult, action: ResultAction?) {
        closeActionsMenu()
        guard let action else { return }
        guard isPermitted(r) else { return }
        if r.target.kind == "keyword-match", action == .open {
            guard let command = app.keywords.commands.first(where: {
                $0.keyword.caseInsensitiveCompare(inputState.pendingKeyword ?? query.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame &&
                    $0.url(for: "")?.absoluteString == r.target.identifier
            }) else { return }
            inputState.enterWebsite(command, query: pendingCommandArgument)
            update()
            return
        }
        for handler in Self.domainHandlers {
            if handler.execute(r, action: action, in: self) {
                return
            }
        }
        if r.target.kind == "search-command" {
            executeSearchCommand(r)
            return
        }
        if r.target.kind == Self.fileSearchKind {
            guard app.isSearchCommandEnabled("files") else { return }
            recordSearchCommandUsage(commandID: "files", title: L10n.text("搜索文件"))
            let initial = r.target.identifier.caseInsensitiveCompare(app.commandKeyword("files")) == .orderedSame ? "" : r.target.identifier
            setFilter(.files, query: initial)
            return
        }
        if QuitAskyCommand.isResult(r) {
            confirmQuit()
            return
        }
        if action == .open, r.source == .app || r.target.kind == "launcher-alias" {
            openApplication(r)
            return
        }
        if r.source == .file, action == .open || action == .revealInFinder {
            recordUsage(for: r)
        }
        try? ActivityStore(app.store).append(kind: "launcher", sourceID: "launcher", text: r.title)
        switch action {
        case .open:
            if r.source == .clipboard {
                if let item = app.clipboardStore.item(id: r.target.identifier), ClipboardAccess.copy(item) {
                    onHide()
                    showToast(NSLocalizedString("已复制", comment: ""), kind: .success)
                } else {
                    showToast(NSLocalizedString("无法复制：原始内容已不可用", comment: ""), kind: .error)
                }
                return
            }
            let url = URL(filePath: r.target.identifier)
            _ = ToolService.openLauncherURL(url)
            onHide()
        case .revealInFinder:
            ToolService.revealInFinder(URL(filePath: r.target.identifier))
            onHide()
        case .copy(let s):
            copyLauncherResult(s, for: r)
        case .openURL(let url):
            openSearchURL(url)
        }
    }
}
