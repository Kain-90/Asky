import Foundation
import Testing
@testable import LocalStore

@Suite struct UsageStoreTests {
    @Test func migrationKeepsStoredConversations() throws {
        let db = try Database(path: ":memory:")
        try db.execute(Schema.migrations[0])
        try db.execute("PRAGMA user_version = 1")
        try db.run("INSERT INTO conversations(id,title,created_at,updated_at) VALUES('c','',0,0)")
        for (seq, role) in ["user", "assistant", "tool", "user"].enumerated() {
            try db.run("INSERT INTO messages(id,conversation_id,seq,role,text,created_at) VALUES(?, 'c', ?, ?, '', 1000)",
                       [String(seq), seq, role])
        }
        try Schema.migrate(db)
        try Schema.migrate(db)
        #expect(try UsageStore(db).days().isEmpty)
        #expect(try db.scalarInt("SELECT COUNT(*) FROM messages") == 4)
    }

    @Test func launcherOpensAreCountedPerLocalDay() throws {
        let db = try Database(path: ":memory:")
        try Schema.migrate(db)
        let usage = UsageStore(db)
        #expect(try usage.days().isEmpty)
        let now = Date()
        let yesterday = try #require(Calendar.current.date(byAdding: .day, value: -1, to: now))
        try usage.recordLauncherOpen(at: yesterday)
        try usage.recordLauncherOpen(at: now)
        try usage.recordLauncherOpen(at: now)
        let days = try usage.days()
        #expect(days.map(\.launcher) == [1, 2])
        #expect(Calendar.current.isDate(try #require(days.first?.date), inSameDayAs: yesterday))
    }
}
