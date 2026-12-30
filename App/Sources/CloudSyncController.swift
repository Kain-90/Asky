import AppKit
import CloudSync
import Contracts
import Foundation
import LocalStore
import Observation
import os
import ToolService

/// Bridges AppModel's in-memory settings/preferences with CloudSync's strict whitelist.
/// Never reads or writes Keychain secrets, or machine-local paths.
@MainActor
final class AppSettingsSyncBridge: CloudSyncSettingsBridge {
    private weak var app: AppModel?
    private weak var controller: CloudSyncController?

    init(app: AppModel, controller: CloudSyncController? = nil) {
        self.app = app
        self.controller = controller
    }

    func attach(controller: CloudSyncController) {
        self.controller = controller
    }

    func exportWhitelistedSettings() async -> SyncedGeneralSettingsPayload? {
        guard let app else { return nil }
        let prefs = app.preferences
        let settings = app.settings
        return SyncedGeneralSettingsPayload(
            appearance: prefs.appearance,
            brandColor: prefs.brandColor,
            liquidGlass: prefs.liquidGlass,
            languageRaw: prefs.language.rawValue,
            launcherWindowModeRaw: prefs.launcherWindowMode.rawValue,
            launcherPopToRootBehaviorRaw: prefs.launcherPopToRootBehavior.rawValue,
            showFilesInRootSearch: prefs.showFilesInRootSearch,
            folderBackspaceBehaviorRaw: prefs.folderBackspaceBehavior.rawValue,
            defaultCurrencyCode: prefs.defaultCurrencyCode,
            defaultTimeZoneIdentifier: prefs.defaultTimeZoneIdentifier,
            useNumberGroupingSeparator: prefs.useNumberGroupingSeparator,
            screenColorFormatRaw: prefs.screenColorFormat.rawValue,
            browserSearchEnabled: prefs.browserSearchEnabled,
            colorPickerEnabled: prefs.colorPickerEnabled,
            contactsEnabled: prefs.contactsEnabled,
            calculatorHistoryRetentionDays: settings.calculatorHistoryRetentionDays,
            clipboardRetentionHours: settings.clipboardRetentionHours,
            clipboardEnabled: settings.clipboardEnabled,
            clipboardExcludedApps: settings.clipboardExcludedApps,
            snippetsEnabled: prefs.snippetsEnabled,
            snippetAutoExpandEnabled: prefs.snippetAutoExpandEnabled,
            snippetLayoutSettings: prefs.snippetLayoutSettings,
            notepadEnabled: prefs.notepadEnabled,
            showNotepadMenuBarIcon: prefs.showNotepadMenuBarIcon,
            updatedAt: controller?.settingsUpdatedAt ?? Date()
        )
    }

    func applyWhitelistedSettings(_ payload: SyncedGeneralSettingsPayload) async throws {
        guard let app else { return }
        let sanitized = payload.sanitized

        let applyBody = {
            self.controller?.settingsUpdatedAt = sanitized.updatedAt

            var prefs = app.preferences
            if let v = sanitized.appearance { prefs.appearance = v }
            if let v = sanitized.brandColor { prefs.brandColor = v }
            if let v = sanitized.liquidGlass { prefs.liquidGlass = v }
            if let raw = sanitized.languageRaw, let lang = ApplicationLanguage(rawValue: raw) {
                prefs.language = lang
            }
            if let raw = sanitized.launcherWindowModeRaw, let mode = LauncherWindowMode(rawValue: raw) {
                prefs.launcherWindowMode = mode
            }
            if let raw = sanitized.launcherPopToRootBehaviorRaw, let pop = LauncherPopToRootBehavior(rawValue: raw) {
                prefs.launcherPopToRootBehavior = pop
            }
            if let v = sanitized.showFilesInRootSearch { prefs.showFilesInRootSearch = v }
            if let raw = sanitized.folderBackspaceBehaviorRaw, let behavior = FolderBackspaceBehavior(rawValue: raw) {
                prefs.folderBackspaceBehavior = behavior
            }
            if let v = sanitized.defaultCurrencyCode { prefs.defaultCurrencyCode = v }
            if let v = sanitized.defaultTimeZoneIdentifier { prefs.defaultTimeZoneIdentifier = v }
            if let v = sanitized.useNumberGroupingSeparator { prefs.useNumberGroupingSeparator = v }
            if let raw = sanitized.screenColorFormatRaw, let fmt = ScreenColorFormat(rawValue: raw) {
                prefs.screenColorFormat = fmt
            }
            if let v = sanitized.browserSearchEnabled { prefs.browserSearchEnabled = v }
            if let v = sanitized.colorPickerEnabled { prefs.colorPickerEnabled = v }
            if let v = sanitized.contactsEnabled { prefs.contactsEnabled = v }
            if let v = sanitized.snippetsEnabled { prefs.snippetsEnabled = v }
            if let v = sanitized.snippetAutoExpandEnabled { prefs.snippetAutoExpandEnabled = v }
            if let v = sanitized.snippetLayoutSettings { prefs.snippetLayoutSettings = v }
            if let v = sanitized.notepadEnabled { prefs.notepadEnabled = v }
            if let v = sanitized.showNotepadMenuBarIcon { prefs.showNotepadMenuBarIcon = v }

            if prefs != app.preferences {
                app.preferences = prefs
            }

            var settings = app.settings
            if let v = sanitized.calculatorHistoryRetentionDays { settings.calculatorHistoryRetentionDays = v }
            if let v = sanitized.clipboardRetentionHours { settings.clipboardRetentionHours = v }
            if let v = sanitized.clipboardEnabled { settings.clipboardEnabled = v }
            if let v = sanitized.clipboardExcludedApps { settings.clipboardExcludedApps = v }

            if settings != app.settings {
                app.settings = settings
            }
        }

        if let controller {
            controller.withRemoteSyncGuard(applyBody)
        } else {
            applyBody()
        }
    }

}

/// Main-actor controller connecting `CloudSyncCoordinator` to AppModel and Settings UI.
@MainActor @Observable
final class CloudSyncController {
    @ObservationIgnored private static let logger = Logger(subsystem: "app.asky", category: "CloudSync")
    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private let coordinator: CloudSyncCoordinator
    @ObservationIgnored private let settingsBridge: AppSettingsSyncBridge
    @ObservationIgnored private(set) var isApplyingRemoteSync = false
    @ObservationIgnored var settingsUpdatedAt: Date = Date()

    @ObservationIgnored private var enableCheck: Task<Void, Never>?
    private(set) var preferences: CloudSyncPreferences
    private(set) var status: CloudSyncStatusSnapshot
    private var recheckingAvailability = false

    init(app: AppModel) {
        self.app = app
        let bridge = AppSettingsSyncBridge(app: app)
        self.settingsBridge = bridge
        let checker = SystemCloudSyncEntitlementChecker()
        self.coordinator = CloudSyncCoordinator(
            store: app.store,
            settingsBridge: bridge,
            entitlementChecker: checker,
            allowICloudDriveFallback: true
        )
        let loadedPrefs = app.store.codableSetting(
            CloudSyncPreferences.storageKey,
            as: CloudSyncPreferences.self
        ) ?? CloudSyncPreferences()
        self.preferences = loadedPrefs
        let entitled = checker.checkCloudKitEntitlement(expectedContainerID: CloudSyncConstants.defaultContainerID)
        let initialBackend: CloudSyncBackendKind = entitled ? .cloudKit : .iCloudDrive
        let initialAvailability: CloudSyncAvailability = {
            if entitled { return .available }
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(
                atPath: ICloudDriveSyncBackend.defaultCloudDocsURL.path,
                isDirectory: &isDir
            ), isDir.boolValue {
                return .available
            }
            return .accountUnavailable(reason: "iCloudDriveUnavailable")
        }()
        let initialPhase: CloudSyncPhase = {
            if !loadedPrefs.isEnabled { return .disabled }
            return initialAvailability.isAvailable ? .idle : .unavailable(initialAvailability)
        }()
        self.status = CloudSyncStatusSnapshot(
            phase: initialPhase,
            availability: initialAvailability,
            backendKind: initialBackend
        )
        bridge.attach(controller: self)
        app.notepadModel.onLocalMutation = { [weak self] in
            self?.notifyLocalChange(.notepad)
        }
    }

    func withRemoteSyncGuard(_ body: () -> Void) {
        let previous = isApplyingRemoteSync
        isApplyingRemoteSync = true
        defer { isApplyingRemoteSync = previous }
        body()
    }

    var viewState: iCloudSyncViewState {
        let canEnable = status.availability.isAvailable
        return iCloudSyncViewState(
            isEnabled: preferences.isEnabled,
            syncNotepad: preferences.syncNotepad,
            syncSnippets: preferences.syncSnippets,
            syncSettings: preferences.syncSettings,
            displayState: resolvedDisplayState,
            backendKind: status.backendKind,
            canEnable: canEnable,
            lastSyncedAt: status.lastSyncedAt,
            pendingCount: status.pendingUploadCount,
            recheckingAvailability: recheckingAvailability
        )
    }

    var viewActions: iCloudSyncViewActions {
        iCloudSyncViewActions(
            setEnabled: { [weak self] enabled in
                self?.setEnabledFromSettings(enabled)
            },
            setSyncNotepad: { [weak self] enabled in
                self?.updatePreferences(\.syncNotepad, enabled)
            },
            setSyncSnippets: { [weak self] enabled in
                self?.updatePreferences(\.syncSnippets, enabled)
            },
            setSyncSettings: { [weak self] enabled in
                self?.updatePreferences(\.syncSettings, enabled)
            },
            syncNow: { [weak self] in
                self?.syncNow()
            },
            openSystemPermissionSettings: { [weak self] in
                self?.openSystemPermissionSettings()
            },
            openSystemICloudSettings: { [weak self] in
                self?.openSystemICloudSettings()
            },
            recheckAvailability: { [weak self] in
                self?.recheckAvailabilityAndSync()
            },
            revealSyncFolderInFinder: { [weak self] in
                self?.revealSyncFolderInFinder()
            }
        )
    }

    func start() {
        Task { @MainActor [weak self, coordinator] in
            await coordinator.setStatusHandler { [weak self] snapshot in
                Task { @MainActor [weak self] in
                    self?.status = snapshot
                }
            }
            await coordinator.setRemoteChangesAppliedHandler { [weak self] domains in
                Task { @MainActor [weak self] in
                    self?.handleRemoteChangesApplied(domains)
                }
            }
            let loaded = await coordinator.loadPreferences()
            self?.preferences = loaded
            await coordinator.start()
            let current = await coordinator.currentStatus()
            self?.status = current
        }
    }

    func stop() {
        Task { [coordinator] in
            await coordinator.stop()
        }
    }

    func refreshAvailability(probeAccess: Bool = false) async {
        _ = await coordinator.refreshAvailability(probeAccess: probeAccess)
        preferences = await coordinator.loadPreferences()
        status = await coordinator.currentStatus()
    }

    func handleAppDidBecomeActive() {
        Task { @MainActor [weak self, coordinator] in
            guard let self else { return }
            let checked = await coordinator.refreshAvailability(probeAccess: false)
            self.status = await coordinator.currentStatus()
            if self.preferences.isEnabled && checked.isAvailable {
                await coordinator.syncNow()
            }
        }
    }

    // Check access before revealing the content section or persisting an enable request.
    private func setEnabledFromSettings(_ enabled: Bool) {
        enableCheck?.cancel()
        guard enabled else {
            updatePreferences(\.isEnabled, false)
            return
        }
        enableCheck = Task { [weak self, coordinator] in
            let availability = await coordinator.refreshAvailability(probeAccess: true)
            let snapshot = await coordinator.currentStatus()
            guard !Task.isCancelled, let self else { return }
            status = snapshot
            guard availability.isAvailable else {
                reportSettingsFailure()
                return
            }
            updatePreferences(\.isEnabled, true)
        }
    }

    func recheckAvailabilityAndSync() {
        guard !recheckingAvailability else { return }
        recheckingAvailability = true
        Task { @MainActor [weak self, coordinator] in
            guard let self else { return }
            let feedback = SettingsRefreshFeedback()
            defer { recheckingAvailability = false }
            let checked = await coordinator.refreshAvailability(probeAccess: true)
            self.preferences = await coordinator.loadPreferences()
            self.status = await coordinator.currentStatus()
            if self.preferences.isEnabled && checked.isAvailable {
                await coordinator.start()
                await coordinator.syncNow()
                self.status = await coordinator.currentStatus()
            }
            self.reportSettingsFailure()
            await feedback.waitIfNeeded()
        }
    }

    @discardableResult
    private func reportSettingsFailure() -> Bool {
        guard let app else { return false }
        return resolvedDisplayState.reportFailure(to: app.settingsToast, actions: viewActions)
    }

    func openSystemPermissionSettings() {
        let primary = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")
        let fallback = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
        if let primary, NSWorkspace.shared.open(primary) {
            return
        }
        if let fallback {
            _ = NSWorkspace.shared.open(fallback)
        }
    }

    func openSystemICloudSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.systempreferences.AppleIDSettings") {
            _ = NSWorkspace.shared.open(url)
        }
    }

    func revealSyncFolderInFinder() {
        Task { @MainActor [coordinator] in
            let targetURL = await coordinator.iCloudDriveSyncDirectoryURL
                ?? ICloudDriveSyncBackend.defaultSyncDirectoryURL
            let fm = FileManager.default
            if fm.fileExists(atPath: targetURL.path) {
                NSWorkspace.shared.activateFileViewerSelecting([targetURL])
            } else {
                let parent = targetURL.deletingLastPathComponent()
                if fm.fileExists(atPath: parent.path) {
                    NSWorkspace.shared.open(parent)
                }
            }
        }
    }

    func notifyLocalChange(_ domain: CloudSyncDomain) {
        guard !isApplyingRemoteSync else { return }
        if domain == .settings {
            settingsUpdatedAt = Date()
        }
        Task { [coordinator] in
            await coordinator.scheduleSync(domains: [domain])
        }
    }

    func syncNow() {
        Task { [weak self, coordinator] in
            await coordinator.syncNow()
            self?.status = await coordinator.currentStatus()
            self?.reportSettingsFailure()
        }
    }

    private func updatePreferences(_ key: WritableKeyPath<CloudSyncPreferences, Bool>, _ enabled: Bool) {
        guard preferences[keyPath: key] != enabled else { return }
        preferences[keyPath: key] = enabled
        Task { @MainActor [weak self, coordinator, updated = preferences] in
            await coordinator.updatePreferences(updated)
            let snapshot = await coordinator.currentStatus()
            guard let self else { return }
            status = snapshot
            // Ignore a completed enable if the user has since turned the item or sync off.
            guard enabled, preferences.isEnabled, preferences[keyPath: key] else { return }
            if reportSettingsFailure() { updatePreferences(key, false) }
        }
    }

    private func handleRemoteChangesApplied(_ domains: Set<CloudSyncDomain>) {
        guard let app else { return }
        if domains.contains(.notepad) {
            Task { await app.notepadModel.reloadFromStore() }
        }
        if domains.contains(.snippets) {
            withRemoteSyncGuard {
                app.notifySnippetsChangedFromTool()
            }
        }
        if domains.contains(.settings) {
            app.onSettingsChange?()
        }
    }

    private var resolvedDisplayState: iCloudSyncDisplayState {
        switch status.availability {
        case .entitlementUnavailable:
            return .entitlementUnavailable
        case .permissionDenied(let reason):
            return .permissionDenied(reason)
        case .accountUnavailable(let reason):
            return .accountUnavailable(normalizedAccountReason(reason))
        case .available:
            break
        }
        if !preferences.isEnabled {
            return .disabled
        }
        switch status.phase {
        case .disabled:
            return .disabled
        case .unavailable(let availability):
            switch availability {
            case .entitlementUnavailable:
                return .entitlementUnavailable
            case .permissionDenied(let reason):
                return .permissionDenied(reason)
            case .accountUnavailable(let reason):
                return .accountUnavailable(normalizedAccountReason(reason))
            case .available:
                return .idle
            }
        case .idle:
            return .idle
        case .syncing:
            return .syncing
        case .error(let message):
            return .error(sanitizedErrorMessage(message))
        }
    }

    private func sanitizedErrorMessage(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            Self.logger.error("CloudSync error: \(trimmed, privacy: .public)")
        }
        return ""
    }

    private func normalizedAccountReason(_ reason: String) -> String {
        switch reason {
        case "noAccount", "couldNotDetermine", "unknown", "iCloudDriveUnavailable":
            return ""
        default:
            return reason
        }
    }
}

extension AppModel {
    func notifyCloudSyncSettingsChanged() {
        cloudSync.notifyLocalChange(.settings)
    }

    func notifyCloudSyncSnippetsChanged() {
        cloudSync.notifyLocalChange(.snippets)
    }

    func notifyCloudSyncNotepadChanged() {
        cloudSync.notifyLocalChange(.notepad)
    }
}
