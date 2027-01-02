import SwiftUI
import ToolService

/// Shared palette for settings and fallback tool tiles.
enum ToolIconPalette {
    static let red = Color(.sRGB, red: 226 / 255, green: 72 / 255, blue: 72 / 255, opacity: 1)
    static let orange = Color(.sRGB, red: 203 / 255, green: 147 / 255, blue: 66 / 255, opacity: 1)
    static let cyan = Color(.sRGB, red: 67 / 255, green: 149 / 255, blue: 211 / 255, opacity: 1)
    static let blue = Color(.sRGB, red: 84 / 255, green: 114 / 255, blue: 191 / 255, opacity: 1)
    static let green = Color(.sRGB, red: 77 / 255, green: 160 / 255, blue: 96 / 255, opacity: 1)
    static let teal = Color(.sRGB, red: 50 / 255, green: 156 / 255, blue: 153 / 255, opacity: 1)
    static let pink = Color(.sRGB, red: 193 / 255, green: 107 / 255, blue: 142 / 255, opacity: 1)
    static let indigo = Color(.sRGB, red: 97 / 255, green: 96 / 255, blue: 162 / 255, opacity: 1)
    static let purple = Color(.sRGB, red: 122 / 255, green: 91 / 255, blue: 186 / 255, opacity: 1)
}

extension PluginIconColor {
    var tileColor: Color {
        switch self {
        case .blue: ToolIconPalette.blue
        case .orange: ToolIconPalette.orange
        case .cyan: ToolIconPalette.cyan
        case .green: ToolIconPalette.green
        case .teal: ToolIconPalette.teal
        case .pink: ToolIconPalette.pink
        case .indigo: ToolIconPalette.indigo
        case .purple: ToolIconPalette.purple
        case .red: ToolIconPalette.red
        }
    }
}

/// Includes every symbol supported by earlier Quicklinks.
enum QuicklinkIconCatalog {
    static let symbols = [
        "link", "globe", "magnifyingglass", "bookmark", "star", "bolt",
        "folder", "doc.text", "book", "calendar", "map", "pin",
        "terminal", "chevron.left.forwardslash.chevron.right", "square.grid.2x2", "rectangle.3.group", "macwindow.on.rectangle", "tray.full",
        "bubble.left.and.bubble.right", "video", "music.note", "photo", "paintbrush", "sparkles",
    ]

    static func resolve(_ symbol: String?) -> String {
        guard let symbol, symbols.contains(symbol) else { return "link" }
        return symbol
    }
}

extension EnvironmentValues {
    @Entry var launcherCommandIconScale: CGFloat = 1
}

/// The artwork includes its own tile. Commands without artwork
/// keep the original MingCute treatment.
struct LauncherFunctionIcon: View {
    struct Kind {
        let assetName: String?
        let logo: NSImage?
        let symbol: String
        let background: Color
        let gradientEnd: Color?

        private init(_ key: String?, _ symbol: String, _ background: Color, gradientEnd: Color? = nil, logo: NSImage? = nil) {
            self.gradientEnd = gradientEnd
            self.logo = logo
            self.assetName = key.map { "Launcher-" + $0 }
            self.symbol = symbol
            self.background = background
        }

        private init(assetName: String, symbol: String, background: Color) {
            self.gradientEnd = nil
            self.logo = nil
            self.assetName = assetName
            self.symbol = symbol
            self.background = background
        }

        static let applications = Kind("applications", "app.badge", ToolIconPalette.blue)
        static let files = Kind("files", "folder", ToolIconPalette.orange)
        static let link = Kind("link", "link", ToolIconPalette.teal)
        static let quicklinkCreate = Kind("quicklink-create", "link", ToolIconPalette.purple)
        static let quickLinks = Kind("quickLinks", "link", ToolIconPalette.purple)
        static let plugin = Kind("plugin", "tool", ToolIconPalette.blue)
        static let plugins = Kind("plugins", "puzzlepiece.extension", ToolIconPalette.purple)
        static let quit = Kind("quit-asky", "power", ToolIconPalette.red)
        static let screenshotArea = Kind("screenshotArea", "photo", ToolIconPalette.blue)
        static let screenshotFullScreen = Kind("screenshotFullScreen", "display", ToolIconPalette.blue)
        static let screenshotScroll = Kind("screenshotScroll", "arrow.up.and.down", ToolIconPalette.indigo)
        static let screenshotOCR = Kind("screenshotOCR", "scan-text", ToolIconPalette.teal)
        static let screenshotPin = Kind("screenshotPin", "pin", ToolIconPalette.orange)
        static let calculator = Kind("calculator", "equal.square", ToolIconPalette.cyan)
        static let calculatorHistory = Kind("calculatorHistory", "equal.square", ToolIconPalette.cyan)
        static let conversion = Kind("conversion", "arrow.left.arrow.right", ToolIconPalette.cyan)
        static let currency = Kind("currency", "arrow.left.arrow.right", ToolIconPalette.cyan)
        static let timeZone = Kind("timeZone", "arrow.left.arrow.right", ToolIconPalette.cyan)
        static let clipboard = Kind("clipboard", "doc.on.clipboard", ToolIconPalette.cyan)

        static func permissionFallback(_ symbol: String, asset: String? = nil) -> Self {
            guard let asset else { return Kind(nil, symbol, ToolIconPalette.teal) }
            return Kind(assetName: asset, symbol: symbol, background: ToolIconPalette.teal)
        }

        static func pluginCommand(_ command: PluginCommand?, logo: NSImage?) -> Self {
            if let icon = command?.icon {
                return Kind(nil, icon.symbol, (command?.iconColor ?? .blue).tileColor)
            }
            guard let logo else { return .plugin }
            return Kind(nil, "tool", ToolIconPalette.blue, logo: logo)
        }

        static func searchCommand(_ id: String) -> Self {
            switch id {
            case "clipboard": .clipboard
            case "screenshotArea": .screenshotArea
            case "screenshotFullScreen": .screenshotFullScreen
            case "screenshotScroll": .screenshotScroll
            case "screenshotOCR": .screenshotOCR
            case "screenshotPin": .screenshotPin
            case "calculator": .calculator
            case "conversion": .conversion
            case "currency": .currency
            case "calculatorHistory": .calculatorHistory
            case "link": .link
            case "quickLinks": .quickLinks
            case "quicklink-create": .quicklinkCreate
            case "plugins": .plugins
            case "files": .files
            case "applications": .applications
            default: .plugin
            }
        }

        static func quicklinkIcon(_ symbol: String?) -> Self {
            // Match the purple gradient in Launcher-quickLinks without its search badge.
            Kind(nil, QuicklinkIconCatalog.resolve(symbol),
                 Color(.sRGB, red: 152 / 255, green: 110 / 255, blue: 1, opacity: 1),
                 gradientEnd: Color(.sRGB, red: 105 / 255, green: 60 / 255, blue: 230 / 255, opacity: 1))
        }
    }

    let kind: Kind
    @Environment(\.launcherCommandIconScale) private var commandScale

    var body: some View {
        Group {
            if let image = kind.logo ?? kind.assetName.flatMap({ NSImage(named: $0) }) {
                Image(nsImage: image).renderingMode(.original).resizable().scaledToFit()
            } else {
                ZStack {
                    let tile = LauncherIconClip(radius: LauncherIconTile.toolCornerRadius)
                    if let end = kind.gradientEnd {
                        tile.fill(LinearGradient(colors: [kind.background, end], startPoint: .top, endPoint: .bottom))
                    } else {
                        tile.fill(kind.background)
                    }
                    Image(mingCute: kind.symbol, size: 16)
                        .resizable().scaledToFit()
                        .frame(width: 16, height: 16)
                        .foregroundStyle(.white)
                }
            }
        }
        .frame(width: LauncherIconTile.size, height: LauncherIconTile.size)
        .scaleEffect(commandScale)
        .fixedSize()
        .frame(width: LauncherLayout.rowIconSize, height: LauncherLayout.rowIconSize)
    }
}

/// Action icons compare command artwork by identity so a re-render never swaps logos.
extension LauncherFunctionIcon.Kind: Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.assetName == rhs.assetName && lhs.symbol == rhs.symbol
            && lhs.background == rhs.background && lhs.gradientEnd == rhs.gradientEnd && lhs.logo === rhs.logo
    }
}
