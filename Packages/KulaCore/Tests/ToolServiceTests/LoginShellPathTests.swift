import DirectActions
import Foundation
import Testing
@testable import ToolService

@Suite struct LoginShellPathTests {
    @Test func readsInteractiveStartupAndIgnoresBanners() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let bin = root.appending(path: "custom bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try "echo banner; echo warning >&2; export PATH=\"\(bin.path):.:relative::/usr/bin:/bin\"".write(
            to: root.appending(path: ".zshrc"), atomically: true, encoding: .utf8)
        let env = ["HOME": root.path, "ZDOTDIR": root.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        #expect(await LoginShellPath.probe(shell: "/bin/zsh", environment: env) == [bin.path, "/usr/bin", "/bin"])
        #expect(await LoginShellPath.probe(shell: "/nonexistent", environment: env).isEmpty)
        await LoginShellPath.load.value
        let merged = TerminalRunner.searchPath
        #expect(Set(merged).count == merged.count)
        #expect(merged.contains(FileManager.default.homeDirectoryForCurrentUser.path + "/go/bin"))
        #expect(merged.contains("/opt/homebrew/bin"))
    }

    @Test func timesOutAndDiscardsPartialOutput() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try "/bin/sleep 20".write(to: root.appending(path: ".zshrc"), atomically: true, encoding: .utf8)
        let start = ContinuousClock.now
        let paths = await LoginShellPath.probe(shell: "/bin/zsh", environment: ["ZDOTDIR": root.path, "HOME": root.path])
        #expect(paths.isEmpty)
        #expect(start.duration(to: .now) < .seconds(5))
    }
}
