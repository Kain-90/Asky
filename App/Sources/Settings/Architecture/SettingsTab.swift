import SwiftUI
import ToolService

/// Stable sidebar groups, independent of installed plugins.
enum SettingsSidebarGroup: String, CaseIterable, Identifiable {
    case core, launcher
    case features
    case system

    var id: String { rawValue }

    var title: String {
        switch self {
        case .core: L10n.text("通用")
        case .launcher: L10n.text("启动器")
        case .features: L10n.text("功能")
        case .system: L10n.text("高级")
        }
    }

    var tabs: [SettingsTab] {
        switch self {
        case .core: [.general, .shortcuts, .permissions]
        case .launcher: [.apps, .commands, .quicklinks]
        case .features: [.clipboard, .screenshot, .builtIn, .search, .calculator]
        case .system: [.extensions, .about]
        }
    }
}

/// Top-level Settings sidebar destinations.
enum SettingsTab: String, CaseIterable, Identifiable, Hashable {
    static var allCases: [SettingsTab] { SettingsSidebarGroup.allCases.flatMap(\.tabs) }

    case general = "advanced"
    case apps, builtIn, commands, quicklinks
    case clipboard, screenshot, search, calculator
    case extensions
    case shortcuts = "hotkey"
    case permissions
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: NSLocalizedString("通用", comment: "")
        case .search: SettingsPage.search.title
        case .apps: CommandsAndAliasesTab.app.title
        case .builtIn: CommandsAndAliasesTab.builtIn.title
        case .commands: CommandsAndAliasesTab.search.title
        case .quicklinks: CommandsAndAliasesTab.quicklinks.title
        case .calculator: L10n.text("计算与换算")
        case .clipboard: SettingsPage.clipboard.title
        case .screenshot: L10n.text("截图")
        case .extensions: SettingsPage.plugins.title
        case .shortcuts: NSLocalizedString("快捷键", comment: "")
        case .permissions: NSLocalizedString("系统权限", comment: "")
        case .about: NSLocalizedString("关于", comment: "")
        }
    }

    var moduleDescription: String {
        switch self {
        case .general: L10n.text("设置 Asky 的启动方式、外观和语言")
        case .shortcuts: L10n.text("自定义全局快捷键和 Asky 内的快捷键")
        case .permissions: L10n.text("查看和管理 Asky 使用的系统权限")
        case .apps: L10n.text("用别名或快捷键打开常用应用")
        case .builtIn: L10n.text("用内置指令打开网站或在站内搜索")
        case .commands: L10n.text("为启动器中的搜索功能设置别名和快捷键")
        case .quicklinks: L10n.text("创建自定义链接，快速打开网页或发起搜索")
        case .clipboard: L10n.text("查找并复用之前复制的文字、图片和文件")
        case .screenshot: L10n.text("区域、窗口与长图截图，支持标注、贴图和取字")
        case .search: L10n.text("搜索 Mac 上的文件和文件夹，选择要索引的目录")
        case .calculator: L10n.text("在启动器中做计算，换算单位、货币和时区")
        case .extensions: L10n.text("安装和更新插件，为 Asky 添加新功能")
        case .about: L10n.text("搜索与剪贴板，一个快捷键呼出")
        }
    }

    var sidebarIconAsset: String { "SettingsSidebar-" + rawValue }
    var headerIconAsset: String { "SettingsHeader-" + rawValue }

    /// Light or dark tiles that blur into dark surfaces need a hairline rim to stay defined.
    var iconNeedsDarkSurfaceRim: Bool {
        switch self {
        case .apps, .builtIn, .calculator, .screenshot: true
        default: false
        }
    }

    var iconAsset: String {
        switch self {
        case .general: "Settings-advanced"
        case .apps: SettingsPage.aliases.iconAsset
        case .commands: "MingCute-list_check"
        case .builtIn: SettingsPage.keywords.iconAsset
        case .quicklinks: "MingCute-link"
        case .calculator: "Calculator"
        case .screenshot: sidebarIconAsset
        case .search, .clipboard: "Settings-" + rawValue
        case .extensions: "Settings-plugins"
        case .shortcuts: "Settings-hotkey"
        case .permissions: "Settings-permissions"
        case .about: "Settings-about"
        }
    }
}

extension SettingsTab {
    var commandsTab: CommandsAndAliasesTab {
        CommandsAndAliasesTab.allCases.first { $0.sidebarTab == self } ?? .search
    }
}

/// Modules addressed by search and legacy deep links.
enum SettingsExtensionID: String, CaseIterable, Identifiable, Hashable {
    case search
    case clipboard
    case screenshot
    case builtIn
    case commands
    case plugins

    var id: String { rawValue }

    var sidebarTab: SettingsTab {
        switch self {
        case .search: .search
        case .clipboard: .clipboard
        case .screenshot: .screenshot
        case .commands: .commands
        case .plugins: .extensions
        case .builtIn: .builtIn
        }
    }

    @MainActor var descriptor: any SettingsExtensionDescriptor {
        SettingsExtensionRegistry.descriptor(for: self)
    }

    @MainActor var title: String { descriptor.title }
    @MainActor var subtitle: String { descriptor.subtitle }
}

/// Feature routes. The router removes the sidebar root before presenting a stack.
enum SettingsExtensionRoute: Hashable {
    case module(SettingsExtensionID)
    case searchIncludedFolders
    case searchExcludedDirectories
    case clipboardExcludedApps
}

/// Shared editor modes for the launcher pages.
enum CommandsAndAliasesTab: String, CaseIterable, Identifiable, Hashable {
    case search
    case builtIn
    case quicklinks
    case app

    var sidebarTab: SettingsTab {
        switch self {
        case .app: .apps
        case .builtIn: .builtIn
        case .search: .commands
        case .quicklinks: .quicklinks
        }
    }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .search: NSLocalizedString("搜索指令", comment: "")
        case .builtIn: NSLocalizedString("内置网页搜索", comment: "")
        case .quicklinks: NSLocalizedString("快速链接", comment: "")
        case .app: NSLocalizedString("应用", comment: "")
        }
    }
}

/// Type-safe deep-link destination anywhere in Settings.
enum SettingsDestination: Hashable {
    case pluginSettings(id: String, title: String, highlightID: String? = nil)
    case tab(SettingsTab, highlightID: String? = nil)
    case extensionModule(SettingsExtensionID, highlightID: String? = nil)
    case extensionPath([SettingsExtensionRoute], highlightID: String? = nil)
    case commands(tab: CommandsAndAliasesTab, editCommandID: String? = nil, editQuicklinkID: UUID? = nil, highlightID: String? = nil)
}

/// Compatibility enum preserving legacy page identifiers for external callers and regression tests.
enum SettingsPage: String, CaseIterable, Identifiable {
    case general = "advanced", search, clipboard, hotkey, aliases, keywords
    case permissions, plugins, about, author

    var id: String { rawValue }

    var title: String {
        switch self {
        case .search: L10n.text("文件搜索")
        case .clipboard: NSLocalizedString("剪贴板", comment: "")
        case .general: NSLocalizedString("通用", comment: "")
        case .hotkey: NSLocalizedString("快捷键", comment: "")
        case .aliases: NSLocalizedString("别名与快捷指令", comment: "")
        case .keywords: NSLocalizedString("指令与别名", comment: "")
        case .permissions: NSLocalizedString("系统权限", comment: "")
        case .plugins: NSLocalizedString("插件", comment: "")
        case .about: NSLocalizedString("关于", comment: "")
        case .author: NSLocalizedString("关于作者", comment: "")
        }
    }

    var iconAsset: String {
        "Settings-" + rawValue
    }

    var destination: SettingsDestination {
        switch self {
        case .general: .tab(.general)
        case .search: .extensionModule(.search)
        case .clipboard: .extensionModule(.clipboard)
        case .keywords: .commands(tab: .search)
        case .aliases: .commands(tab: .app)
        case .plugins: .extensionModule(.plugins)
        case .hotkey: .tab(.shortcuts)
        case .permissions: .tab(.permissions)
        case .about: .tab(.about)
        case .author: .tab(.about, highlightID: "about-author")
        }
    }

    static func resolve(_ id: String) -> Self {
        if id == "commands" { return .keywords }
        if id == "extensions" { return .plugins }
        if id == "shortcuts" { return .hotkey }
        return Self(rawValue: id) ?? .general
    }
}
