import DirectActions
import Foundation

/// Reads the login shell's PATH once so terminal commands and scripts find the same tools as the user's shell.
public enum LoginShellPath {
    // Interactive login reads .zshrc as well as the profile. Ignore banners and logout output.
    package static let load = Task.detached(priority: .utility) {
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? ""
        let paths = await probe(shell: shell.hasPrefix("/") ? shell : "/bin/zsh")
        TerminalRunner.loginDirectories.withLock { $0 = paths }
    }

    public static func loadIfNeeded() { _ = load }

    static func probe(shell: String, environment: [String: String] = TerminalRunner.sanitizedEnvironment()) async -> [String] {
        let bash = shell.hasSuffix("/bash") ? #"if [ -r "$HOME/.bashrc" ]; then . "$HOME/.bashrc"; fi; "# : ""
        let command = bash + #"/usr/bin/printf '\0'; /usr/bin/printenv PATH; /usr/bin/printf '\0'"#
        guard let result = try? await PluginProcess.command(shell, ["-ilc", command],
            cwd: FileManager.default.homeDirectoryForCurrentUser, seconds: 1.5, environment: environment),
            result.exitCode == 0 else { return [] }
        let fields = result.stdout.components(separatedBy: "\0")
        guard fields.count >= 3 else { return [] }
        return fields[fields.count - 2].split(separator: "\n").first?.split(separator: ":")
            .filter { $0.hasPrefix("/") }.map(String.init) ?? []
    }
}
