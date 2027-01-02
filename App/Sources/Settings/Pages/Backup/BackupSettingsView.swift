import AppKit
import DirectActions
import SwiftUI
import Theme
import UniformTypeIdentifiers

struct BackupSettingsView: View {
    @Bindable var app: AppModel
    @State private var exportSections = BackupSection.all
    @State private var pinnedExclusion: String?

    var body: some View {
        SettingsPageScaffold(tab: .backup) {
            SettingsForm {
                SettingsSection(L10n.text("导出")) {
                    BackupExportHeader(selection: $exportSections, export: exportConfiguration)
                        .settingsHighlightTarget("general-backup", router: app.settingsRouter)

                    LazyVGrid(
                        columns: [GridItem(.flexible(), spacing: 40), GridItem(.flexible())],
                        alignment: .leading,
                        spacing: 12
                    ) {
                        ForEach(BackupSection.allCases) { section in
                            BackupToggle(section: section, selection: $exportSections)
                        }
                    }
                    // 11 pt row inset + 6 pt around each tile, trimmed to match the 16 pt side insets.
                    .padding(.vertical, -1)
                }

                SettingsSection(L10n.text("导入")) {
                    BackupImportRow(app: app)
                }

                SettingsSection(L10n.text("不包含")) {
                    BackupExclusion(asset: "Settings-clipboard", title: "剪贴板历史",
                                    detail: "仅备份剪贴板设置，复制过的内容留在本机",
                                    pinnedTitle: $pinnedExclusion)
                    BackupExclusion(asset: "Settings-plugins", title: "已安装的插件",
                                    detail: "换机后需重新安装插件",
                                    pinnedTitle: $pinnedExclusion)
                    BackupExclusion(asset: "Settings-permissions", title: "系统权限",
                                    detail: "系统权限和文件夹访问授权仅在本机有效",
                                    pinnedTitle: $pinnedExclusion)
                    BackupExclusion(asset: "MingCute-lock", title: "密码与 API 密钥",
                                    detail: "备份不读取钥匙串，密钥留在本机",
                                    pinnedTitle: $pinnedExclusion)
                }
            }
        }
        .backupExclusionDetailTooltip()
    }

    private func exportConfiguration() {
        let selection = exportSections
        guard !selection.isEmpty else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = ConfigurationBackupCodec.defaultExportFileName()
        panel.title = NSLocalizedString("导出配置", comment: "")
        panel.message = NSLocalizedString("不含 API Key 与本机权限", comment: "")

        panel.beginSettingsSelection { url in
            do {
                try ConfigurationBackupService.exportToFile(url: url, from: app, sections: selection)
                app.settingsToast.showSuccess(NSLocalizedString("配置已导出", comment: ""))
            } catch {
                app.settingsToast.showError(NSLocalizedString("导出配置失败", comment: "") + " " + error.localizedDescription)
            }
        }
    }

}

struct BackupImportRow: View {
    let app: AppModel

    var body: some View {
        HStack {
            SettingsIconLabel {
                SettingsSidebarIcon(tab: .settingsPages, size: SettingsMetrics.listIconSize)
                SettingsRowLabel(title: L10n.text("导入备份"))
            }
            Spacer()
            BackupImportButton(app: app) { begin in
                SettingsButton(L10n.text("选择文件…"), action: begin)
            }
            .accessibilityIdentifier("general-import-configuration")
        }
    }
}

struct BackupImportButton<Label: View>: View {
    let app: AppModel
    var listMaxHeight: CGFloat = ConfigurationImportConfirmDialog.defaultListMaxHeight
    var reviewing: Binding<Bool>?
    var onImported: (() -> Void)?
    @State private var fileName = ""
    @State private var operation: Task<Void, Never>?
    @ViewBuilder let label: (@escaping () -> Void) -> Label
    @State private var importSections = Set<BackupSection>()
    @State private var pendingImportPreview: ConfigurationImportPreview?
    @State private var importMode: ConfigurationImportMode = .replace

    var body: some View {
        let presented = pendingImportPreview != nil
        label(beginImportConfiguration)
            .onChange(of: presented) { _, value in reviewing?.wrappedValue = value }
            .disabled(operation != nil)
            .onDisappear(perform: cancelImport)
            .settingsDialog(isPresented: presented) {
                if let preview = pendingImportPreview {
                    ConfigurationImportConfirmDialog(
                        preview: preview,
                        mode: $importMode,
                        selection: $importSections,
                        listMaxHeight: listMaxHeight,
                        onConfirm: { confirmImportConfiguration(preview) },
                        close: cancelImport
                    )
                }
            }
    }

    private func beginImportConfiguration() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.title = L10n.text("导入配置")

        panel.beginSettingsSelection { url in
            fileName = url.lastPathComponent
            process(url)
        }
    }

    private func cancelImport() {
        operation?.cancel()
        operation = nil
        pendingImportPreview = nil
        importSections = []
        fileName = ""
    }

    private func process(_ url: URL) {
        guard operation == nil else { return }
        operation = Task { @MainActor in
            defer { if !Task.isCancelled { operation = nil } }
            do {
                let backup = try await Task.detached(priority: .userInitiated) {
                    try ConfigurationBackupCodec.read(url)
                }.value
                guard !Task.isCancelled else { return }
                app.settingsToast.dismissNonLoading()
                importSections = backup.availableSections
                importMode = .replace
                pendingImportPreview = ConfigurationBackupService.previewImport(
                    backup: backup, sourceFileName: fileName, currentApp: app)
            } catch {
                guard !Task.isCancelled else { return }
                app.settingsToast.showError(L10n.text("无法导入配置") + " " + error.localizedDescription)
            }
        }
    }

    private func confirmImportConfiguration(_ preview: ConfigurationImportPreview) {
        let selectedMode = importMode
        pendingImportPreview = nil
        do {
            let result = try ConfigurationBackupService.applyImport(preview.backup, mode: selectedMode, into: app, selection: importSections)
            if result.languageChanged {
                app.settingsToast.showSuccess(
                    NSLocalizedString("配置已导入，语言变更将在下次启动后生效", comment: ""),
                    duration: .seconds(4)
                )
            } else {
                app.settingsToast.showSuccess(NSLocalizedString("配置已导入并立即生效", comment: ""))
            }
            onImported?()
        } catch {
            app.settingsToast.showError(NSLocalizedString("导入配置失败", comment: "") + " " + error.localizedDescription)
        }
    }

}

struct ConfigurationImportConfirmDialog: View {
    static let defaultListMaxHeight: CGFloat = 196

    let preview: ConfigurationImportPreview
    @Binding var mode: ConfigurationImportMode
    @Binding var selection: Set<BackupSection>
    var listMaxHeight: CGFloat = Self.defaultListMaxHeight
    let onConfirm: () -> Void
    let close: () -> Void

    var body: some View {
        BackupReviewDialog(fileName: preview.sourceFileName, items: preview.summaryItems,
                           exportedAt: preview.backup.exportedAt, appVersion: preview.backup.appVersion,
                           languageWillChange: preview.languageWillChange,
                           mode: $mode, selection: $selection, listMaxHeight: listMaxHeight,
                           onConfirm: onConfirm, close: close)
    }
}

private struct BackupReviewDialog: View {
    let fileName: String
    let items: [ConfigurationBackupSummaryItem]
    var exportedAt = Date(timeIntervalSince1970: 0)
    var appVersion = ""
    var languageWillChange = false
    @Binding var mode: ConfigurationImportMode
    @Binding var selection: Set<BackupSection>
    let listMaxHeight: CGFloat
    let onConfirm: () -> Void
    let close: () -> Void

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    private var fileSummary: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(fileName)
                .font(.system(size: SettingsMetrics.rowTitleSize, weight: .medium))
                .foregroundStyle(ThemeColor.kText)
                .fileNameLineLimit(1)
            if exportedAt.timeIntervalSince1970 > 0 || !appVersion.isEmpty {
                HStack(spacing: 12) {
                    if exportedAt.timeIntervalSince1970 > 0 {
                        Text(Self.dateFormatter.string(from: exportedAt))
                        Spacer(minLength: 0)
                    }
                    if !appVersion.isEmpty {
                        Text("Asky \(appVersion)")
                    }
                }
                .font(.system(size: SettingsMetrics.rowSubtitleSize))
                .foregroundStyle(SettingsTextStyle.helper)
                .lineLimit(1)
            }
        }
    }

    var body: some View {
        SettingsDialogScaffold(
            title: L10n.text("确认导入配置"),
            width: SettingsMetrics.dialogWidthCompact,
            primaryTitle: NSLocalizedString("确认导入", comment: ""),
            primaryDisabled: selection.isEmpty,
            primaryAction: onConfirm,
            cancelTitle: NSLocalizedString("取消", comment: ""),
            close: close,
            leadingLink: .backupSelectAll(selection: $selection, available: Set(items.map(\.id)))
        ) {
            VStack(alignment: .leading, spacing: 14) {
                fileSummary.settingsCardRow().settingsCardSurface()

                LabeledContent(NSLocalizedString("恢复方式", comment: "")) {
                    SettingsChoice(selection: $mode, options: [
                        (ConfigurationImportMode.replace, L10n.text("覆盖所选项目")),
                        (ConfigurationImportMode.merge, NSLocalizedString("合并保留本机现有项", comment: "")),
                    ])
                    .fixedSize()
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }

                SettingsDialogCard {
                    SettingsScrollView {
                        VStack(spacing: 0) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                                if index > 0 { SettingsCardDivider() }
                                BackupToggle(section: item.id, selection: $selection, detail: item.detail)
                                    .settingsCardRow()
                            }
                        }
                    }
                }
                .frame(maxHeight: listMaxHeight)

                VStack(alignment: .leading, spacing: 4) {
                    Text(NSLocalizedString("不会影响已保存的 API Key 与系统权限", comment: ""))
                        .font(.system(size: SettingsMetrics.rowSubtitleSize))
                        .foregroundStyle(SettingsTextStyle.helper)
                        .fixedSize(horizontal: false, vertical: true)

                    if languageWillChange {
                        Text(NSLocalizedString("导入后需重启 Asky 使语言生效", comment: ""))
                            .font(.system(size: SettingsMetrics.rowSubtitleSize))
                            .foregroundStyle(SettingsTextStyle.helper)
                            .fixedSize(horizontal: false, vertical: true)
                            .opacity(selection.contains(.general) ? 1 : 0)
                            .accessibilityHidden(!selection.contains(.general))
                    }
                }
            }
        }
    }
}

struct BackupToggle: View {
    let section: BackupSection
    @Binding var selection: Set<BackupSection>
    var detail: String?

    var body: some View {
        let selected = Binding(
            get: { selection.contains(section) },
            set: { enabled in
                if enabled { selection.insert(section) } else { selection.remove(section) }
            }
        )
        Toggle(isOn: selected) {
            SettingsIconLabel {
                if section == .scriptCommands {
                    SettingsSidebarIcon(tab: section.tab, size: SettingsMetrics.listIconSize)
                } else {
                    BackupTile(asset: section.tab.iconAsset)
                }
                SettingsRowLabel(title: section.title, subtitle: detail)
                Spacer(minLength: 0)
            }
        }
        .toggleStyle(SettingsCheckboxStyle(showsLabel: true))
        .accessibilityLabel(section.title)
        .accessibilityHint(Text(detail ?? ""))
        .accessibilityIdentifier("backup-section-" + section.rawValue)
    }
}

struct BackupExportHeader: View {
    @Binding var selection: Set<BackupSection>
    let export: () -> Void

    var body: some View {
        HStack(spacing: SettingsMetrics.rowSpacing) {
            SettingsRowLabel(title: L10n.text("导出备份"))
            Spacer(minLength: 0)
            // Reserve both localized widths so changing selection keeps the export controls aligned.
            ZStack(alignment: .trailing) {
                Text(L10n.text("全选")).hidden()
                Text(L10n.text("取消全选")).hidden()
                SettingsDialogLink.backupSelectAll(selection: $selection, available: BackupSection.all)
            }
            .font(.system(size: SettingsMetrics.rowTitleSize))
            .fixedSize()
            SettingsButton(L10n.text("导出…"), action: export)
                .disabled(selection.isEmpty)
                .accessibilityIdentifier("general-export-configuration")
        }
    }
}

extension SettingsDialogLink {
    static func backupSelectAll(selection: Binding<Set<BackupSection>>, available: Set<BackupSection>) -> Self {
        let all = selection.wrappedValue == available
        return Self(title: all ? L10n.text("取消全选") : L10n.text("全选"), identifier: "backup-select-all") {
            selection.wrappedValue = all ? [] : available
        }
    }
}

private struct BackupExclusion: View {
    let asset: String
    let title: String
    let detail: String
    @Binding var pinnedTitle: String?

    var body: some View {
        HStack(spacing: SettingsMetrics.listIconSpacing) {
            SettingsIconLabel {
                BackupTile(asset: asset)
                Text(L10n.text(title)).settingsRowTitle()
            }
            Spacer()
            BackupInfoButton(title: L10n.text(title), detail: L10n.text(detail),
                             identifier: "backup-exclusion-info-" + asset,
                             pinnedTitle: $pinnedTitle)
                .settingsTrailingIcon()
        }
    }
}

/// In-window hover tip instead of an AppKit tooltip: native tooltips wait ~1.6 s before appearing
/// and their registered rects go stale inside SwiftUI's scrolling settings card.
private struct BackupInfoButton: View {
    let title: String
    let detail: String
    let identifier: String
    @Binding var pinnedTitle: String?

    @State private var hovering = false
    @State private var hoverVisible = false
    @State private var showTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isPinned: Bool { pinnedTitle == identifier }
    private var showsDetail: Bool { isPinned || hoverVisible }

    var body: some View {
        SettingsIconButton(systemImage: "info.circle") {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) {
                pinnedTitle = isPinned ? nil : identifier
            }
        }
        .onHover { inside in
            hovering = inside
            showTask?.cancel()
            showTask = nil
            if inside {
                if let pinned = pinnedTitle, pinned != identifier {
                    pinnedTitle = nil
                }
                showTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(120))
                    guard !Task.isCancelled, hovering else { return }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) {
                        hoverVisible = true
                    }
                }
            } else {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.1)) {
                    hoverVisible = false
                }
            }
        }
        .onDisappear {
            showTask?.cancel()
            showTask = nil
            hoverVisible = false
        }
        .anchorPreference(key: BackupExclusionDetailTip.self, value: .bounds) { anchor in
            showsDetail ? BackupExclusionDetailTip.Tip(text: detail, icon: anchor) : nil
        }
        .accessibilityLabel(title)
        .accessibilityHint(detail)
        .accessibilityValue(isPinned ? detail : "")
        .accessibilityIdentifier(identifier)
    }
}

private struct BackupExclusionDetailTip: PreferenceKey {
    struct Tip {
        let text: String
        let icon: Anchor<CGRect>
    }

    static let defaultValue: Tip? = nil
    static func reduce(value: inout Tip?, nextValue: () -> Tip?) {
        value = nextValue() ?? value
    }
}

private extension View {
    /// Draw above the scroll view so the card's clip shape and scrolling never cut the bubble.
    func backupExclusionDetailTooltip() -> some View {
        overlayPreferenceValue(BackupExclusionDetailTip.self) { tip in
            if let tip {
                GeometryReader { geometry in
                    let icon = geometry[tip.icon]
                    if icon.midY >= SettingsPageLayout.headerHeight, icon.midY <= geometry.size.height {
                        BackupExclusionDetailBubble(text: tip.text, icon: icon, size: geometry.size)
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }
}

private struct BackupExclusionDetailBubble: View {
    let text: String
    let icon: CGRect
    let size: CGSize

    var body: some View {
        Color.clear.frame(maxWidth: 320).overlay(alignment: .topLeading) {
            TooltipBubble(text: text)
                .alignmentGuide(.leading) { hint in
                    -max(8, min(icon.midX - hint.width / 2, size.width - hint.width - 8))
                }
                .alignmentGuide(.top) { hint in
                    let above = icon.minY - hint.height - 6
                    return above >= SettingsPageLayout.headerHeight ? -above : -(icon.maxY + 6)
                }
        }
    }
}

private struct BackupTile: View {
    let asset: String

    private var tint: Color {
        switch asset {
        case "Settings-snippets": .brown
        case "Settings-terminal", "MingCute-lock": .gray
        case "Settings-plugins": ToolIconPalette.green
        case "Calculator": ToolIconPalette.orange
        case "Settings-clipboard", "Settings-hotkey": ToolIconPalette.indigo
        case "MingCute-layers": ToolIconPalette.pink
        case "Settings-advanced", "Settings-about", "Settings-keywords": .gray
        default: ToolIconPalette.blue
        }
    }

    var body: some View {
        let size = SettingsMetrics.listIconSize
        Image(asset)
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(width: size * 0.8, height: size * 0.8)
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(tint.gradient, in: RoundedRectangle(cornerRadius: size / 4, style: .continuous))
            .accessibilityHidden(true)
    }
}
