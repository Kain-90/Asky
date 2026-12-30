import AppKit
import Contracts
import Foundation
import PDFKit
import UniformTypeIdentifiers

/// Explicit user-initiated actions on previewed files: save copy, copy text content,
/// drag out to Finder/other apps, and open with the system default application.
@MainActor
public enum GeneratedFileService {
    nonisolated private static let maxFileBytes = 50 * 1024 * 1024

    /// Opens an `NSSavePanel` defaulting to `~/Downloads` and atomically copies the file to the chosen path.
    @discardableResult
    public static func saveCopy(
        of sourceURL: URL,
        suggestedName: String? = nil,
        for window: NSWindow? = nil
    ) async throws -> URL? {
        guard FileManager.default.fileExists(atPath: sourceURL.path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let name = (suggestedName?.isEmpty == false) ? suggestedName! : sourceURL.lastPathComponent
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = name
        let ext = URL(filePath: name).pathExtension
        if !ext.isEmpty, let type = UTType(filenameExtension: ext) {
            panel.allowedContentTypes = [type]
        }
        if let downloads = try? FileManager.default.url(
            for: .downloadsDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ) {
            panel.directoryURL = downloads
        }
        let response = await panel.presentSheetOrModal(for: window)
        guard response == .OK, let destination = panel.url else { return nil }
        let data = try Data(contentsOf: sourceURL)
        try data.write(to: destination, options: .atomic)
        return destination
    }

    /// Extracts and copies human-readable text content from plain/markdown/code, PDF, DOCX, or RTF files.
    @discardableResult
    public static func copyTextContent(of url: URL) -> Bool {
        guard let text = extractCopyableText(of: url), !text.isEmpty else { return false }
        return MessageClipboard.copy(text)
    }

    nonisolated public static func canCopyTextContent(of url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        let ext = url.pathExtension.lowercased()
        if ["pdf", "docx", "rtf"].contains(ext) { return true }
        if case .markdown? = PreviewFile(url: url) { return true }
        if case .plainText? = PreviewFile(url: url) { return true }
        return false
    }

    public static func extractCopyableText(of url: URL) -> String? {
        guard let info = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .ubiquitousItemDownloadingStatusKey]),
              info.isRegularFile == true, info.ubiquitousItemDownloadingStatus != .notDownloaded,
              let size = info.fileSize, size <= maxFileBytes else { return nil }
        let ext = url.pathExtension.lowercased()
        if ext == "pdf" {
            guard let doc = PDFDocument(url: url) else { return nil }
            let text = doc.string?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (text?.isEmpty == false) ? text : nil
        }
        if ext == "docx" || ext == "rtf" {
            guard let attr = try? NSAttributedString(url: url, options: [:], documentAttributes: nil) else {
                return nil
            }
            let text = attr.string.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }
        guard size <= 2 * 1024 * 1024, let data = try? Data(contentsOf: url), data.count <= 2 * 1024 * 1024 else { return nil }
        let encoding: String.Encoding = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
            ? .utf16 : .utf8
        guard var text = String(data: data, encoding: encoding), !text.utf8.contains(0) else { return nil }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        return text
    }

    public static let blockedAutoOpenExtensions: Set<String> = [
        "app", "terminal", "command", "tool", "workflow", "action", "pkg", "mpkg", "dmg",
        "inetloc", "webloc", "fileloc", "applescript", "scpt", "scptd", "osa", "sh", "zsh",
        "bash", "mobileconfig", "shortcut", "url", "alias"
    ]

    public static func isDangerousToAutoOpen(_ url: URL) -> Bool {
        let file = url.resolvingSymlinksInPath()
        guard !blockedAutoOpenExtensions.contains(url.pathExtension.lowercased()),
              !blockedAutoOpenExtensions.contains(file.pathExtension.lowercased()),
              let values = try? file.resourceValues(forKeys: [.contentTypeKey, .isAliasFileKey, .isExecutableKey]),
              values.isAliasFile != true, values.isExecutable != true, let type = values.contentType else {
            return true
        }
        return [UTType.executable, .bundle, .application, .script].contains { type.conforms(to: $0) }
    }

    @discardableResult
    public static func openWithDefaultApp(_ url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        guard !isDangerousToAutoOpen(url) else { return false }
        return NSWorkspace.shared.open(url)
    }

}
