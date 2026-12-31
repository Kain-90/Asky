import Foundation
import Testing
import CloudSync
import Contracts
import LocalStore
import ToolService

@Suite("CloudSync smoke tests")
struct CloudSyncSmokeTests {
    @Test("Metadata store tracks dirty records, tombstones, and engine state")
    func metadataRoundTrip() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cloudsync-smoke-\(UUID().uuidString)")
        let store = try LocalStore(inMemoryWithRoot: root)
        let metadata = CloudSyncMetadataStore(store: store)

        try metadata.markDirty(entityType: "notepad", entityID: "note-1", contentHash: "abc")
        #expect(try metadata.pendingUploadCount() == 1)
        #expect(try metadata.dirtyRecords(entityType: "notepad").count == 1)

        try metadata.markClean(entityType: "notepad", entityID: "note-1", systemFields: Data("sf".utf8), contentHash: "abc")
        #expect(try metadata.pendingUploadCount() == 0)

        try metadata.recordDeletion(entityType: "notepad", entityID: "note-1")
        #expect(try metadata.pendingUploadCount() == 1)
        #expect(try metadata.pendingTombstones(entityType: "notepad").count == 1)

        try metadata.markTombstoneSynced(entityType: "notepad", entityID: "note-1")
        #expect(try metadata.pendingUploadCount() == 0)

        try metadata.setEngineState(Data("token".utf8), forKey: "k1")
        #expect(try metadata.engineState(forKey: "k1") == Data("token".utf8))
    }

    @Test("Unavailable entitlement stays silently in local mode")
    func unavailableEntitlementStaysLocal() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cloudsync-noent-\(UUID().uuidString)")
        let store = try LocalStore(inMemoryWithRoot: root)
        let server = InMemoryCloudServer()
        let coord = CloudSyncCoordinator(
            store: store,
            entitlementChecker: StubCloudSyncEntitlementChecker(isEntitled: false),
            transport: await server.makeTransport(deviceID: "unentitled")
        )
        await coord.updatePreferences(CloudSyncPreferences(isEnabled: true))
        await coord.syncNow()
        let status = await coord.currentStatus()
        #expect(status.availability == .entitlementUnavailable)
        #expect(status.phase == .unavailable(.entitlementUnavailable))
        #expect(await server.pushCallCount == 0)
        #expect(await server.fetchCallCount == 0)
    }
}
