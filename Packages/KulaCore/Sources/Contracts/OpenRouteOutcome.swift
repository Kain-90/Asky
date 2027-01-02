import Foundation

/// Only local module switches. Data sharing and system permissions are never writable here.
public enum AskyFeature: String, CaseIterable, Sendable {
    case snippets, browserSearch, colorPicker, screenshot, contacts, plugins

    public var source: DataSourceID? {
        switch self {
        case .snippets: .snippets
        case .browserSearch: .chrome
        case .contacts: .contacts
        case .plugins: .plugins
        case .colorPicker, .screenshot: nil
        }
    }

    public var settingsTab: String {
        switch self {
        case .browserSearch: "chrome"
        case .plugins: "extensions"
        default: rawValue
        }
    }

    public var title: String {
        switch self {
        case .snippets: CoreLocalization.text("文本片段")
        case .browserSearch: CoreLocalization.text("浏览器搜索")
        case .colorPicker: CoreLocalization.text("取色器")
        case .screenshot: CoreLocalization.text("截图")
        case .contacts: CoreLocalization.text("通讯录")
        case .plugins: CoreLocalization.text("插件")
        }
    }

    public var disabledMessage: String {
        CoreLocalization.format("%@ 未开启", title) + " (asky://settings/\(settingsTab))"
    }
}

public enum OpenRouteOutcome: Sendable, Hashable {
    case opened, completed, pending, cancelled, busy, notFound
    case featureDisabled(AskyFeature)
    case commandDisabled(String, settingsTab: String)
    case sourceDisabled(DataSourceID)
    case permissionDenied(String)
    case failed(String)

    public var succeeded: Bool { self == .opened || self == .completed }
}
