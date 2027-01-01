import Contracts
import DirectActions
import Foundation
import ToolService

// Run on a GCD queue. The nested sleep deliberately inherits ignored TERM.
private func mockPlugin(_ root: URL, timeout: Bool) throws -> Double {
    let marker = root.appending(path: "plugin.pid")
    let process = Process()
    process.executableURL = URL(filePath: "/bin/sh")
    process.currentDirectoryURL = root
    process.arguments = ["-c", """
        echo $$ > plugin.pid
        trap '' TERM
        /bin/sleep 15 &
        echo $! >> plugin.pid
        wait
        """]
    let exited = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in exited.signal() }
    try process.run()
    let id = process.processIdentifier
    let identity = PluginProcessTree.identity(of: id)
    defer {
        if process.isRunning { PluginProcessTree.terminate(process, launched: identity, wait: true) }
        try? FileManager.default.removeItem(at: marker)
    }
    let launched = Tick.now
    var pids = [pid_t]()
    while pids.count < 2 {
        if elapsed(launched) > 2000 { throw StressFailure("Plugin fixture failed to start") }
        usleep(2000)
        pids = (try? String(contentsOf: marker, encoding: .utf8))?.split(separator: "\n").compactMap { pid_t($0) } ?? []
    }
    guard pids.first == id, getpgid(pids[1]) == id else { throw StressFailure("Plugin group mismatch") }
    let start = Tick.now
    if timeout, exited.wait(timeout: .now() + .milliseconds(100)) != .timedOut {
        throw StressFailure("Hanging plugin exited before timeout")
    }
    PluginProcessTree.terminate(process, launched: identity, wait: true)
    while pids.contains(where: { getpgid($0) == id }) {
        if elapsed(start) > 2_000 { throw StressFailure("Plugin process survived teardown") }
        usleep(5000)
    }
    return elapsed(start)
}

extension StressRun {
    func plugins() async throws {
        let items = (0..<10_000).map { ["id": String($0), "title": "Project \($0)", "copy": "Value \($0)"] }
        let payload = try JSONEncoder().encode(items)
        try await engine("items", count: full ? 10 : 2) { _ in
            let decoded = try JSONDecoder().decode([JSONValue].self, from: payload)
            let filtered = decoded.filter { $0["title"]?.stringValue?.contains("Project") == true }
                .sorted { ($0["title"]?.stringValue ?? "") < ($1["title"]?.stringValue ?? "") }
            let results = try PluginLauncherOutput.results(["items": .array(filtered)], commandID: "mock")
            guard filtered.count == 10_000, results.count == 200 else { throw StressFailure("Plugin list") }
            return results.count
        }
        let root = root
        for timeout in [false, true] {
            let probe = StressProbe(ping: false)
            var values = [Double]()
            for _ in 0..<(full ? 5 : 1) {
                values.append(try await background { try mockPlugin(root, timeout: timeout) })
            }
            rows.append(try await probe.finish(timeout ? "timeout" : "cancel", values, ["survivors": 0]))
        }
    }
}
