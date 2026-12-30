import SwiftUI
import Contracts
import Theme
import ToolService

/// Prefers Asky's own command icons, then the source application.
struct DataSourceIcon: View {
    let source: DataSourceID

    @State private var loaded: (LauncherArtworkRequest, NSImage)?
    @Environment(\.colorScheme) private var scheme

    static func commandIcon(for source: DataSourceID) -> LauncherFunctionIcon.Kind? {
        switch source {
        case .snippets: .snippets
        case .calendar: .calendar
        case .contacts: .contacts
        case .askySettings: .calculator
        case .quicklinks: .quickLinks
        case .windowManagement: .windowManagement
        case .systemActions: .systemActions
        case .clipboard: .clipboard
        case .web: .link
        case .plugins: .plugin
        case .notepad: .notepad
        case .launcher: .applications
        case .reminders, .notes, .chrome, .shortcuts, .messages, .terminal, .maps, .memory, .conversations: nil
        }
    }

    var body: some View {
        let command = Self.commandIcon(for: source)
        let bundle = ToolService.dataSourceApplicationBundleID(source)
        let request: LauncherArtworkRequest? = command != nil
            ? nil : bundle.map { .application(bundleID: $0) }
        let warm = request.flatMap { ToolService.cachedLauncherPresentation(for: $0)?.icon }
        Group {
            if let icon = warm ?? (loaded?.0 == request ? loaded?.1 : nil) {
                Image(nsImage: icon).renderingMode(.original).resizable().scaledToFit()
            } else if source == .chrome {
                Image("Browser-chrome").renderingMode(.original).resizable().scaledToFit()
            } else if let command {
                LauncherFunctionIcon(kind: command)
            } else {
                Image(mingCute: fallbackSymbol, size: 14)
                    .foregroundStyle(ThemeColor.kIconSubtle.color(for: scheme))
                    .frame(width: 24, height: 24)
                    .background(ThemeColor.kInteractionHover.color(for: scheme),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
        }
        .task(id: request) {
            guard let request, warm == nil, let image = await ToolService.loadLauncherPresentation(for: request)?.icon,
                  !Task.isCancelled else { return }
            loaded = (request, image)
        }
    }

    private var fallbackSymbol: String {
        switch source {
        case .reminders: "checklist"
        case .notes: "note.text"
        case .shortcuts: "square.stack.3d.up"
        case .messages: "message"
        case .terminal: "terminal"
        case .maps: "map"
        case .plugins: "puzzlepiece.extension"
        case .calendar, .contacts, .chrome, .memory, .clipboard, .web, .snippets, .quicklinks,
             .windowManagement, .systemActions, .askySettings, .notepad, .conversations, .launcher: "tool"
        }
    }
}
