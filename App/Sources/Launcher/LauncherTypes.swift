import AppKit
import Contracts
import DirectActions
import Router
import Search
import SwiftUI
import Theme
import ToolService

enum LauncherFilter: String, CaseIterable, Identifiable {
    case all, applications, files, quickLinks, calculator, conversion, currency, calculatorHistory, plugins
    static let commands: [(String, String, String)] = [
        ("plugins", "搜索插件", ""),
        ("calculator", "计算", "math"),
        ("conversion", "单位换算", "unit"),
        ("currency", "汇率", "fx"),
        ("calculatorHistory", "计算与换算历史", "calc"),
        ("files", "搜索文件", "file"),
        ("applications", "搜索应用", "app"),
        ("quickLinks", "搜索快速链接", "ql"),
    ]
    init?(commandID: String) {
        guard commandID != "all", let value = Self(rawValue: commandID) else { return nil }
        self = value
    }
    var id: String { rawValue }
    /// All sources stay compact; choosing a category requests a larger searchable list.
    static let categoryLimit = 200
    var providerLimit: Int { self == .all ? 8 : Self.categoryLimit }
    var displayLimit: Int { self == .all ? 40 : Self.categoryLimit }
    var title: String {
        switch self {
        case .plugins: "插件"
        case .calculator: "计算"
        case .conversion: "单位换算"
        case .currency: "汇率"
        case .calculatorHistory: "计算与换算历史"
        case .all: "全部"
        case .applications: "应用"
        case .files: "文件"
        case .quickLinks: "快速链接"
        }
    }
    func includes(_ source: SearchSource) -> Bool {
        switch self {
        case .plugins: source == .keyword
        case .calculator, .calculatorHistory: source == .calculator
        case .conversion: source == .conversion
        case .currency: source == .currency
        case .all: true
        case .applications: source == .app
        case .files: source == .file
        case .quickLinks: source == .keyword
        }
    }
}

/// Selection backgrounds and floating controls sit closer to the edge than text and icons.
enum GlassWindowLayout {
    static let edgeInset: CGFloat = 8
    static let contentInset: CGFloat = 16
}

enum LauncherLayout {
    // Keep empty and populated fields aligned to the populated search layout.
    static let topInsetFraction: CGFloat = 0.13
    static let bottomClearance: CGFloat = 24
    static let inputHeight: CGFloat = 64
    static let inputFontSize: CGFloat = 18
    static let secondaryHeaderHeight: CGFloat = 52
    static let toolbarWidth = WindowMetrics.launcherWidth
    static let iconSpacing: CGFloat = 10
    static let searchIconSize: CGFloat = 22
    static let shellCornerRadius: CGFloat = 24
    // Compact, single-line results with balanced hierarchy for title, inline metadata and command tags.
    static let answerCardHeight: CGFloat = 124
    static let answerCardSpacing: CGFloat = 6
    static let rowHeight: CGFloat = 40
    static let rowIconSize: CGFloat = 24
    static let expandedHeight: CGFloat = 480

    static func expandedHeight(forVisibleHeight height: CGFloat) -> CGFloat {
        let available = floor(height * (1 - topInsetFraction) - bottomClearance)
        return min(expandedHeight, max(inputHeight, available))
    }

    static let sectionHeaderHeight: CGFloat = 32
    static let rowSpacing: CGFloat = 0
    static let listHorizontalPadding = GlassWindowLayout.edgeInset
    static let actionBarHeight: CGFloat = 56
    static let searchableActionsMenuWidth: CGFloat = 350
    static let searchableActionsMenuMaxHeight: CGFloat = 280
    static let listTopPadding = GlassWindowLayout.edgeInset
    static let listBottomPadding = GlassWindowLayout.edgeInset
    static let rowHorizontalPadding = GlassWindowLayout.contentInset - listHorizontalPadding
    static let rowCornerRadius: CGFloat = 10
}

/// Shared typography scale across Launcher results, command tags, section headers and action chrome.
enum LauncherTypography {
    static let rowTitleSize: CGFloat = 14.5
    static let rowSubtitleSize: CGFloat = 13
    static let rowTagSize = rowSubtitleSize
    static let rowAccessorySize = rowSubtitleSize
    static let sectionHeaderSize: CGFloat = 11
    static let actionBarSize: CGFloat = 13
    static let menuRowSize: CGFloat = 13.5

    static let rowTitle = Font.system(size: rowTitleSize)
    static let rowTitleMedium = Font.system(size: rowTitleSize, weight: .medium)
    static let rowSubtitle = Font.system(size: rowSubtitleSize)
    static let rowTag = Font.system(size: rowTagSize, weight: .medium)
    static let rowAccessory = Font.system(size: rowAccessorySize)
    static let sectionHeader = Font.system(size: sectionHeaderSize, weight: .medium)
    static let actionBarTitle = Font.system(size: actionBarSize, weight: .medium)
    static let menuRowTitle = Font.system(size: menuRowSize)
}

/// Transient surfaces outside the single launcher shell.
struct LauncherChrome: Equatable {
    var toast: StatusToast?
}

/// Only the shell/header survive hiding. A new session mounts fresh result content.
@MainActor @Observable
final class LauncherPresentationState {
    var isPresented = false
    var sessionID = UUID()
    var maxShellHeight = LauncherLayout.expandedHeight
    var isClipboard = false
    var hasExpanded = false
    var statusHeight: CGFloat = 0
}

/// Feature-domain plugin contract for `LauncherModel`.
/// New launcher domains implement this protocol in their own `LauncherModel+<Domain>.swift` file
/// and register once in `LauncherModel.domainHandlers`.
@MainActor
protocol LauncherDomainHandler {
    /// Contributes direct results during root search (`filter == .all`).
    func rootSearchResults(for trimmedQuery: String, pinyinQuery: [UInt8]?, in model: LauncherModel) -> [SearchResult]

    /// Handles executing a `SearchResult` belonging to this domain. Returns `true` if handled.
    func execute(_ result: SearchResult, action: ResultAction, in model: LauncherModel) -> Bool

    /// Returns the primary action bar item for a `SearchResult` belonging to this domain.
    func primaryAction(for result: SearchResult, action: ResultAction, in model: LauncherModel) -> LauncherAction?

    /// Returns the secondary actions menu items for a `SearchResult` belonging to this domain.
    func secondaryActions(for result: SearchResult, in model: LauncherModel) -> [LauncherAction]?

    /// Performs a domain-specific `LauncherAction`. Returns `true` if handled.
    func performLauncherAction(_ action: LauncherAction, for result: SearchResult?, in model: LauncherModel) -> Bool
}

extension LauncherDomainHandler {
    func rootSearchResults(for trimmedQuery: String, pinyinQuery: [UInt8]?, in model: LauncherModel) -> [SearchResult] {
        []
    }

    func execute(_ result: SearchResult, action: ResultAction, in model: LauncherModel) -> Bool {
        false
    }

    func primaryAction(for result: SearchResult, action: ResultAction, in model: LauncherModel) -> LauncherAction? {
        nil
    }

    func secondaryActions(for result: SearchResult, in model: LauncherModel) -> [LauncherAction]? {
        nil
    }

    func performLauncherAction(_ action: LauncherAction, for result: SearchResult?, in model: LauncherModel) -> Bool {
        false
    }
}
