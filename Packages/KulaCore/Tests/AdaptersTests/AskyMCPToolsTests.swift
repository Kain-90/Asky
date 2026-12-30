import Contracts
import DirectActions
import Foundation
import LocalStore
import os
import Testing
import ToolService
@testable import Adapters

@Suite struct AskyMCPToolsTests {
    private func makeFixture() throws -> (LocalStore, AskyBuiltinToolsConfig, OSAllocatedUnfairLock<[Quicklink]>, OSAllocatedUnfairLock<[String]>) {
        let root = FileManager.default.temporaryDirectory.appending(path: "asky-mcp-tools-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = try LocalStore(inMemoryWithRoot: root)
        let quicklinksBox = OSAllocatedUnfairLock(initialState: [
            Quicklink(name: "GitHub", template: "https://github.com/search?q={query}", keyword: "gh")
        ])
        let openedBox = OSAllocatedUnfairLock(initialState: [String]())
        let config = AskyBuiltinToolsConfig(
            store: store,
            quicklinks: { quicklinksBox.withLock { $0 } },
            saveQuicklink: { ql in
                quicklinksBox.withLock { list in
                    if let idx = list.firstIndex(where: { $0.id == ql.id }) { list[idx] = ql }
                    else { list.append(ql) }
                }
            },
            deleteQuicklink: { id in
                quicklinksBox.withLock { list in
                    let before = list.count
                    list.removeAll { $0.id == id }
                    return list.count < before
                }
            },
            searchApps: { query, _ in
                query.localizedCaseInsensitiveContains("saf")
                    ? [["kind": "app", "id": "/Applications/Safari.app", "title": "Safari", "subtitle": "/Applications/Safari.app"]]
                    : []
            },
            openRoute: { url in
                openedBox.withLock { $0.append(url) }
                return .opened
            },
            runtimeStatus: { ["appVersion": "2.0.0", "mcpListening": true] },
            pluginsCatalog: { ["plugins": .array([["id": "demo"]])] }
        )
        return (store, config, quicklinksBox, openedBox)
    }

    @Test func notepadCRUDLifecycleWorksThroughAdapters() async throws {
        let (_, config, _, _) = try makeFixture()
        let create = NotepadCreateTool(config)
        let list = NotepadListTool(config)
        let read = NotepadReadTool(config)
        let update = NotepadUpdateTool(config)
        let append = NotepadAppendTool(config)
        let delete = NotepadDeleteTool(config)

        let created = try await create.execute(["content": "# Launch Plan\nItem 1", "pinned": true])
        let id = try #require(created.output["id"]?.stringValue)
        #expect(created.output["pinned"] == true)

        let listed = try await list.execute(["query": "Launch", "pinnedOnly": true])
        #expect(listed.output.arrayValue?.count == 1)

        let appended = try await append.execute(["id": .string(id), "content": "Item 2"])
        #expect(appended.output["content"]?.stringValue?.contains("Item 2") == true)

        let updated = try await update.execute(["id": .string(id), "pinned": false])
        #expect(updated.output["pinned"] == false)

        let fetched = try await read.execute(["id": .string(id)])
        #expect(fetched.output["content"]?.stringValue == "# Launch Plan\nItem 1\n\nItem 2")

        let deleted = try await delete.execute(["id": .string(id)])
        #expect(deleted.output["deleted"] == true)
        let afterDelete = try await list.execute([:])
        #expect(afterDelete.output.arrayValue?.isEmpty == true)
    }

    @Test func quicklinksCRUDAndUnifiedSearchAndOpenWork() async throws {
        let (store, config, _, opened) = try makeFixture()
        _ = try NotepadStore(store).createNote(content: "# Safari Tips\nShortcuts")

        let created = try await QuicklinksCreateTool(config).execute([
            "name": "Asky Docs",
            "template": "https://asky.app/docs/{query}",
            "keyword": "ad",
        ])
        let qlID = try #require(created.output["id"]?.stringValue)
        let updated = try await QuicklinksUpdateTool(config).execute([
            "id": .string(qlID),
            "name": "Asky Handbook",
        ])
        #expect(updated.output["name"] == "Asky Handbook")

        let search = try await AskySearchTool(config).execute(["query": "Safari"])
        let kinds = Set((search.output["results"]?.arrayValue ?? []).compactMap { $0["kind"]?.stringValue })
        #expect(kinds.contains("app"))
        #expect(kinds.contains("notepad"))

        let openResp = try await AskyOpenTool(config).execute(["target": "settings", "tab": "mcp"])
        #expect(openResp.output["url"] == "asky://settings/mcp")
        #expect(opened.withLock { $0.contains("asky://settings/mcp") })

        let deleted = try await QuicklinksDeleteTool(config).execute(["id": .string(qlID)])
        #expect(deleted.output["deleted"] == true)
    }

    @Test func statusAndPluginsCatalogWork() async throws {
        let (_, config, _, _) = try makeFixture()
        let status = try await AskyStatusTool(config).execute([:])
        #expect(status.output["appVersion"] == "2.0.0")
        #expect(status.output["counts"]?["conversations"] == nil)
        #expect(status.output["pendingReminders"] == nil)

        let catalog = try await PluginsListTool(config).execute([:])
        #expect(catalog.output["plugins"]?.arrayValue?.first?["id"] == "demo")
        #expect(catalog.output["skills"] == nil)
    }

    @Test func mcpPerInstanceToggleControlsNewAskyCapabilities() async throws {
        let (store, config, _, _) = try makeFixture()
        let instances = MCPInstanceStore(store)
        let service = ToolService(store: store, policy: {
            PolicySnapshot(enabledSources: Set(DataSourceID.allCases),
                           mcpInstances: Dictionary(uniqueKeysWithValues: instances.all().map { ($0.id, $0) }))
        }, presenter: { _ in .approved })
        for adapter in config.adapters() {
            await service.register(adapter)
        }

        var inst = MCPInstance(id: "asky-client", name: "Agent", enabled: true, readOnly: true, sources: [.notepad])
        try instances.save(inst, credentialHash: "hash")

        let onlyNotepad = await service.definitions(for: .mcp(instanceID: inst.id)).map(\.name)
        #expect(onlyNotepad.contains("notepad_list"))
        #expect(onlyNotepad.contains("notepad_read"))
        #expect(!onlyNotepad.contains("notepad_create")) // readOnly = true

        inst.readOnly = false
        inst.sources = [.notepad, .conversations, .launcher, .askySettings, .plugins]
        try instances.update(inst)
        let expanded = await service.definitions(for: .mcp(instanceID: inst.id)).map(\.name)
        #expect(expanded.contains("notepad_create"))
        #expect(expanded.contains("asky_search"))
        #expect(expanded.contains("asky_open"))
        #expect(expanded.contains("asky_status"))
        #expect(expanded.contains("asky_inspect_settings"))
        #expect(expanded.contains("calculator_evaluate"))
        #expect(expanded.contains("plugins_list"))
        let removed: Set = ["history_list", "history_search", "history_read", "asky_open_chat", "asky_enable_feature", "skill_run"]
        #expect(removed.isDisjoint(with: expanded))
    }

    @Test func disabledFeaturesProtectReadsWritesAndRoutes() async throws {
        let (store, config, _, opened) = try makeFixture()
        let note = try NotepadStore(store).createNote(content: "private-marker")
        let service = ToolService(store: store, policy: {
            PolicySnapshot(enabledSources: Set(DataSourceID.allCases), disabledFeatures: Set(AskyFeature.allCases))
        }, presenter: { _ in Issue.record("Unexpected permission prompt"); return .rejected })
        for adapter in config.adapters() { await service.register(adapter) }
        func call(_ name: String, _ arguments: JSONValue) async -> ExecutionResult {
            await service.submit(.init(tool: name, arguments: arguments, origin: .agent(sessionID: "test"), intent: .explicitRequest))
        }
        for name in ["list", "read", "create", "update", "append", "delete"] {
            let result = await call("notepad_" + name, ["id": .string(note.id), "content": "changed"])
            #expect(result.error?.code == .sourceDisabled)
        }
        #expect(NotepadStore(store).notes().map(\.content) == ["private-marker"])
        let results = await call("asky_search", ["query": "private-marker"])
        #expect(results.output?["results"] == .array([]))
        for scope in ["notepad", "snippets", "windowRooms", "systemActions"] {
            let explicit = await call("asky_search", ["query": "private-marker", "scopes": [.string(scope)]])
            #expect(explicit.error?.code == .sourceDisabled)
        }
        let status = await call("asky_status", ["includeUsage": false])
        #expect(status.output?["counts"]?["notepadNotes"] == nil)
        let routes: [(JSONValue, AskyFeature)] = [
            (["target": "notepad"], .notepad), (["url": "asky://command/notepad"], .notepad),
            (["url": .string("asky://note/" + note.id)], .notepad),
            (["url": "asky://command/screenshotArea"], .screenshot), (["target": "color-picker"], .colorPicker),
            (["url": "asky://command/windowManagement"], .windowManagement),
            (["url": "asky://command/snippets"], .snippets), (["url": "asky://system-action/lock-screen"], .systemActions),
            (["url": "asky://command/systemSettings"], .systemSettings), (["url": "asky://command/plugins"], .plugins),
            (["url": "asky://command/contacts"], .contacts), (["url": "asky://command/tabs"], .browserSearch)
        ]
        for (arguments, feature) in routes {
            let result = await call("asky_open", arguments)
            #expect(result.status == .rejected)
            #expect(result.output?["opened"] == false)
            #expect(result.output?["status"] == "featureDisabled")
            #expect(result.output?["featureKey"] == .string(feature.rawValue))
            #expect(result.output?["settingsURL"] == .string("asky://settings/" + feature.settingsTab))
            #expect(result.targets.isEmpty)
        }
        #expect(opened.withLock { $0.isEmpty })
        let settings = await call("asky_open", ["target": "settings", "tab": "notepad"])
        #expect(settings.output?["opened"] == true)
        #expect(Keychain.systemOperationCount == 0)
    }

    @Test func launcherGrantDoesNotAuthorizeOtherSources() async throws {
        let (store, config, _, opened) = try makeFixture()
        _ = try NotepadStore(store).createNote(content: "private-marker")
        let instance = MCPInstance(id: "limited", name: "limited", enabled: true, readOnly: false, sources: [.launcher])
        let service = ToolService(store: store, policy: {
            PolicySnapshot(enabledSources: Set(DataSourceID.allCases), mcpInstances: [instance.id: instance])
        }, presenter: { _ in .approved })
        for adapter in config.adapters() { await service.register(adapter) }
        let origin = CallerOrigin.mcp(instanceID: instance.id)
        func call(_ name: String, _ arguments: JSONValue) async -> ExecutionResult {
            await service.submit(.init(tool: name, arguments: arguments, origin: origin, intent: .explicitRequest))
        }
        let results = await call("asky_search", ["query": "private-marker"])
        #expect(results.output?["results"] == .array([]))
        let explicit = await call("asky_search", ["query": "private-marker", "scopes": ["apps", "notepad"]])
        #expect(explicit.error?.code == .sourceDisabled)
        let open = await call("asky_open", ["target": "notepad"])
        #expect(open.output?["status"] == "sourceDisabled")
        #expect(open.output?["opened"] == false)
        #expect(opened.withLock { $0.isEmpty })
    }

    @Test func unverifiedAndNegativeOutcomesNeverProduceSuccess() async throws {
        let (store, fixture, _, _) = try makeFixture()
        let service = ToolService(store: store, policy: { PolicySnapshot(enabledSources: [.launcher, .notepad]) },
                                  presenter: { _ in .approved })
        let outcomes: [OpenRouteOutcome] = [.pending, .busy, .cancelled, .notFound, .failed("blocked"),
            .permissionDenied("accessibility"), .sourceDisabled(.notepad), .commandDisabled("notepad", settingsTab: "notepad")]
        for outcome in outcomes {
            var config = fixture
            config.openRoute = { _ in outcome }
            await service.register(AskyOpenTool(config))
            let result = await service.submit(.init(tool: "asky_open", arguments: ["target": "notepad"],
                                                    origin: .agent(sessionID: "chat"), intent: .explicitRequest))
            #expect(result.status != .completed)
            #expect(result.output?["opened"] == false)
            #expect(result.readback?["opened"] == false)
            #expect(result.targets.isEmpty)
        }
    }
}
