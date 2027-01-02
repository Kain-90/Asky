import Contracts
import Foundation
import LocalStore

extension StressRun {
    func storage() async throws {
        let root = root
        let store = try await background { try LocalStore(root: root) }
        try await wal(store.db)
    }

    private func wal(_ db: Database) async throws {
        try await background { _ = try db.run("INSERT INTO settings(key, value) VALUES('stress.seed', 'seed')") }
        let handles = try await background { try (0..<8).map { _ in try Database(path: db.path) } }
        guard try db.query("PRAGMA journal_mode").first?.string("journal_mode") == "wal"
        else { throw StressFailure("WAL disabled") }
        let count = full ? 250 : 50
        let probe = StressProbe(ping: false)
        var reads = [Double](), writes = [Double]()
        try await withThrowingTaskGroup(of: (Bool, [Double]).self) { group in
            for (worker, handle) in handles.enumerated() {
                group.addTask {
                    try await background {
                        let values = try (0..<count).map { i in
                            let start = Tick.now
                            if worker < 3 {
                                try handle.run("INSERT INTO settings(key, value) VALUES(?, ?)",
                                               ["stress.\(worker).\(i)", "项目报告 \(i)"])
                            } else if i.isMultiple(of: 2) {
                                _ = try handle.query("SELECT key, value FROM settings WHERE key LIKE 'stress.%' LIMIT 50")
                            } else {
                                guard try handle.scalarInt("SELECT length(value) FROM settings WHERE key = 'stress.seed'") > 0
                                else { throw StressFailure("Missing stored data") }
                            }
                            return elapsed(start)
                        }
                        return (worker < 3, values)
                    }
                }
            }
            for try await (writer, samples) in group {
                if writer { writes += samples } else { reads += samples }
            }
        }
        guard try db.scalarInt("SELECT COUNT(*) FROM settings WHERE key LIKE 'stress.%'") == count * 3 + 1,
              try db.query("PRAGMA integrity_check").first?.string("integrity_check") == "ok"
        else { throw StressFailure("Lost writes or integrity failure") }
        let row = try await probe.finish("wal.write", writes, ["busyErrors": 0])
        rows.append(row)
        rows.append(StressRow(name: "wal.read", latency: StressMetrics(reads), startMB: row.startMB,
                              peakMB: row.peakMB, endMB: row.endMB, deltaMB: row.deltaMB,
                              hitch: nil, details: ["busyErrors": 0]))
    }
}
