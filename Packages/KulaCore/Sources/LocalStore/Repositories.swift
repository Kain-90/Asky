import Foundation
import Contracts
import os
import SQLite3

// MARK: - Executions (dedupe + persistence of tool calls)

public struct ExecutionRecord: Sendable, Hashable {
    public var requestID: String
    public var tool: String
    public var argumentsDigest: String
    public var origin: String
    public var taskID: String?
    public var status: ExecutionStatus
    public var result: ExecutionResult?
    public var createdAt: Date
    public var updatedAt: Date

    public init(requestID: String, tool: String, argumentsDigest: String, origin: String, taskID: String?,
                status: ExecutionStatus, result: ExecutionResult?, createdAt: Date, updatedAt: Date) {
        self.requestID = requestID
        self.tool = tool
        self.argumentsDigest = argumentsDigest
        self.origin = origin
        self.taskID = taskID
        self.status = status
        self.result = result
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct ExecutionStore: Sendable {
    let db: Database
    public init(_ store: LocalStore) { db = store.db }

    public func record(requestID: String) -> ExecutionRecord? {
        (try? db.query("SELECT * FROM executions WHERE request_id = ?", [requestID]))?.first.map(Self.decode)
    }

    /// Most recent completed / in-flight execution with the same origin and digest inside `window` (for write dedupe).
    public func recent(digest: String, origin: String, within window: TimeInterval, now: Date = Date()) -> ExecutionRecord? {
        (try? db.query("""
            SELECT * FROM executions WHERE args_digest = ? AND origin = ? AND updated_at >= ?
              AND status IN ('completed','pendingVerification') ORDER BY updated_at DESC LIMIT 1
            """, [digest, origin, now.addingTimeInterval(-window)]))?.first.map(Self.decode)
    }

    public func upsert(_ r: ExecutionRecord) throws {
        try db.run("""
            INSERT INTO executions(request_id, tool, args_digest, origin, task_id, status, result, created_at, updated_at)
            VALUES(?,?,?,?,?,?,?,?,?)
            ON CONFLICT(request_id) DO UPDATE SET status = excluded.status, result = excluded.result,
              updated_at = excluded.updated_at
            """, [r.requestID, r.tool, r.argumentsDigest, r.origin, r.taskID, r.status.rawValue,
                  r.result.map { JSONText.encode($0) }, r.createdAt, r.updatedAt])
    }

    public func pendingVerification(limit: Int = 50) -> [ExecutionRecord] {
        ((try? db.query("SELECT * FROM executions WHERE status = 'pendingVerification' ORDER BY updated_at DESC LIMIT ?",
                        [limit])) ?? []).map(Self.decode)
    }

    static func decode(_ row: Row) -> ExecutionRecord {
        ExecutionRecord(requestID: row.string("request_id") ?? "", tool: row.string("tool") ?? "",
                        argumentsDigest: row.string("args_digest") ?? "", origin: row.string("origin") ?? "",
                        taskID: row.string("task_id"),
                        status: ExecutionStatus(rawValue: row.string("status") ?? "") ?? .failed,
                        result: JSONText.decode(row.string("result"), as: ExecutionResult.self),
                        createdAt: row.date("created_at") ?? .distantPast, updatedAt: row.date("updated_at") ?? .distantPast)
    }
}

// MARK: - Activity

public struct ActivityStore: Sendable {
    public static let retention: TimeInterval = 30 * 24 * 3600
    let db: Database
    public init(_ store: LocalStore) { db = store.db }

    public func append(kind: String, sourceID: String, text: String, now: Date = Date()) throws {
        try db.run("INSERT INTO activity(id, kind, source_id, text, created_at, expires_at) VALUES(?,?,?,?,?,?)",
                   [UUID().uuidString, kind, sourceID, text, now, now.addingTimeInterval(Self.retention)])
    }

    /// Expiry is not a deletion: derived memories keep their provenance and are not marked source-deleted.
    @discardableResult
    public func purgeExpired(now: Date = Date()) throws -> Int {
        try db.run("DELETE FROM activity WHERE expires_at < ?", [now])
    }

    public func count() -> Int { (try? db.scalarInt("SELECT COUNT(*) FROM activity")) ?? 0 }
}

// MARK: - Clipboard history

public enum ClipboardKind: String, Sendable, Codable {
    case text, image, file
}

public struct ClipboardItem: Sendable, Hashable, Identifiable {
    public var id: String
    public var kind: ClipboardKind
    public var text: String?
    /// Locally recognized text extracted from image records for search (`nil` = pending, `""` = none found).
    public var ocrText: String?
    public var filePath: String?
    /// Original file references; never owned or deleted by clipboard history.
    public var filePaths: [String]
    public var thumbPath: String?
    public var byteSize: Int
    public var sourceApp: String?
    public var sourceBundleID: String?
    public var pinned: Bool
    public var contentHash: String
    public var createdAt: Date

    /// A list projection must never be used as a copy, paste, or drag payload.
    public private(set) var isTextPreview = false

    public func previewingText(_ preview: String) -> Self {
        guard kind == .text else { return self }
        var result = self
        result.text = preview
        result.isTextPreview = true
        return result
    }

    public func original(in store: ClipboardStore) -> Self? {
        guard isTextPreview else { return self }
        guard let value = store.item(id: id), value.kind == kind, value.contentHash == contentHash,
              value.createdAt > Date().addingTimeInterval(-store.retentionInterval) else { return nil }
        return value
    }

    private static let imageTitleFormatter: OSAllocatedUnfairLock<DateFormatter> = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy_MM_dd_HH_mm_ss"
        return OSAllocatedUnfairLock(initialState: formatter)
    }()

    /// Image display name based on the record's copy time in the current time zone.
    public var imageTitle: String {
        Self.imageTitleFormatter.withLock { formatter in
            formatter.timeZone = .autoupdatingCurrent
            return formatter.string(from: createdAt)
        }
    }

    public init(id: String = UUID().uuidString, kind: ClipboardKind, text: String? = nil, ocrText: String? = nil,
                filePath: String? = nil, thumbPath: String? = nil, filePaths: [String] = [], byteSize: Int,
                sourceApp: String? = nil, sourceBundleID: String? = nil,
                pinned: Bool = false, contentHash: String, createdAt: Date = Date()) {
        self.id = id
        self.kind = kind
        self.text = text
        self.ocrText = ocrText
        self.filePath = filePath
        self.thumbPath = thumbPath
        self.filePaths = filePaths.isEmpty && kind == .file ? filePath.map { [$0] } ?? [] : filePaths
        self.byteSize = byteSize
        self.sourceApp = sourceApp
        self.sourceBundleID = sourceBundleID
        self.pinned = pinned
        self.contentHash = contentHash
        self.createdAt = createdAt
    }
}

public enum ClipboardRetention: Int, Codable, CaseIterable, Sendable {
    case eightHours = 8, oneDay = 24, threeDays = 72, sevenDays = 168, thirtyDays = 720
    public var interval: TimeInterval { TimeInterval(rawValue) * 3600 }
}

/// What `ClipboardStore.insert` did with the item, so callers that already wrote owned files
/// (clipboard image originals and thumbnails) know whether the database adopted them.
public enum ClipboardInsertOutcome: Sendable, Equatable {
    /// A new row was created; the item's own `id` and owned paths are now referenced by the database.
    case inserted
    /// An existing row with the same content hash was bumped instead; its `id` and owned paths stay authoritative.
    case deduplicated(existingID: String)
}

/// What `ClipboardStore.adoptImageAssets` did with the assets a duplicate copy just wrote.
public enum ClipboardAssetAdoption: Sendable, Equatable {
    /// Nothing from that write was adopted: the row is gone, is not an image, or already points at
    /// usable assets. The caller must release every file it wrote.
    case none
    /// The row now points at the reported paths. The caller must release any other file it wrote and
    /// remove the superseded paths.
    case adopted(filePath: String, thumbPath: String?, superseded: [String])
}

public struct ClipboardStore: Sendable {
    public static let retention: TimeInterval = 3 * 24 * 3600
    public static let byteBudget = 200 * 1024 * 1024
    let db: Database
    public let retentionInterval: TimeInterval
    public init(_ store: LocalStore, retention: ClipboardRetention = .threeDays) {
        db = store.db
        retentionInterval = retention.interval
    }

    private func bump(_ existing: String, with item: ClipboardItem) throws {
        if !item.filePaths.isEmpty {
            try db.run("UPDATE clipboard SET created_at = ?, source_app = ?, source_bundle_id = ?, file_paths_json = ? WHERE id = ?",
                       [item.createdAt, item.sourceApp, item.sourceBundleID, JSONText.encode(item.filePaths), existing])
        } else {
            try db.run("UPDATE clipboard SET created_at = ?, source_app = ?, source_bundle_id = ? WHERE id = ?",
                       [item.createdAt, item.sourceApp, item.sourceBundleID, existing])
        }
    }

    /// A hit owns both the original and any recorded thumbnail. A miss must still go
    /// through insert/adoption to repair missing assets or handle a racing writer.
    public func touchImageIfAvailable(_ item: ClipboardItem) throws -> Bool {
        guard item.kind == .image else { return false }
        return try db.transaction {
            guard let row = try db.query("""
                SELECT id, kind, file_path, thumb_path FROM clipboard
                WHERE content_hash = ? ORDER BY created_at DESC, id DESC LIMIT 1
                """, [item.contentHash]).first,
                row.string("kind") == ClipboardKind.image.rawValue,
                let id = row.string("id"), let path = row.string("file_path"),
                FileManager.default.isReadableFile(atPath: path) else { return false }
            if let thumb = row.string("thumb_path"), !FileManager.default.isReadableFile(atPath: thumb) {
                return false
            }
            try bump(id, with: item)
            return true
        }
    }

    /// Import only text. Replacement leaves file and image records and their owned assets intact.
    public func importText(_ items: [ClipboardItem], replacing: Bool) throws -> Int {
        try db.transaction {
            if replacing {
                let rows = try db.query("SELECT id FROM clipboard WHERE kind = ?", [ClipboardKind.text.rawValue])
                try delete(ids: rows.compactMap { $0.string("id") })
            }
            var count = 0
            for item in items where item.kind == .text {
                if !replacing, try db.scalarInt("SELECT COUNT(*) FROM clipboard WHERE content_hash = ?", [item.contentHash]) > 0 {
                    continue
                }
                try insert(item)
                count += 1
            }
            return count
        }
    }

    /// Inserts, or bumps the existing row with the same content hash to the top.
    /// Reports which row survived so callers can release owned files the database did not adopt.
    @discardableResult
    public func insert(_ item: ClipboardItem) throws -> ClipboardInsertOutcome {
        try db.transaction {
            // Newest row wins deterministically, so a re-copy never bumps a stale duplicate that lost its assets.
            if let existingRow = try db.query("SELECT id, text, ocr_text FROM clipboard WHERE content_hash = ? ORDER BY created_at DESC, id DESC LIMIT 1", [item.contentHash]).first,
               let existing = existingRow.string("id") {
                try bump(existing, with: item)
                if existingRow.string("ocr_text") == nil, let ocrText = item.ocrText {
                    try db.run("UPDATE clipboard SET ocr_text = ? WHERE id = ?", [ocrText, existing])
                    try rebuildFTS(id: existing, text: existingRow.string("text"), ocrText: ocrText)
                }
                return .deduplicated(existingID: existing)
            }
            try db.run("""
                INSERT INTO clipboard(id, kind, text, ocr_text, file_path, thumb_path, byte_size, source_app, source_bundle_id, pinned, content_hash, created_at, file_paths_json)
                VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)
                """, [item.id, item.kind.rawValue, item.text, item.ocrText, item.filePath, item.thumbPath, item.byteSize, item.sourceApp,
                      item.sourceBundleID, item.pinned, item.contentHash, item.createdAt, JSONText.encode(item.filePaths)])
            if let indexed = Self.indexedText(text: item.text, ocrText: item.ocrText) {
                try db.run("INSERT INTO clipboard_fts(rowid, id, text) SELECT rowid, id, ? FROM clipboard WHERE id = ?", [indexed, item.id])
            }
            return .inserted
        }
    }

    /// Decides which freshly written assets a deduplicated image row should keep and repoints it in a
    /// single transaction. Reading and updating cannot be split by a concurrent clear, expiry or
    /// re-copy, so a row that disappeared reports `.none` instead of leaving the caller's files
    /// orphaned, and a row that was repointed meanwhile is never sent back to a path it no longer has.
    /// Superseded paths another row still references are never reported for removal.
    @discardableResult
    public func adoptImageAssets(id: String, original: String, thumb: String?, byteSize: Int) throws -> ClipboardAssetAdoption {
        try db.transaction {
            guard let row = try db.query("SELECT kind, file_path, thumb_path FROM clipboard WHERE id = ? LIMIT 1", [id]).first,
                  row.string("kind") == ClipboardKind.image.rawValue else { return .none }
            let storedOriginal = row.string("file_path")
            let storedThumb = row.string("thumb_path")
            let originalUsable = storedOriginal.map { FileManager.default.isReadableFile(atPath: $0) } ?? false
            let thumbUsable = storedThumb.map { FileManager.default.isReadableFile(atPath: $0) } ?? false
            let filePath = originalUsable ? (storedOriginal ?? original) : original
            let thumbPath = thumbUsable ? storedThumb : thumb
            guard filePath != storedOriginal || thumbPath != storedThumb else { return .none }
            let adopted = Set([filePath, thumbPath].compactMap { $0 })
            let candidates = [storedOriginal, storedThumb].compactMap { $0 }.filter { !adopted.contains($0) }
            try db.run("UPDATE clipboard SET file_path = ?, thumb_path = ?, byte_size = ? WHERE id = ?",
                       [filePath, thumbPath, byteSize, id])
            let superseded = try candidates.filter { path in
                try db.query("SELECT 1 FROM clipboard WHERE id != ? AND (file_path = ? OR thumb_path = ?) LIMIT 1",
                             [id, path, path]).isEmpty
            }
            return .adopted(filePath: filePath, thumbPath: thumbPath, superseded: superseded)
        }
    }

    /// Saves recognized OCR text for an image record and refreshes its full-text search entry.
    public func updateOCRText(_ ocrText: String, for id: String) throws {
        try db.transaction {
            guard let row = try db.query("SELECT text FROM clipboard WHERE id = ? LIMIT 1", [id]).first else { return }
            try db.run("UPDATE clipboard SET ocr_text = ? WHERE id = ?", [ocrText, id])
            try rebuildFTS(id: id, text: row.string("text"), ocrText: ocrText)
        }
    }

    /// Non-expired image records that have not yet been processed by local OCR, newest first.
    public func imagesNeedingOCR(limit: Int = 50, now: Date = Date()) -> [ClipboardItem] {
        guard limit > 0 else { return [] }
        let cutoff = now.addingTimeInterval(-retentionInterval)
        return ((try? db.query("""
            SELECT * FROM clipboard
            WHERE kind = 'image' AND ocr_text IS NULL AND created_at > ?
            ORDER BY created_at DESC, id DESC LIMIT ?
            """, [cutoff, limit])) ?? []).map(Self.decode)
    }

    private func rebuildFTS(id: String, text: String?, ocrText: String?) throws {
        try db.run("DELETE FROM clipboard_fts WHERE rowid IN (SELECT rowid FROM clipboard WHERE id = ?)", [id])
        if let indexed = Self.indexedText(text: text, ocrText: ocrText) {
            try db.run("INSERT INTO clipboard_fts(rowid, id, text) SELECT rowid, id, ? FROM clipboard WHERE id = ?", [indexed, id])
        }
    }

    private static let maxFTSIndexedCharacters = 65_536

    private static func indexedText(text: String?, ocrText: String?) -> String? {
        let parts = [text, ocrText].compactMap { $0 }.filter { !$0.isEmpty }
        guard !parts.isEmpty else { return nil }
        let joined = parts.joined(separator: "\n")
        return joined.count > maxFTSIndexedCharacters ? String(joined.prefix(maxFTSIndexedCharacters)) : joined
    }

    public func item(id: String) -> ClipboardItem? {
        (try? db.query("SELECT * FROM clipboard WHERE id = ? LIMIT 1", [id]).first).map(Self.decode)
    }

    public func recent(limit: Int, before: Date? = nil, offset: Int = 0) -> [ClipboardItem] {
        ((try? db.query("SELECT * FROM clipboard WHERE created_at < ? ORDER BY created_at DESC, id DESC LIMIT ? OFFSET ?",
                        [before ?? .distantFuture, limit, max(0, offset)])) ?? []).map(Self.decode)
    }

    public var changeRevision: Int { (try? db.query("SELECT total_changes() AS revision"))?.first?.int("revision") ?? 0 }

    /// Text offsets ignore images and files. Avoid loading every intervening clip for a deep lookup.
    public func textClip(at offset: Int) -> String? {
        guard offset >= 0 else { return nil }
        let cutoff = Date().addingTimeInterval(-retentionInterval)
        let rows = try? db.query("""
            SELECT text FROM clipboard WHERE kind = ? AND text IS NOT NULL AND created_at > ?
            ORDER BY created_at DESC, id DESC LIMIT 1 OFFSET ?
            """, [ClipboardKind.text.rawValue, cutoff, offset])
        return rows?.first?.string("text")
    }

    /// Stable keyset pages; new captures do not shift an older page's boundary.
    public func page(limit: Int, before: ClipboardItem? = nil) -> [ClipboardItem] {
        page(limit: limit, before: before, using: db)
    }

    /// Keyset paging over an isolated WAL reader so background scans never contend on the primary write lock.
    public func pageIsolated(limit: Int, before: ClipboardItem? = nil) -> [ClipboardItem] {
        page(limit: limit, before: before, using: db.isolatedReader() ?? db)
    }

    private func page(limit: Int, before: ClipboardItem? = nil, using connection: Database) -> [ClipboardItem] {
        let cutoff = Date().addingTimeInterval(-retentionInterval)
        let boundary = before == nil ? "" : " AND (created_at, id) < (?, ?)"
        var arguments: [any SQLBindable] = [cutoff]
        if let before { arguments += [before.createdAt, before.id] }
        arguments.append(limit)
        let sql = """
            SELECT id, kind, text, ocr_text, file_path, thumb_path, file_paths_json,
                   byte_size, source_app, source_bundle_id, pinned, content_hash, created_at
            FROM clipboard WHERE created_at > ?
            """ + boundary + " ORDER BY created_at DESC, id DESC LIMIT ?"
        return (try? connection.mapRows(sql, arguments) { stmt in
            func string(_ index: Int32) -> String? {
                Database.columnText(stmt, index)
            }
            return ClipboardItem(id: string(0) ?? "", kind: ClipboardKind(rawValue: string(1) ?? "") ?? .text,
                                 text: string(2), ocrText: string(3), filePath: string(4), thumbPath: string(5),
                                 filePaths: Self.decodePaths(string(6)), byteSize: Int(sqlite3_column_int64(stmt, 7)),
                                 sourceApp: string(8), sourceBundleID: string(9), pinned: sqlite3_column_int(stmt, 10) == 1,
                                 contentHash: string(11) ?? "", createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 12)))
        }) ?? []
    }

    public func search(_ text: String, limit: Int = 20) -> [ClipboardItem] {
        search(text, limit: limit, using: db)
    }

    /// Runs clipboard search (including 1-2 char LIKE fallback scans) on an isolated WAL reader
    /// so background searches never hold the primary SQLite connection lock.
    public func searchIsolated(_ text: String, limit: Int = 20) -> [ClipboardItem] {
        search(text, limit: limit, using: db.isolatedReader() ?? db)
    }

    private func search(_ text: String, limit: Int, using connection: Database) -> [ClipboardItem] {
        guard limit > 0 else { return [] }
        let limit = min(limit, 1000)
        let cutoff = Date().addingTimeInterval(-retentionInterval)
        let tokens = FTSQuery.tokens(text)
        guard !tokens.isEmpty else { return page(limit: limit, using: connection) }
        // Match image names before limiting results, including records without stored text.
        // Keep the existing localized type keywords searchable as well.
        let matchesImageTitle = ["图片", "Image"].contains { title in
            tokens.allSatisfy { title.localizedCaseInsensitiveContains($0) }
        }
        let imageNameClause = tokens.map { _ in
            "strftime('%Y_%m_%d_%H_%M_%S', CAST(c.created_at AS INTEGER), 'unixepoch', 'localtime') LIKE ? ESCAPE '\\'"
        }.joined(separator: " AND ")
        let imageNameArguments = tokens.map { FTSQuery.likePattern($0) }
        let rows: [Row]
        if FTSQuery.canUseIndex(tokens) {
            rows = (try? connection.query("""
                SELECT * FROM (
                    SELECT c.* FROM clipboard c
                    INNER JOIN clipboard_fts f ON f.rowid = c.rowid
                    WHERE clipboard_fts MATCH ? AND c.created_at > ?
                    UNION
                    SELECT c.* FROM clipboard c
                    WHERE c.created_at > ? AND c.kind = 'image' AND (? OR (\(imageNameClause)))
                )
                ORDER BY created_at DESC LIMIT ?
                """, [FTSQuery.match(tokens), cutoff, cutoff, matchesImageTitle] + imageNameArguments + [limit])) ?? []
        } else {
            let clause = tokens.map { _ in "(text LIKE ? ESCAPE '\\' OR ocr_text LIKE ? ESCAPE '\\')" }.joined(separator: " AND ")
            let likeArgs = tokens.flatMap { token -> [String] in
                let pattern = FTSQuery.likePattern(token)
                return [pattern, pattern]
            }
            rows = (try? connection.query("""
                SELECT c.* FROM clipboard c WHERE c.created_at > ? AND ((\(clause))
                    OR (c.kind = 'image' AND (? OR (\(imageNameClause))))
                ) ORDER BY created_at DESC, id DESC LIMIT ?
                """, [cutoff] + likeArgs + [matchesImageTitle] + imageNameArguments + [limit])) ?? []
        }
        return rows.map(Self.decode)
    }

    /// Deletes rows and returns the file paths the caller must remove from disk.
    @discardableResult
    public func delete(ids: [String]) throws -> [String] {
        guard !ids.isEmpty else { return [] }
        return try db.transaction {
            var paths: [String] = []
            // SQLite binds up to 999+ host parameters per statement; chunk at 256 to stay bounded.
            let chunkSize = 256
            var start = 0
            while start < ids.count {
                let end = min(start + chunkSize, ids.count)
                let slice = Array(ids[start..<end])
                let placeholders = Array(repeating: "?", count: slice.count).joined(separator: ",")
                let bindings: [(any SQLBindable)?] = slice
                let rows = try db.query(
                    "SELECT file_path, thumb_path FROM clipboard WHERE kind = 'image' AND id IN (\(placeholders))",
                    bindings
                )
                var candidatePaths: [String] = []
                for r in rows {
                    if let file = r.string("file_path") { candidatePaths.append(file) }
                    if let thumb = r.string("thumb_path") { candidatePaths.append(thumb) }
                }
                try db.run("DELETE FROM clipboard_fts WHERE rowid IN (SELECT rowid FROM clipboard WHERE id IN (\(placeholders)))", bindings)
                try db.run("DELETE FROM clipboard WHERE id IN (\(placeholders))", bindings)
                for path in candidatePaths {
                    let stillReferenced = try db.scalarInt(
                        "SELECT COUNT(*) FROM clipboard WHERE file_path = ? OR thumb_path = ? LIMIT 1",
                        [path, path]
                    ) > 0
                    if !stillReferenced {
                        paths.append(path)
                    }
                }
                start = end
            }
            return paths
        }
    }

    /// Clears the entire history and the search index.
    /// Only owned image assets are returned; original file references are preserved.
    @discardableResult
    public func clearAll() throws -> [String] {
        try db.transaction {
            let paths = try db.query("SELECT file_path, thumb_path FROM clipboard WHERE kind = ?", [ClipboardKind.image.rawValue])
                .flatMap { [$0.string("file_path"), $0.string("thumb_path")].compactMap { $0 } }
            try db.run("DELETE FROM clipboard_fts")
            try db.run("DELETE FROM clipboard")
            return paths
        }
    }

    /// Removes all expired items, then oldest items over budget.
    /// Returns file paths to remove.
    public func cleanup(now: Date = Date(), budget: Int = ClipboardStore.byteBudget) throws -> [String] {
        let expired = try db.query("SELECT id FROM clipboard WHERE created_at <= ?",
                                   [now.addingTimeInterval(-retentionInterval)]).compactMap { $0.string("id") }
        var paths = try delete(ids: expired)
        var total = try db.scalarInt("SELECT COALESCE(SUM(byte_size), 0) FROM clipboard")
        while total > budget {
            let rows = try db.query("SELECT id, byte_size FROM clipboard ORDER BY created_at ASC LIMIT 1000")
            guard !rows.isEmpty else { break }
            var victims: [String] = []
            for r in rows where total > budget {
                if let id = r.string("id"), !id.isEmpty {
                    victims.append(id)
                }
                total -= r.int("byte_size") ?? 0
            }
            guard !victims.isEmpty else { break }
            paths += try delete(ids: victims)
        }
        _ = try db.reclaimFreePages()
        return paths
    }

    public func totalBytes() -> Int { (try? db.scalarInt("SELECT COALESCE(SUM(byte_size), 0) FROM clipboard")) ?? 0 }

    private static func decodePaths(_ raw: String?) -> [String] {
        guard let raw, !raw.isEmpty, raw != "[]" else { return [] }
        return JSONText.decode(raw, as: [String].self) ?? []
    }

    static func decode(_ r: Row) -> ClipboardItem {
        let filePaths = decodePaths(r.string("file_paths_json"))
        return ClipboardItem(id: r.string("id") ?? "", kind: ClipboardKind(rawValue: r.string("kind") ?? "") ?? .text,
                             text: r.string("text"), ocrText: r.string("ocr_text"), filePath: r.string("file_path"), thumbPath: r.string("thumb_path"),
                             filePaths: filePaths,
                             byteSize: r.int("byte_size") ?? 0, sourceApp: r.string("source_app"),
                             sourceBundleID: r.string("source_bundle_id"), pinned: r.bool("pinned"),
                             contentHash: r.string("content_hash") ?? "", createdAt: r.date("created_at") ?? .distantPast)
    }
}

// MARK: - MCP instances

public struct MCPInstance: Sendable, Hashable, Identifiable, Codable {
    public var id: String
    public var name: String
    public var appPath: String?
    public var bundleIdentifier: String?
    public var enabled: Bool
    public var readOnly: Bool
    public var sources: [DataSourceID]
    public var createdAt: Date
    public init(id: String = UUID().uuidString, name: String, enabled: Bool = false, readOnly: Bool = true,
                sources: [DataSourceID] = [], createdAt: Date = Date(),
                appPath: String? = nil, bundleIdentifier: String? = nil) {
        self.id = id
        self.name = name
        self.appPath = appPath
        self.bundleIdentifier = bundleIdentifier
        self.enabled = enabled
        self.readOnly = readOnly
        self.sources = sources
        self.createdAt = createdAt
    }
}

public struct MCPInstanceStore: Sendable {
    let db: Database
    public init(_ store: LocalStore) { db = store.db }

    /// Stores only the credential hash; the credential itself lives in Keychain / the client config.
    public func save(_ i: MCPInstance, credentialHash: String) throws {
        try db.run("""
            INSERT INTO mcp_instances(id, name, enabled, read_only, sources, credential_hash, created_at, app_path, bundle_identifier)
            VALUES(?,?,?,?,?,?,?,?,?)
            ON CONFLICT(id) DO UPDATE SET name = excluded.name, enabled = excluded.enabled, read_only = excluded.read_only,
              sources = excluded.sources, credential_hash = excluded.credential_hash,
              app_path = excluded.app_path, bundle_identifier = excluded.bundle_identifier
            """, [i.id, i.name, i.enabled, i.readOnly, JSONText.encode(i.sources), credentialHash, i.createdAt,
                  i.appPath, i.bundleIdentifier])
    }

    public func update(_ i: MCPInstance) throws {
        try db.run("""
            UPDATE mcp_instances SET name = ?, enabled = ?, read_only = ?, sources = ?,
              app_path = ?, bundle_identifier = ? WHERE id = ?
            """, [i.name, i.enabled, i.readOnly, JSONText.encode(i.sources), i.appPath, i.bundleIdentifier, i.id])
    }

    public func all() -> [MCPInstance] {
        ((try? db.query("SELECT * FROM mcp_instances ORDER BY created_at")) ?? []).map(Self.decode)
    }

    public func instance(credentialHash: String) -> MCPInstance? {
        (try? db.query("SELECT * FROM mcp_instances WHERE credential_hash = ?", [credentialHash]))?.first.map(Self.decode)
    }

    public func delete(_ id: String) throws { try db.run("DELETE FROM mcp_instances WHERE id = ?", [id]) }

    static func decode(_ r: Row) -> MCPInstance {
        MCPInstance(id: r.string("id") ?? "", name: r.string("name") ?? "", enabled: r.bool("enabled"),
                    readOnly: r.bool("read_only"), sources: JSONText.decode(r.string("sources"), as: [DataSourceID].self) ?? [],
                    createdAt: r.date("created_at") ?? .distantPast,
                    appPath: r.string("app_path"), bundleIdentifier: r.string("bundle_identifier"))
    }
}
