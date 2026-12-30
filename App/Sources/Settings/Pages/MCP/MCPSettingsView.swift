import Adapters
import Contracts
import LocalStore
import MCPGateway
import SwiftUI
import Theme
import ToolService

/// Lets other applications use Asky through MCP. Off until the user turns it on.
struct MCPSettingsView: View {
    @Bindable var app: AppModel
    @State private var availableFolders: [NotesFolder] = []
    @State private var loadingFolders = false
    @State private var foldersLoaded = false

    @State private var instances: [MCPInstance] = []
    @State private var applicationPaths: [String: String] = [:]
    @State private var pageHeight = SettingsMetrics.windowInitialSize.height
    @State private var showingConnectDialog = false
    @State private var inspection: (id: String, credential: String?)?
    private var inspectingInstanceID: String? { inspection?.id }

    var body: some View {
        @Bindable var router = app.settingsRouter
        SettingsSubpageStack(path: $router.mcpPath) {
            rootView
        } detail: { route in
            switch route {
            case .notesFolders:
                notesFoldersSubpage
            }
        }
        .environment(\.mcpApplicationPaths, applicationPaths)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { pageHeight = $0 }
    }

    private func back() {
        if !app.settingsRouter.mcpPath.isEmpty { app.settingsRouter.mcpPath.removeLast() }
    }

    private var rootView: some View {
        SettingsPageScaffold(tab: .mcp) {
            SettingsForm { mcpSections }
                .task { reloadMCP() }
                .task(id: app.applicationIndexRevision) {
                    let provider = app.launcherApps
                    let paths = await Task.detached(priority: .userInitiated) {
                        Dictionary(provider.applicationCatalog().map { ($0.name.lowercased(), $0.path) },
                                   uniquingKeysWith: { first, _ in first })
                    }.value
                    if !Task.isCancelled { applicationPaths = paths }
                }
        }
    }

    // MARK: - Sources

    static let sourceLabels: [(DataSourceID, String)] = [
        (.notepad, NSLocalizedString("记事本", comment: "")),
        (.snippets, NSLocalizedString("文本片段", comment: "")),
        (.quicklinks, NSLocalizedString("快速链接", comment: "")),
        (.windowManagement, NSLocalizedString("窗口管理", comment: "")),
        (.systemActions, NSLocalizedString("系统动作", comment: "")),
        (.launcher, NSLocalizedString("启动器与界面操控", comment: "")),
        (.askySettings, NSLocalizedString("设置与计算换算", comment: "")),
        (.clipboard, NSLocalizedString("剪贴板历史", comment: "")),
        (.plugins, NSLocalizedString("插件", comment: "")),
        (.web, NSLocalizedString("联网搜索", comment: "")),
        (.maps, NSLocalizedString("路线时间", comment: "")),
        (.calendar, NSLocalizedString("日历", comment: "")),
        (.reminders, NSLocalizedString("提醒事项", comment: "")),
        (.notes, NSLocalizedString("备忘录", comment: "")),
        (.contacts, NSLocalizedString("通讯录", comment: "")),
        (.messages, NSLocalizedString("信息", comment: "")),
        (.chrome, NSLocalizedString("Chrome 标签与书签", comment: "")),
        (.shortcuts, NSLocalizedString("快捷指令", comment: "")),
    ]


    private var notesFoldersSummary: String {
        if app.settings.notesFolders.isEmpty {
            return NSLocalizedString("未选文件夹", comment: "")
        }
        return String(format: NSLocalizedString("已选 %d 个文件夹", comment: ""), app.settings.notesFolders.count)
    }

    private var notesFoldersRow: some View {
        SettingsNavigationRow(
            NSLocalizedString("授权的备忘录文件夹", comment: ""),
            value: notesFoldersSummary, statusTone: app.settings.notesFolders.isEmpty ? .neutral : nil
        ) {
            app.settingsRouter.mcpPath.append(.notesFolders)
        }
        .accessibilityIdentifier("settings-notes-folders")
    }

    private var messagesRangeRow: some View {
        LabeledContent(L10n.text("信息读取范围")) {
            SettingsChoice(
                selection: Binding(
                    get: { app.settings.messagesLookback },
                    set: { app.settings.messagesLookbackDays = $0 }
                ),
                options: AppSettings.messagesLookbackChoices.map {
                    ($0, String(format: NSLocalizedString("最近 %d 天", comment: ""), $0))
                }
            ).fixedSize()
        }
    }

    private var isNotesConnected: Bool {
        foldersLoaded || !app.settings.notesFolders.isEmpty
    }

    private var displayedFolders: [NotesFolder] {
        availableFolders + app.settings.notesFolders.filter { !availableFolders.contains($0) }
    }

    private func connectNotes(enableSource: Bool = true, userInitiated: Bool = false) async {
        guard !loadingFolders else { return }
        let feedback = userInitiated ? SettingsRefreshFeedback() : nil
        let wasConnected = isNotesConnected
        loadingFolders = true
        let wasEnabled = app.settings.enabledSources.contains(.notes)
        defer { loadingFolders = false }
        if enableSource {
            app.settings.enabledSources.insert(.notes)
        }
        let result = await app.tools.submit(ActionRequest(tool: "notes_list_folders", arguments: .object([:]),
                                                         origin: .launcher, intent: .explicitRequest))
        await feedback?.waitIfNeeded()
        guard !Task.isCancelled, app.settings.enabledSources.contains(.notes) else { return }
        guard result.status == .completed, let output = result.output else {
            if enableSource && !wasEnabled { app.settings.enabledSources.remove(.notes) }
            if userInitiated {
                let message = result.error?.message ?? NSLocalizedString("无法读取备忘录文件夹，请重试", comment: "")
                app.settingsToast.show(message, kind: .error,
                                       actionTitle: NSLocalizedString("打开自动化权限设置", comment: "")) { [weak app] in
                    do { try SystemPermissions.openSettings(.automation) }
                    catch { app?.settingsToast.showError(error.localizedDescription) }
                }
            }
            return
        }
        do {
            availableFolders = try JSONDecoder().decode([NotesFolder].self, from: output.canonicalData())
            foldersLoaded = true
            app.settings.notesFolders = app.settings.notesFolders.map { saved in
                availableFolders.first(where: { $0.matchesLocation(saved) }) ?? saved
            }
            if userInitiated {
                app.settingsToast.showSuccess(NSLocalizedString(wasConnected ? "已刷新" : "已连接", comment: ""))
            }
        } catch {
            if enableSource && !wasEnabled { app.settings.enabledSources.remove(.notes) }
            if userInitiated { app.settingsToast.showError(NSLocalizedString("无法读取备忘录文件夹，请重试", comment: "")) }
        }
    }

    static func foldersRefreshButton(loading: Bool, action: @escaping () -> Void) -> SettingsPageIconAction {
        SettingsPageIconAction(image: Image(mingCute: "arrow.clockwise"), title: L10n.text("刷新文件夹"),
                               identifier: "notes-folders-refresh", isLoading: loading, action: action)
    }

    private var notesFoldersSubpage: some View {
        let title = L10n.text("授权的备忘录文件夹")
        let refresh = Self.foldersRefreshButton(loading: loadingFolders) {
            Task { await connectNotes(userInitiated: true) }
        }
        return SettingsPageScaffold(iconAction: isNotesConnected ? refresh : nil) {
            SettingsSubpageHeader(title: title, onBack: back)
        } content: {
            SettingsForm {
                let groups = Dictionary(grouping: displayedFolders, by: \.account)
                let accounts = groups.keys.sorted()
                if accounts.isEmpty {
                    Section {
                        Text(isNotesConnected ? L10n.text("未找到文件夹") : L10n.text("尚未连接备忘录"))
                            .foregroundStyle(ThemeColor.kTextSubtle)
                    } header: {
                        SettingsListHeader(title: title) {
                            if !isNotesConnected {
                                SettingsButton(L10n.text("连接"), systemImage: "link", isLoading: loadingFolders,
                                               action: refresh.action)
                                    .accessibilityLabel(L10n.text("连接备忘录"))
                            }
                        }
                    }
                }
                ForEach(accounts, id: \.self) { account in
                    Section {
                        ForEach(groups[account] ?? [], id: \.self) { folder in
                            Toggle(isOn: Binding(
                                get: { app.settings.notesFolders.contains(folder) },
                                set: { selected in
                                    app.settings.notesFolders.removeAll { $0 == folder }
                                    if selected { app.settings.notesFolders.append(folder) }
                                }
                            )) {
                                HStack(spacing: 8) {
                                    SettingsFolderLabel(title: folder.folder)
                                    if foldersLoaded && !availableFolders.contains(folder) {
                                        SettingsStatusBadge(title: NSLocalizedString("未找到", comment: ""),
                                                            tone: .warning, placement: .inline)
                                            .fixedSize()
                                    }
                                }
                            }
                            .toggleStyle(.settingsSwitch)
                            .controlSize(.small)
                            .accessibilityLabel([account, folder.folder].filter { !$0.isEmpty }.joined(separator: " › "))
                        }
                    } header: {
                        Text(account.isEmpty ? title : account).lineLimit(1)
                    }
                }
            }
        }
        .task {
            if !foldersLoaded && !app.settings.notesFolders.isEmpty && app.settings.enabledSources.contains(.notes) {
                await connectNotes(enableSource: false)
            }
        }
    }

    static func sourceIcon(_ source: DataSourceID) -> some View {
        DataSourceIcon(source: source)
    }

    // MARK: - Asky MCP

    struct MCPCapabilityGroup: Identifiable {
        let id: String
        let titleKey: String
        let detailKey: String?
        let isSensitive: Bool
        let sources: [DataSourceID]
    }

    static let capabilityGroups: [MCPCapabilityGroup] = [
        MCPCapabilityGroup(
            id: "askyContent",
            titleKey: "Asky 内容与效率",
            detailKey: nil,
            isSensitive: false,
            sources: [.notepad, .snippets, .quicklinks, .windowManagement, .systemActions]
        ),
        MCPCapabilityGroup(
            id: "askyControl",
            titleKey: "Asky 操控与状态",
            detailKey: nil,
            isSensitive: false,
            sources: [.launcher, .askySettings]
        ),
        MCPCapabilityGroup(
            id: "personalSensitive",
            titleKey: "个人敏感数据",
            detailKey: "默认关闭，按需为该实例单独开启",
            isSensitive: true,
            sources: [.clipboard]
        ),
        MCPCapabilityGroup(
            id: "extensions",
            titleKey: "扩展与联网",
            detailKey: nil,
            isSensitive: false,
            sources: [.plugins, .web, .maps]
        ),
        MCPCapabilityGroup(
            id: "appleNative",
            titleKey: "Apple 与系统原生",
            detailKey: nil,
            isSensitive: false,
            sources: [.calendar, .reminders, .notes, .contacts, .messages, .chrome, .shortcuts]
        ),
    ]

    static let exposableSources: [DataSourceID] = capabilityGroups.flatMap(\.sources)

    private static func label(for source: DataSourceID) -> String {
        sourceLabels.first(where: { $0.0 == source })?.1 ?? source.rawValue
    }

    private func visibleSources(in group: MCPCapabilityGroup) -> [DataSourceID] {
        group.sources.filter { $0 != .chrome || app.chromeEnabled }
    }

    private func allVisibleSources() -> [DataSourceID] {
        Self.capabilityGroups.flatMap { visibleSources(in: $0) }
    }

    private func mcpEnabledBinding() -> Binding<Bool> {
        Binding(
            get: { app.settings.isMCPEnabled },
            set: { on in
                let previous = app.settings.mcpEnabled
                app.settings.mcpEnabled = on
                if app.settings.mcpCapabilities == nil {
                    app.settings.mcpCapabilities = initialMCPCapabilities()
                }
                app.syncMCPInstancesWithSettings()
                if on, let error = app.mcpServerError {
                    app.settings.mcpEnabled = previous
                    app.syncMCPInstancesWithSettings()
                    app.settingsToast.showError(error)
                }
                instances = MCPInstanceStore(app.store).all()
            }
        )
    }

    private func mcpCapabilityBinding(_ source: DataSourceID) -> Binding<Bool> {
        Binding(
            get: { activeMCPCapabilities.contains(source) && isSourceAvailable(source) },
            set: { on in
                var caps = activeMCPCapabilities
                if on {
                    caps.insert(source)
                    makeSourceAvailable(source)
                } else {
                    caps.remove(source)
                }
                app.settings.mcpCapabilities = caps
                app.syncMCPInstancesWithSettings()
                reloadMCP()
            }
        )
    }

    /// Tools also check the app-wide source switches. Older versions could turn those off separately.
    private func isSourceAvailable(_ source: DataSourceID) -> Bool {
        switch source {
        case .plugins: true
        case .web: app.settings.webSearchEnabled != false
        case .messages: app.settings.advisorReadsMessages == true && app.settings.enabledSources.contains(.messages)
        default: app.settings.enabledSources.contains(source)
        }
    }

    private func makeSourceAvailable(_ source: DataSourceID) {
        switch source {
        case .plugins: break
        case .web: app.settings.webSearchEnabled = true
        case .messages:
            app.settings.advisorReadsMessages = true
            app.settings.enabledSources.insert(.messages)
        default: app.settings.enabledSources.insert(source)
        }
    }

    private var activeMCPCapabilities: Set<DataSourceID> {
        app.settings.mcpCapabilities ?? initialMCPCapabilities()
    }

    private func exampleCapabilities(for instance: MCPInstance) -> Set<DataSourceID> {
        guard app.isMCPListening, instance.enabled else { return [] }
        var enabled = app.settings.enabledSources
        if app.settings.webSearchEnabled != false { enabled.insert(.web) }
        return activeMCPCapabilities.intersection(instance.sources)
            .intersection(app.preferences.activeSources(in: enabled))
    }

    private func initialMCPCapabilities() -> Set<DataSourceID> {
        let existing = Set(instances.flatMap(\.sources))
        return existing.isEmpty ? AppSettings.defaultSafeMCPCapabilities : existing
    }

    @ViewBuilder
    private var mcpSections: some View {
        SettingsSection(NSLocalizedString("Asky MCP", comment: "")) {
            Toggle(isOn: mcpEnabledBinding()) {
                HStack(spacing: SettingsMetrics.rowSpacing) {
                    Text(NSLocalizedString("启用 Asky MCP", comment: ""))
                    SettingsStatusBadge(
                        title: app.isMCPListening ? NSLocalizedString("监听中", comment: "") : NSLocalizedString("未监听", comment: ""),
                        tone: app.isMCPListening ? .positive : .neutral, placement: .inline
                    )
                }
            }
            .onAppear(perform: reloadMCP)
        }

        Section {
            SettingsListAddRow(NSLocalizedString("连接应用", comment: ""), identifier: "mcp-connect") {
                showingConnectDialog = true
            }
            .settingsDialog(isPresented: showingConnectDialog) {
                MCPConnectClientDialog(
                    app: app,
                    connectedNames: Set(instances.map(\.name)),
                    onConnectPreset: connectPreset,
                    onConnectCustom: connectCustomClient,
                    close: { showingConnectDialog = false }
                )
            }
            .settingsDialog(isPresented: inspectingInstanceID != nil) {
                if let inst = instances.first(where: { $0.id == inspectingInstanceID }) {
                    MCPConnectedAppDetailDialog(
                        app: app,
                        instance: inst,
                        capabilities: exampleCapabilities(for: inst),
                        credential: inspection?.credential,
                        allowWrite: Binding(
                            get: { !inst.readOnly },
                            set: { allowed in saveMCP(inst, reportFailure: allowed) { $0.readOnly = !allowed } }
                        ),
                        onRewrite: { rewriteConfig(for: inst) },
                        onReissue: { regenerateConfig(for: inst) },
                        onDisconnect: { disconnect(inst) },
                        close: { inspection = nil },
                        availableHeight: pageHeight
                    )
                }
            }
            .onDisappear { inspection = nil }

            ForEach(instances) { inst in
                MCPConnectedAppRow(
                    instance: inst,
                    onInspect: { inspection = (inst.id, nil) },
                    onToggleReadOnly: {
                        saveMCP(inst) { $0.readOnly.toggle() }
                    },
                    onReconnect: MCPClientPreset.match(instanceName: inst.name).map { _ in
                        { rewriteConfig(for: inst) }
                    },
                    onReissue: { regenerateConfig(for: inst) },
                    onDisconnect: {
                        disconnect(inst)
                    }
                )
            }
        } header: {
            SettingsSectionTitle(NSLocalizedString("已连接的应用", comment: ""))
        } footer: {
            Text(NSLocalizedString("每个应用拥有独立凭据，可单独切换只读或断开连接；写入操作始终需要原生确认", comment: ""))
                .font(.system(size: SettingsMetrics.rowSubtitleSize))
                .foregroundStyle(SettingsTextStyle.helper)
        }

        ForEach(Self.capabilityGroups) { group in
            let groupSources = visibleSources(in: group)
            if !groupSources.isEmpty {
                Section {
                    ForEach(groupSources, id: \.self) { source in
                        Toggle(isOn: mcpCapabilityBinding(source)) {
                            SettingsIconLabel {
                                Self.sourceIcon(source).settingsListIcon()
                                Text(Self.label(for: source)).settingsRowTitle()
                            }
                            #if DEBUG
                            .background(ChatFormControlMarker(id: "asky-mcp-source-" + source.rawValue))
                            #endif
                        }
                        if mcpCapabilityBinding(source).wrappedValue {
                            if source == .notes { notesFoldersRow }
                            if source == .messages { messagesRangeRow }
                        }
                    }
                } header: {
                    SettingsSectionTitle(NSLocalizedString(group.titleKey, comment: ""))
                } footer: {
                    if let detailKey = group.detailKey {
                        Text(NSLocalizedString(detailKey, comment: ""))
                            .font(.system(size: SettingsMetrics.rowSubtitleSize))
                            .foregroundStyle(SettingsTextStyle.helper)
                    }
                }
            }
        }
    }

    private func connectPreset(_ preset: MCPClientPreset) {
        do {
            let existing = instances.filter { MCPClientPreset.match(instanceName: $0.name) == preset }
            _ = try connectClient(
                draft: MCPClientDraft(name: preset.displayName),
                allowWrite: !(existing.first?.readOnly ?? false), replacing: existing
            )
            showingConnectDialog = false
            guard app.mcpServerError == nil else { return }
            app.settingsToast.showSuccess(
                String(format: NSLocalizedString("已自动连接 %@", comment: ""), preset.displayName)
            )
        } catch {
            app.settingsToast.showError(error.localizedDescription)
        }
    }

    private func connectCustomClient(draft: MCPClientDraft, allowWrite: Bool) throws -> (MCPInstance, String) {
        try connectClient(draft: draft, allowWrite: allowWrite, replacing: [])
    }

    private func connectClient(
        draft: MCPClientDraft, allowWrite: Bool, replacing existing: [MCPInstance]
    ) throws -> (MCPInstance, String) {
        let caps = activeMCPCapabilities
        let template = draft.instance(allowWrite: allowWrite, sources: Array(caps))
        let result = try registerClient(template, replacing: existing)
        if app.settings.mcpCapabilities == nil { app.settings.mcpCapabilities = caps }
        app.settings.mcpEnabled = true
        app.syncMCPInstancesWithSettings()
        if let error = app.mcpServerError { app.settingsToast.showError(error) }
        instances = MCPInstanceStore(app.store).all()
        return result
    }

    // Roll back the old credential if registration or the preset file write fails.
    func registerClient(
        _ template: MCPInstance, replacing existing: [MCPInstance]
    ) throws -> (MCPInstance, String) {
        let store = MCPInstanceStore(app.store)
        return try app.store.db.transaction {
            for old in existing { try store.delete(old.id) }
            var (instance, credential) = try app.gateway.register(name: template.name)
            instance.appPath = template.appPath
            instance.bundleIdentifier = template.bundleIdentifier
            instance.enabled = template.enabled
            instance.readOnly = template.readOnly
            instance.sources = template.sources
            try store.update(instance)
            if let preset = MCPClientPreset.match(instanceName: instance.name) {
                try MCPClientConnector.install(
                    preset: preset, bridgePath: AppModel.bridgeExecutablePath, credential: credential
                )
            }
            return (instance, credential)
        }
    }

    private func reissueCredential(for inst: MCPInstance) throws -> (MCPInstance, String) {
        let (replacement, credential) = try registerClient(inst, replacing: [inst])
        if inspectingInstanceID == inst.id { inspection = (replacement.id, nil) }
        reloadMCP()
        return (replacement, credential)
    }

    private func rewriteConfig(for inst: MCPInstance) {
        do {
            _ = try reissueCredential(for: inst)
            app.settingsToast.showSuccess(NSLocalizedString("已重新写入配置", comment: ""))
        } catch {
            app.settingsToast.showError(error.localizedDescription)
        }
    }

    private func regenerateConfig(for inst: MCPInstance) {
        do {
            let (replacement, credential) = try reissueCredential(for: inst)
            inspection = (replacement.id, credential)
        } catch {
            app.settingsToast.showError(error.localizedDescription)
        }
    }

    private func disconnect(_ inst: MCPInstance) {
        do {
            if let preset = MCPClientPreset.match(instanceName: inst.name) {
                try? MCPClientConnector.uninstall(preset: preset)
            }
            try MCPInstanceStore(app.store).delete(inst.id)
            if inspectingInstanceID == inst.id { inspection = nil }
            reloadMCP()
            app.settingsToast.showSuccess(NSLocalizedString("已断开连接", comment: ""))
        } catch {
            app.settingsToast.showError(error.localizedDescription)
        }
    }

    private func saveMCP(_ instance: MCPInstance, reportFailure: Bool = true, edit: (inout MCPInstance) -> Void) {
        guard let index = instances.firstIndex(where: { $0.id == instance.id }) else { return }
        var updated = instances[index]
        edit(&updated)
        do {
            try MCPInstanceStore(app.store).update(updated)
            instances[index] = updated
            app.refreshMCPServer()
        } catch {
            if reportFailure { app.settingsToast.showError(error.localizedDescription) }
            reloadMCP()
        }
    }

    private func reloadMCP() {
        instances = MCPInstanceStore(app.store).all()
        app.refreshMCPServer()
    }

    static func mcpConfigSnippet(credential: String) -> String {
        MCPClientConnector.jsonConfigSnippet(bridgePath: AppModel.bridgeExecutablePath, credential: credential)
    }
}

struct MCPConnectedAppRow: View {
    let instance: MCPInstance
    let onInspect: () -> Void
    let onToggleReadOnly: () -> Void
    let onReconnect: (() -> Void)?
    let onReissue: () -> Void
    let onDisconnect: () -> Void

    private var menuItems: [SettingsMoreMenuItem] {
        var items: [SettingsMoreMenuItem] = [
            .action(NSLocalizedString("查看详情", comment: ""), icon: "info.circle", onInspect),
            .action(
                instance.readOnly
                    ? NSLocalizedString("允许写入（需确认）", comment: "")
                    : NSLocalizedString("切换为只读", comment: ""),
                icon: "lock",
                onToggleReadOnly
            )
        ]
        if let onReconnect {
            items.append(.action(NSLocalizedString("重新写入配置", comment: ""), icon: "gearshape", onReconnect))
        }
        items.append(.action(NSLocalizedString("重新生成配置", comment: ""), icon: "arrow.clockwise", onReissue))
        items.append(.divider)
        items.append(.action(NSLocalizedString("断开连接", comment: ""), icon: "trash", onDisconnect))
        return items
    }

    var body: some View {
        HStack(spacing: SettingsMetrics.listIconSpacing) {
            MCPClientIcon(name: instance.name, appPath: instance.appPath, bundleIdentifier: instance.bundleIdentifier)
            Text(instance.name)
                .lineLimit(1)
                .truncationMode(.middle)
            if instance.readOnly {
                SettingsTag(title: NSLocalizedString("只读", comment: ""))
            }
            Spacer(minLength: 0)
            SettingsRowActions(items: menuItems, rowTitle: instance.name, alwaysUseMenu: true)
                .settingsTrailingIcon()
        }
        .frame(minHeight: SettingsMetrics.controlHeight)
    }
}
