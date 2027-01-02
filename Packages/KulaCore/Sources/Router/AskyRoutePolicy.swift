import Contracts

extension AskyURLRoute {
    /// Canonical command for aliases that bypass the Launcher catalog.
    public var commandLink: AskyCommandLink? {
        switch self {
        case .command(let link): link
        case .clipboard: .init(.command, "clipboard")
        case .search, .settings: nil
        }
    }

    public var feature: AskyFeature? {
        guard let link = commandLink else { return nil }
        switch link.kind {
        case .command:
            return switch link.id {
            case "plugins": .plugins
            case let id where id.hasPrefix("screenshot"): .screenshot
            default: nil
            }
        case .plugin: return .plugins
        case .application, .quicklink, .quicklinkSelection, .fileSearch: return nil
        }
    }

    public var targetSource: DataSourceID? {
        guard let link = commandLink else { return nil }
        if let source = feature?.source { return source }
        switch link.kind {
        case .quicklink, .quicklinkSelection: return .quicklinks
        case .command:
            return switch link.id {
            case "quickLinks", "quicklink-create": .quicklinks
            case "clipboard": .clipboard
            default: nil
            }
        default: return nil
        }
    }
}
