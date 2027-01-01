import SwiftUI
import Theme

/// Only a hidden root may be partially built. Navigation always selects the full page.
enum SettingsPreparation {
    case firstRows, complete, visible
}

extension EnvironmentValues {
    @Entry var settingsPreparation: SettingsPreparation = .visible
}

/// Unified Settings detail router: every top-level tab consistently owns its own `SettingsPageScaffold`
/// (or `SettingsSubpageStack` of scaffolds), eliminating the previous double-switch special cases.
struct SettingsView: View {
    @Bindable var app: AppModel
    @Environment(\.colorScheme) private var scheme
    @Environment(SettingsSubpageChrome.self) private var chrome: SettingsSubpageChrome?

    @State private var prepared: SettingsPreparation?

    var body: some View {
        let selected = app.settingsRouter.selectedTab
        ZStack {
            if selected != .permissions {
                page(selected)
            }
            // Mount the expensive root once during idle time. A direct jump never
            // waits for preparation. Release it on departure just like any other tab.
            if let stage = selected == .permissions ? .visible : prepared {
                page(.permissions)
                    .environment(\.settingsPreparation, stage)
                    .opacity(selected == .permissions ? 1 : 0)
                    .allowsHitTesting(selected == .permissions)
                    .accessibilityHidden(selected != .permissions)
                    .disabled(selected != .permissions)
            }
        }
        .task(priority: .utility) {
            guard chrome != nil else { return }
            // Separate the initial rows and lower controls across run-loop turns.
            // Stop preparing the root as soon as it is selected.
            for stage in [SettingsPreparation.firstRows, .complete] {
                do { try await Task.sleep(for: .milliseconds(20)) } catch { return }
                guard app.settingsRouter.selectedTab != .permissions,
                      stage == .firstRows || prepared != nil else { return }
                prepared = stage
            }
        }
        .onChange(of: selected) { _, tab in if tab == .permissions { prepared = nil } }
    }

    private func page(_ tab: SettingsTab) -> some View {
        Group {
            switch tab {
            case .general:
                GeneralSettingsView(app: app)
            case .search, .calculator, .clipboard, .terminal, .extensions, .shortcuts,
                 .snippets, .calendar, .contacts, .chrome, .colorPicker, .screenshot, .commands, .apps, .builtIn, .quicklinks, .scriptCommands, .shortcutAliases:
                SettingsFeatureStack(app: app, tab: tab)
                    .id(tab)
            case .settingsPages:
                SettingsPageCommandsView(app: app)
            case .usage:
                UsageSettingsView(store: app.store)
            case .backup:
                BackupSettingsView(app: app)
            case .permissions:
                PermissionSettingsView(app: app)
            case .iCloudSync:
                iCloudSyncSettingsPage(app: app)
            case .about:
                AboutSettingsView(app: app)
            }
        }
        .toggleStyle(.settingsSwitch)
        .tint(SolidWindowPalette.actionFill(scheme))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .settingsTooltipOverlay()
        .environment(app.settingsToast)
    }
}
