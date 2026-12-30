import Foundation
import Testing
import CloudSync
import LocalStore

@Suite("Settings CloudSync tests")
struct SettingsCloudSyncTests {
    private struct LocalOnlyHostState: Equatable, Sendable {
        var terminalWorkingDirectory: String
        var fileScopes: [String]
        var excludedDirectories: [String]
        var generatedFilesDirectory: String
        var chromeBookmarkFolderAccess: [String]
        var windowX: Double
        var windowY: Double
        var windowWidth: Double
        var windowHeight: Double
        var keychainAPIKeys: [String: String]
    }

    private actor MockHostSettingsBridge: CloudSyncSettingsBridge {
        var whitelisted: SyncedGeneralSettingsPayload
        var localOnly: LocalOnlyHostState

        init(whitelisted: SyncedGeneralSettingsPayload, localOnly: LocalOnlyHostState) {
            self.whitelisted = whitelisted
            self.localOnly = localOnly
        }

        func updateWhitelisted(_ updated: SyncedGeneralSettingsPayload) {
            whitelisted = updated
        }

        func snapshot() -> (whitelisted: SyncedGeneralSettingsPayload, localOnly: LocalOnlyHostState) {
            (whitelisted, localOnly)
        }

        func exportWhitelistedSettings() async -> SyncedGeneralSettingsPayload? {
            whitelisted
        }

        func applyWhitelistedSettings(_ payload: SyncedGeneralSettingsPayload) async throws {
            whitelisted = payload
        }
    }

    @Test("Whitelisted settings sync while preserving local paths and Keychain secrets")
    func whitelistedSettingsSyncAndIsolateLocalSecrets() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("cloudsync-settings-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let storeA = try LocalStore(root: base.appendingPathComponent("MacA", isDirectory: true))
        let storeB = try LocalStore(root: base.appendingPathComponent("MacB", isDirectory: true))
        let server = InMemoryCloudServer()

        let localStateA = LocalOnlyHostState(
            terminalWorkingDirectory: "/Users/alice/dev/asky",
            fileScopes: ["/Users/alice/Documents", "/Users/alice/Code"],
            excludedDirectories: ["/Users/alice/PrivateVault"],
            generatedFilesDirectory: "/Users/alice/Generated",
            chromeBookmarkFolderAccess: ["Profile 1/WorkBookmarks"],
            windowX: 120,
            windowY: 240,
            windowWidth: 900,
            windowHeight: 620,
            keychainAPIKeys: [
                "prov-openai": "sk-alice-keychain-secret-111",
                "prov-proxy": "sk-alice-proxy-secret-222"
            ]
        )
        let localStateB = LocalOnlyHostState(
            terminalWorkingDirectory: "/Users/bob/workspace",
            fileScopes: ["/Users/bob/Projects"],
            excludedDirectories: ["/Users/bob/Confidential"],
            generatedFilesDirectory: "/Users/bob/Exports",
            chromeBookmarkFolderAccess: ["Default/PersonalBookmarks"],
            windowX: 480,
            windowY: 360,
            windowWidth: 1120,
            windowHeight: 740,
            keychainAPIKeys: [
                "prov-openai": "sk-bob-local-keychain-999",
                "prov-proxy": "sk-bob-local-proxy-888"
            ]
        )

        let t0 = Date(timeIntervalSince1970: 1_700_020_000)
        let t1 = Date(timeIntervalSince1970: 1_700_020_100)

        let bridgeA = MockHostSettingsBridge(
            whitelisted: SyncedGeneralSettingsPayload(appearance: "light", updatedAt: t0),
            localOnly: localStateA
        )
        let bridgeB = MockHostSettingsBridge(
            whitelisted: SyncedGeneralSettingsPayload(appearance: "light", updatedAt: t0),
            localOnly: localStateB
        )

        let coordA = CloudSyncCoordinator(
            store: storeA,
            settingsBridge: bridgeA,
            entitlementChecker: StubCloudSyncEntitlementChecker(isEntitled: true),
            transport: await server.makeTransport(deviceID: "MacA"),
            debounceNanoseconds: 20_000_000
        )
        let coordB = CloudSyncCoordinator(
            store: storeB,
            settingsBridge: bridgeB,
            entitlementChecker: StubCloudSyncEntitlementChecker(isEntitled: true),
            transport: await server.makeTransport(deviceID: "MacB"),
            debounceNanoseconds: 20_000_000
        )

        let prefs = CloudSyncPreferences(
            isEnabled: true,
            syncNotepad: false,
            syncSnippets: false,
            syncSettings: true
        )
        await coordA.updatePreferences(prefs)
        await coordB.updatePreferences(prefs)

        // Mac A updates general whitelisted settings.
        let updatedA = SyncedGeneralSettingsPayload(
            appearance: "dark",
            brandColor: "indigo",
            liquidGlass: false,
            languageRaw: "en",
            launcherWindowModeRaw: "compact",
            showFilesInRootSearch: false,
            clipboardEnabled: true,
            clipboardExcludedApps: ["com.1password.1password", "com.apple.Passwords"],
            snippetsEnabled: true,
            snippetAutoExpandEnabled: true,
            notepadEnabled: true,
            showNotepadMenuBarIcon: false,
            updatedAt: t1
        )
        await bridgeA.updateWhitelisted(updatedA)

        await coordA.syncNow()
        await coordB.syncNow()

        let snapshotB = await bridgeB.snapshot()
        #expect(snapshotB.whitelisted.appearance == "dark")
        #expect(snapshotB.whitelisted.brandColor == "indigo")
        #expect(snapshotB.whitelisted.liquidGlass == false)
        #expect(snapshotB.whitelisted.languageRaw == "en")
        #expect(snapshotB.whitelisted.clipboardExcludedApps == ["com.1password.1password", "com.apple.Passwords"])

        // Machine-local paths, window coordinates, and Keychain API keys on Mac B must remain untouched.
        #expect(snapshotB.localOnly == localStateB)
        #expect(snapshotB.localOnly.terminalWorkingDirectory == "/Users/bob/workspace")
        #expect(snapshotB.localOnly.fileScopes == ["/Users/bob/Projects"])
        #expect(snapshotB.localOnly.excludedDirectories == ["/Users/bob/Confidential"])
        #expect(snapshotB.localOnly.generatedFilesDirectory == "/Users/bob/Exports")
        #expect(snapshotB.localOnly.chromeBookmarkFolderAccess == ["Default/PersonalBookmarks"])
        #expect(snapshotB.localOnly.keychainAPIKeys == localStateB.keychainAPIKeys)

        // Inspect raw cloud payload JSON: must never contain any local path, API key, or URL credentials.
        let records = await server.snapshotRecords()
        #expect(records.count == 1)
        let rawPayloadJSON = records.values.map { String(decoding: $0.payload, as: UTF8.self) }.joined(separator: "\n")
        let forbiddenSubstrings = [
            "/Users/alice",
            "/Users/bob",
            "PrivateVault",
            "Confidential",
            "WorkBookmarks",
            "PersonalBookmarks",
            "sk-alice-keychain-secret-111",
            "sk-alice-proxy-secret-222",
            "sk-bob-local-keychain-999",
            "sk-bob-local-proxy-888",
            "terminalWorkingDirectory",
            "fileScopes",
            "excludedDirectories",
            "generatedFilesDirectory",
            "chromeBookmarkFolderAccess"
        ]
        for forbidden in forbiddenSubstrings {
            #expect(!rawPayloadJSON.contains(forbidden), "Cloud payload leaked forbidden value: \(forbidden)")
        }
    }

}
