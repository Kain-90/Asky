import Foundation
import SQLite3

/// macOS has no query API for Full Disk Access. The Messages database opening read-only is the only reliable signal.
/// Nothing is read from it beyond the probe.
public enum FullDiskAccess {
    static let probeURL = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Messages/chat.db")

    public static var isGranted: Bool { isReadable(probeURL) }

    static func isReadable(_ url: URL) -> Bool {
        (try? ReadOnlySQLiteDatabase.withDatabase(url, busyTimeoutMs: 500) { db in
            try db.withStatement("SELECT 1 FROM message LIMIT 1") { st in
                sqlite3_step(st) != SQLITE_ERROR
            }
        }) ?? false
    }
}
