import Foundation

/// Only local module switches. Data sharing and system permissions are never writable here.
public enum AskyFeature: String, CaseIterable, Sendable {
    case screenshot, plugins

    public var source: DataSourceID? {
        switch self {
        case .plugins: .plugins
        case .screenshot: nil
        }
    }

    public var settingsTab: String {
        switch self {
        case .plugins: "extensions"
        default: rawValue
        }
    }

    public var title: String {
        switch self {
        case .screenshot: CoreLocalization.text("截图")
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
