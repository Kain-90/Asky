import AppKit
import Contracts
import DirectActions
import SwiftUI
import Theme
import ToolService

/// Explicit multi-city comparisons retain a selectable row for each requested city.
struct TimeZoneResultRow: View {
    let model: LauncherModel
    let result: SearchResult
    let selected: Bool
    var number: Int? = nil
    var hovered = false

    private struct Content {
        var title: String
        var detail: String?
        var badge: String?
        var value: String
    }

    private var content: Content {
        let id = result.target.identifier
        if let endpoint = model.timeZoneConversions.first(where: { $0.target.identifier == id })?.target {
            return Content(title: endpoint.name,
                           detail: endpoint.offsetText == endpoint.name ? nil : endpoint.offsetText,
                           badge: TimeZonePresentation.dayOffsetText(endpoint.dayOffset),
                           value: endpoint.formattedTime)
        }
        return Content(title: result.title, value: "")
    }

    var body: some View {
        let content = content
        HStack(spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(content.title)
                    .font(LauncherTypography.rowTitle)
                    .foregroundStyle(ThemeColor.kText)
                    .lineLimit(1)
                if let detail = content.detail {
                    Text(detail)
                        .font(LauncherTypography.rowSubtitle)
                        .monospacedDigit()
                        .foregroundStyle(ThemeColor.kTextSubtlest)
                        .lineLimit(1)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 12)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let badge = content.badge {
                    Text(badge)
                        .font(LauncherTypography.rowAccessory)
                        .monospacedDigit()
                        .foregroundStyle(ThemeColor.kTextSubtle)
                        .lineLimit(1)
                }
                Text(content.value)
                    .font(LauncherTypography.rowTitleMedium)
                    .monospacedDigit()
                    .foregroundStyle(ThemeColor.kText)
                    .lineLimit(1)
            }
            .layoutPriority(2)
            // The time is the answer, so it stays and the number follows it.
            if let number { RowNumberLabel(number: number).layoutPriority(2) }
        }
        .padding(.horizontal, LauncherLayout.rowHorizontalPadding)
        .frame(height: LauncherLayout.rowHeight)
        .background(selected ? AnyShapeStyle(ThemeColor.kBackgroundSelected) :
                        hovered ? AnyShapeStyle(ThemeColor.kBackgroundHover) : AnyShapeStyle(.clear),
                    in: RoundedRectangle(cornerRadius: LauncherLayout.rowCornerRadius))
        .contentShape(RoundedRectangle(cornerRadius: LauncherLayout.rowCornerRadius))
    }
}

private extension View {
    /// Normalized app icons and command tiles share a size. Brand artwork keeps its own insets.
    func resultRowIcon(isLogo: Bool = true) -> some View {
        let logoSize = LauncherIconTile.logoCanvas
        return frame(width: LauncherLayout.rowIconSize, height: LauncherLayout.rowIconSize)
            .environment(\.launcherCommandIconScale, isLogo ? LauncherIconTile.resultSize / logoSize : 1)
            .scaleEffect(isLogo ? logoSize / LauncherIconTile.size : 1)
    }
}

extension SearchResult {
    // Exact alias matches store the trigger in the title and the app name in the subtitle.
    private var isAppAlias: Bool { target.kind == "launcher-alias" && primaryAction == .open }
    fileprivate var launcherRowSource: SearchSource { isAppAlias ? .app : source }

    var launcherRowTitle: String {
        isAppAlias && !subtitle.isEmpty ? subtitle : title
    }
}

struct ResultRow: View {
    let result: SearchResult
    let selected: Bool
    let keyword: String?
    var commandTag: String? = nil
    var pluginIcon: LauncherFunctionIcon.Kind? = nil
    var shortcutBadge: String? = nil
    var quicklink: Quicklink? = nil
    /// Onboarding shows the alias at the trailing edge instead of the result type.
    var showsType = true
    var alias: String?
    var compact = false
    /// Takes the place of the trailing type while ⌘ is held.
    var number: Int? = nil
    var hovered = false
    @State private var loaded: Loaded?

    private var isQuicklinkResult: Bool {
        quicklink != nil || LauncherModel.isQuicklinkKind(result.target.kind)
    }

    private struct Loaded {
        let request: LauncherArtworkRequest
        let presentation: LauncherRowPresentation
    }

    private var artworkRequest: LauncherArtworkRequest? {
        if result.target.kind.hasPrefix("plugin-") || result.target.kind == "search-command" || QuitAskyCommand.isResult(result) { return nil }
        if isQuicklinkResult { return nil }
        switch result.launcherRowSource {
        case .app: return .file(path: result.target.identifier)
        case .file: return result.target.kind == LauncherModel.fileSearchKind ? nil : .file(path: result.target.identifier, includeType: true)
        case .keyword:
            if let keyword, CommandIcon.Brand(rawValue: keyword) != nil { return nil }
            if case .openURL(let url) = result.primaryAction { return .browser(url) }
            return nil
        default: return nil
        }
    }

    private var presentation: LauncherRowPresentation? {
        guard let request = artworkRequest else { return nil }
        if let loaded, loaded.request == request { return loaded.presentation }
        return ToolService.cachedLauncherPresentation(for: request)
    }

    var body: some View {
        HStack(spacing: LauncherLayout.iconSpacing) {
            icon.resultRowIcon(isLogo: result.source != .currency
                && (result.source != .file || result.target.kind == LauncherModel.fileSearchKind))
            if compact {
                Text(primaryTitle)
                    .font(LauncherTypography.rowTitle)
                    .lineLimit(1)
                    .truncationMode(result.source == .file ? .middle : .tail)
                    .foregroundStyle(ThemeColor.kText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let number { RowNumberLabel(number: number) }
            } else {
                let badgeText = typeLabel
                let subtitle = resolvedInlineSubtitle(typeText: badgeText)
                let titleTag = resolvedTitleTag
                HStack(alignment: .center, spacing: 8) {
                    let label = Text(primaryTitle)
                        .font(LauncherTypography.rowTitle)
                        .lineLimit(1)
                        .truncationMode(result.source == .file ? .middle : .tail)
                        .foregroundStyle(ThemeColor.kText)
                        .layoutPriority(2)
                    if isQuicklinkResult {
                        label.help(result.subtitle)
                    } else {
                        label
                    }
                    if let subtitle {
                        Text(subtitle)
                            .font(LauncherTypography.rowSubtitle)
                            .foregroundStyle(ThemeColor.kTextSubtlest)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(subtitle)
                            .layoutPriority(0)
                    }
                    if showsType, let titleTag, !titleTag.isEmpty {
                        LauncherCommandTag(text: titleTag, emphasized: selected)
                            .fixedSize()
                            .layoutPriority(1)
                    }
                }
                .layoutPriority(1)
                Spacer(minLength: 12)
                RowNumberSlot(number: number) {
                    HStack(spacing: 8) {
                        if let shortcutBadge, !shortcutBadge.isEmpty {
                            LauncherActionKeyCap(value: shortcutBadge, size: .compact)
                                .fixedSize()
                        }
                        if showsType {
                            CappedWidthLayout(maxWidth: 160) {
                                Text(badgeText)
                                    .font(LauncherTypography.rowAccessory)
                                    .foregroundStyle(ThemeColor.kTextSubtlest)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                        } else if let commandTag, !commandTag.isEmpty {
                            LauncherCommandTag(text: commandTag, emphasized: selected)
                                .fixedSize()
                        }
                    }
                }
                .layoutPriority(2)
            }
        }
        .padding(.horizontal, LauncherLayout.rowHorizontalPadding)
        .frame(height: LauncherLayout.rowHeight)
        .background(selected ? AnyShapeStyle(ThemeColor.kBackgroundSelected) :
                        hovered ? AnyShapeStyle(ThemeColor.kBackgroundHover) : AnyShapeStyle(.clear),
                    in: RoundedRectangle(cornerRadius: LauncherLayout.rowCornerRadius))
        .contentShape(RoundedRectangle(cornerRadius: LauncherLayout.rowCornerRadius))
        .task(id: artworkRequest) {
            guard let request = artworkRequest else { loaded = nil; return }
            let value = await ToolService.loadLauncherPresentation(for: request)
            guard !Task.isCancelled, let value else { return }
            loaded = Loaded(request: request, presentation: value)
        }
    }

    private var primaryTitle: String {
        isQuicklinkResult || keyword == nil
            ? result.launcherRowTitle
            : result.title.components(separatedBy: "：").first ?? result.title
    }

    private var resolvedTitleTag: String? {
        guard result.target.kind != "quicklink-expanded" else { return nil }
        let candidate = commandTag ?? (result.launcherRowSource == .app ? alias : keyword)
        guard let candidate, !candidate.isEmpty else { return nil }
        return candidate
    }

    private func resolvedInlineSubtitle(typeText: String) -> String? {
        let candidate = rawInlineSubtitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let candidate, !candidate.isEmpty else { return nil }
        if candidate.caseInsensitiveCompare(primaryTitle) == .orderedSame { return nil }
        if candidate.caseInsensitiveCompare(typeText) == .orderedSame { return nil }
        return candidate
    }

    private var rawInlineSubtitle: String? {
        if isQuicklinkResult {
            return quicklink?.targetKind == .localPath ? result.subtitle : nil
        }
        switch result.target.kind {
        case "plugin-command", "plugin-page":
            return result.subtitle
        case "search-command":
            return Self.searchCommandGroupSubtitle(for: result.target.identifier)
        case LauncherModel.fileSearchKind:
            return result.subtitle
        case "url" where result.source == .keyword,
             "keyword-match" where result.source == .keyword:
            return Self.cleanHost(from: result.target.identifier)
        default:
            break
        }
        switch result.launcherRowSource {
        case .file where result.target.kind == "file":
            return Self.abbreviatedParentPath(for: result.target.identifier)
        case .app where result.target.kind == "app" || result.target.kind == "launcher-alias":
            return Self.nonStandardAppParentPath(for: result.target.identifier)
        case .link:
            return Self.cleanHost(from: result.subtitle.isEmpty ? result.target.identifier : result.subtitle)
        default:
            return nil
        }
    }

    private static func cleanHost(from rawURL: String) -> String? {
        guard let host = URL(string: rawURL)?.host, !host.isEmpty else { return nil }
        if host.lowercased().hasPrefix("www."), host.count > 4 {
            return String(host.dropFirst(4))
        }
        return host
    }

    private static func abbreviatedParentPath(for path: String) -> String? {
        guard !path.isEmpty else { return nil }
        let parent = URL(fileURLWithPath: path).deletingLastPathComponent().path
        guard !parent.isEmpty, parent != "/" else { return nil }
        return (parent as NSString).abbreviatingWithTildeInPath
    }

    private static func nonStandardAppParentPath(for path: String) -> String? {
        guard !path.isEmpty else { return nil }
        let parent = URL(fileURLWithPath: path).deletingLastPathComponent().path
        if parent == "/Applications" || parent == "/System/Applications" { return nil }
        return (parent as NSString).abbreviatingWithTildeInPath
    }

    private static func searchCommandGroupSubtitle(for commandID: String) -> String? {
        if AppModel.quicklinkCommandIDs.contains(commandID) {
            return L10n.text("快速链接", table: .launcher)
        }
        switch commandID {
        case "clipboard": return L10n.text("剪贴板", table: .launcher)
        case "screenshotArea", "screenshotFullScreen", "screenshotScroll", "screenshotOCR", "screenshotPin": return L10n.text("截图")
        case "link": return L10n.text("链接", table: .launcher)
        case "calculator", "conversion", "currency", "calculatorHistory":
            return L10n.text("计算与换算")
        case "files": return L10n.text("文件文档")
        case "applications": return L10n.text("APP 应用")
        case "plugins": return L10n.text("插件", table: .plugins)
        default: return nil
        }
    }

    private var typeLabel: String {
        if QuitAskyCommand.isResult(result) {
            return L10n.text("命令", table: .launcher, comment: "Result type")
        }
        if isQuicklinkResult {
            return L10n.text("快速链接", table: .launcher, comment: "Result type")
        }
        if result.target.kind == "plugin-result", !result.subtitle.isEmpty {
            return result.subtitle
        }
        if result.target.kind.hasPrefix("plugin-") {
            return L10n.text("插件", table: .plugins)
        }
        if result.target.kind == "search-command" {
            return L10n.text("命令", table: .launcher, comment: "Result type")
        }
        switch result.launcherRowSource {
        case .app:
            return "App"
        case .file:
            return presentation?.fileType ?? L10n.text("文件", table: .launcher, comment: "Result type")
        case .link:
            return L10n.text("链接", table: .launcher, comment: "Result type")
        case .clipboard:
            return L10n.text("剪贴板", table: .launcher, comment: "Result type")
        case .keyword:
            return L10n.text("命令", table: .launcher, comment: "Result type")
        case .calculator:
            return L10n.text("计算", table: .launcher, comment: "Result type")
        case .conversion:
            return L10n.text("单位换算", table: .launcher, comment: "Result type")
        case .currency:
            return L10n.text("汇率", table: .launcher, comment: "Result type")
        case .timeZone:
            return L10n.text("时区", table: .launcher, comment: "Result type")
        }
    }

    @ViewBuilder private var icon: some View {
        if result.target.kind == "calculator-history" {
            LauncherFunctionIcon(kind: .calculatorHistory)
        } else if result.target.kind.hasPrefix("plugin-") {
            LauncherFunctionIcon(kind: pluginIcon ?? .plugin)
        } else if result.target.kind == "search-command" {
            LauncherFunctionIcon(kind: .searchCommand(result.target.identifier))
        } else if result.target.kind == LauncherModel.fileSearchKind {
            LauncherFunctionIcon(kind: .files)
        } else if QuitAskyCommand.isResult(result) {
            LauncherFunctionIcon(kind: .quit)
        } else {
            sourceIcon
        }
    }

    @ViewBuilder private var sourceIcon: some View {
        switch result.launcherRowSource {
        case .app, .file:
            systemIcon(fallback: result.source == .file ? .files : .applications,
                       isApplication: result.launcherRowSource == .app)
        case .currency:
            if let flag = CurrencyPresentation.flag(for: result.target.identifier) {
                Text(flag).font(.system(size: LauncherLayout.rowIconSize))
                    .accessibilityLabel(CurrencyPresentation.name(for: result.target.identifier))
            } else {
                LauncherFunctionIcon(kind: .currency)
            }
        case .timeZone:
            LauncherFunctionIcon(kind: .timeZone)
        case .link:
            LauncherFunctionIcon(kind: .link)
        case .calculator:
            LauncherFunctionIcon(kind: .calculator)
        case .conversion:
            LauncherFunctionIcon(kind: .conversion)
        case .keyword:
            if isQuicklinkResult {
                if let quicklink {
                    QuicklinkArtwork(item: quicklink)
                } else {
                    LauncherFunctionIcon(kind: .quickLinks)
                }
            } else if let keyword, CommandIcon.Brand(rawValue: keyword) != nil {
                CommandIcon(keyword: keyword)
            } else if case .openURL = result.primaryAction {
                systemIcon(fallback: .link)
            } else {
                LauncherFunctionIcon(kind: .link)
            }
        case .clipboard:
            LauncherFunctionIcon(kind: .clipboard)
        }
    }

    @ViewBuilder private func systemIcon(fallback: LauncherFunctionIcon.Kind, isApplication: Bool = true) -> some View {
        if let icon = presentation?.icon {
            if isApplication {
                LauncherApplicationIcon(image: icon)
            } else {
                Image(nsImage: icon).resizable().scaledToFit()
            }
        } else {
            LauncherFunctionIcon(kind: fallback)
        }
    }
}

/// Caps a single child's width to `maxWidth` without expanding shorter content to fill `maxWidth`.
private struct CappedWidthLayout: Layout {
    let maxWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let cappedWidth = proposal.width.map { min($0, maxWidth) } ?? maxWidth
        return subview.sizeThatFits(ProposedViewSize(width: cappedWidth, height: proposal.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let subview = subviews.first else { return }
        let cappedWidth = min(bounds.width, maxWidth)
        subview.place(
            at: CGPoint(x: bounds.maxX, y: bounds.midY),
            anchor: .trailing,
            proposal: ProposedViewSize(width: cappedWidth, height: bounds.height)
        )
    }
}

struct QuicklinkArtwork: View {
    let item: Quicklink

    var body: some View {
        LauncherFunctionIcon(kind: .quicklinkIcon(item.iconSymbol))
    }
}

/// Scope artwork follows the same cache-only draw / background-load path as result rows.
struct LauncherSystemArtwork: View {
    let request: LauncherArtworkRequest
    let fallback: LauncherFunctionIcon.Kind
    var isApplicationRow = false
    @Environment(\.launcherCommandIconScale) private var commandScale
    @State private var loadedRequest: LauncherArtworkRequest?
    @State private var image: NSImage?

    var body: some View {
        let warm = ToolService.cachedLauncherPresentation(for: request)?.icon
        let icon = warm ?? (loadedRequest == request ? image : nil)
        Group {
            if let icon, case .systemIcon = request {
                // macOS artwork already includes the inset around the colored tile.
                Image(nsImage: icon).renderingMode(.original).resizable().scaledToFit()
                    .frame(width: LauncherLayout.rowIconSize, height: LauncherLayout.rowIconSize)
                    .scaleEffect(commandScale)
            } else if let icon, isApplicationRow {
                LauncherApplicationIcon(image: icon)
            } else if let icon {
                Image(nsImage: icon).resizable().scaledToFit()
            } else {
                LauncherFunctionIcon(kind: fallback)
            }
        }
        .task(id: request) {
            let value = await ToolService.loadLauncherPresentation(for: request)
            guard !Task.isCancelled else { return }
            image = value?.icon
            loadedRequest = request
        }
    }
}
