import DirectActions
import Foundation
import LocalStore

/// Reconciles managed on-disk storage directories against SQLite / live file ownership,
/// deleting only unreferenced orphans older than a safety grace period (>= 24 hours).
public enum ManagedStorageSweeper {
    public struct SweepReport: Sendable, Equatable {
        public var clipboardOrphans = 0
        public var screenshotBackdropStaging = 0

        public init(
            clipboardOrphans: Int = 0,
            screenshotBackdropStaging: Int = 0
        ) {
            self.clipboardOrphans = clipboardOrphans
            self.screenshotBackdropStaging = screenshotBackdropStaging
        }
    }

    public static let minimumGraceInterval: TimeInterval = 86_400 // 24 hours

    /// Sweeps the directories rooted directly inside `LocalStore.root`.
    @discardableResult
    public static func sweepStoreDirectories(
        store: LocalStore,
        now: Date = Date(),
        graceInterval: TimeInterval = minimumGraceInterval
    ) -> SweepReport {
        let effectiveGrace = max(graceInterval, minimumGraceInterval)
        let clipboard = sweepClipboardOrphans(store: store, now: now, graceInterval: effectiveGrace)
        TerminalRunner.pruneExpiredSpillLogs(in: store.outputDirectory)
        return SweepReport(
            clipboardOrphans: clipboard,
            screenshotBackdropStaging: 0
        )
    }

    /// 1) Reconciles `Clipboard/` against `clipboard(file_path, thumb_path)`.
    @discardableResult
    public static func sweepClipboardOrphans(
        store: LocalStore,
        now: Date = Date(),
        graceInterval: TimeInterval = minimumGraceInterval
    ) -> Int {
        let dir = store.clipboardDirectory
        let fm = FileManager.default
        guard fm.fileExists(atPath: dir.path) else { return 0 }
        guard let rows = try? store.db.query(
            "SELECT file_path, thumb_path FROM clipboard WHERE file_path IS NOT NULL OR thumb_path IS NOT NULL"
        ) else { return 0 }

        var referencedNames = Set<String>()
        for row in rows {
            for col in ["file_path", "thumb_path"] {
                guard let path = row.string(col), !path.isEmpty else { continue }
                referencedNames.insert(URL(fileURLWithPath: path).lastPathComponent)
            }
        }

        let cutoff = now.addingTimeInterval(-max(graceInterval, minimumGraceInterval))
        guard let entries = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }

        var removed = 0
        for entry in entries {
            guard !referencedNames.contains(entry.lastPathComponent) else { continue }
            guard let values = try? entry.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]),
                  values.isRegularFile == true,
                  let modified = values.contentModificationDate,
                  modified < cutoff else { continue }
            if (try? fm.removeItem(at: entry)) != nil {
                removed += 1
            }
        }
        return removed
    }

    /// 2) Removes stale hidden staging directories (`.` prefix) under `ScreenshotBackdrops/`.
    @discardableResult
    public static func sweepScreenshotBackdropStaging(
        in root: URL,
        now: Date = Date(),
        graceInterval: TimeInterval = minimumGraceInterval
    ) -> Int {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path) else { return 0 }
        let cutoff = now.addingTimeInterval(-max(graceInterval, minimumGraceInterval))
        guard let entries = try? fm.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: []
        ) else { return 0 }

        var removed = 0
        for entry in entries {
            let name = entry.lastPathComponent
            guard name.hasPrefix("."), name != ".", name != "..", name != ".DS_Store" else { continue }
            guard let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey]),
                  values.isDirectory == true,
                  let modified = values.contentModificationDate,
                  modified < cutoff else { continue }
            if (try? fm.removeItem(at: entry)) != nil {
                removed += 1
            }
        }
        return removed
    }
}
