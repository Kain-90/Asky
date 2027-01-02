import Contracts
import AppKit
import DirectActions

extension NSSavePanel {
    @MainActor
    public func presentSheetOrModal(for host: NSWindow? = nil) async -> NSApplication.ModalResponse {
        await withCheckedContinuation { continuation in
            if let window = host ?? NSApp.keyWindow {
                beginSheetModal(for: window) { continuation.resume(returning: $0) }
            } else {
                begin { continuation.resume(returning: $0) }
            }
        }
    }
}

extension ToolService {
    @MainActor
    public static func chooseLauncherSearchFolder() async -> URL? {
        let panel = NSOpenPanel()
        panel.title = CoreLocalization.text("添加文件搜索范围")
        panel.message = CoreLocalization.text("选择要加入文件搜索范围的文件夹。")
        panel.prompt = CoreLocalization.text("添加")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.resolvesAliases = true
        return await panel.presentSheetOrModal() == .OK ? panel.url?.standardizedFileURL : nil
    }

    @MainActor

    @MainActor
    public static func openLauncherApplication(_ url: URL) async throws {
        guard url.isFileURL, url.pathExtension.lowercased() == "app" else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        // The synchronous open(URL) API can wait on Launch Services while the
        // target app starts. Its async counterpart keeps the launcher responsive.
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.allowsRunningApplicationSubstitution = false
        _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }

    @MainActor
    public static func openLauncherTarget(_ targetURL: URL, withApplicationAt applicationURL: URL) async throws {
        guard applicationURL.isFileURL, applicationURL.pathExtension.lowercased() == "app" else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        let configuration = NSWorkspace.OpenConfiguration()
        _ = try await NSWorkspace.shared.open([targetURL], withApplicationAt: applicationURL, configuration: configuration)
    }
}
