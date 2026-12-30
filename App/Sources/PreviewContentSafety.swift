import AppKit
import Foundation
import WebKit

/// Both viewers wait for the same compiled rules before loading any untrusted content.
/// If WebKit cannot compile the rules the preview stays closed.
@MainActor
enum HTMLPreviewPolicy {
    static let rules = Task { @MainActor in
        // WebKit's content blocker regex subset rejects alternation (the | operator).
        let source = #"""
        [
          {"trigger":{"url-filter":"^https?:"},"action":{"type":"block"}},
          {"trigger":{"url-filter":"^wss?:"},"action":{"type":"block"}}
        ]
        """#
        return try? await WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "AskyOfflinePreview-v1", encodedContentRuleList: source
        )
    }

    static func allows(_ target: URL?, file: URL?) -> Bool {
        guard let target, let file else { return false }
        if target.absoluteString == "about:blank" { return true }
        guard target.isFileURL, file.isFileURL else { return false }
        return target.resolvingSymlinksInPath().standardizedFileURL.path ==
            file.resolvingSymlinksInPath().standardizedFileURL.path
    }
}

/// Pure Swift strict XML sanitizer for untrusted local `.svg` previews (E28 compliant).
///
/// Strips `<!DOCTYPE>` / `<!ENTITY>` declarations, `<script>`, `<foreignObject>`, active/embedded
/// elements, all `on*=` event handler attributes, and any external `http(s)/ws(s)/file/javascript`
/// references before writing a managed single-file static `.svg` for safe rendering.
enum SVGSanitizer {
    private static let maxInputBytes = 4 * 1024 * 1024
    private static let maxCachedFiles = 32
    private static let tempDirectory: URL = FileManager.default.temporaryDirectory
        .appendingPathComponent("AskySanitizedSVG", isDirectory: true)

    private static let forbiddenElements: Set<String> = [
        "script",
        "foreignobject",
        "iframe",
        "object",
        "embed",
        "applet",
        "audio",
        "video",
        "link",
        "meta",
        "base",
    ]

    private static let urlAttributes: Set<String> = [
        "href",
        "src",
        "action",
        "formaction",
        "data",
        "poster",
    ]

    /// Sanitizes raw SVG XML data and returns clean UTF-8 SVG bytes, or `nil` if malformed.
    static func sanitizeSVGData(_ data: Data) -> Data? {
        guard !data.isEmpty, data.count <= maxInputBytes,
              var text = String(data: data, encoding: .utf8) else {
            return nil
        }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }

        // Strip DOCTYPE / ENTITY blocks before XML parsing to prevent entity expansion.
        if let doctypeRegex = try? NSRegularExpression(
            pattern: #"<!DOCTYPE[\s\S]*?(?:\[[\s\S]*?\]\s*)?>"#,
            options: [.caseInsensitive]
        ) {
            let range = NSRange(location: 0, length: (text as NSString).length)
            text = doctypeRegex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
        }
        if let entityRegex = try? NSRegularExpression(
            pattern: #"<!ENTITY[\s\S]*?>"#,
            options: [.caseInsensitive]
        ) {
            let range = NSRange(location: 0, length: (text as NSString).length)
            text = entityRegex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
        }

        guard let cleanInput = text.data(using: .utf8),
              let doc = try? XMLDocument(data: cleanInput, options: [.nodeLoadExternalEntitiesNever]),
              let root = doc.rootElement(),
              root.localName?.lowercased() == "svg" else {
            return nil
        }

        sanitizeElement(root)
        return doc.xmlData(options: [.nodeCompactEmptyElement])
    }

    /// Sanitizes `sourceURL` and writes it to a managed private single `.svg` file (`0o600`).
    static func prepareSanitizedFile(from sourceURL: URL) -> URL? {
        let resolved = sourceURL.resolvingSymlinksInPath().standardizedFileURL
        guard resolved.isFileURL,
              let values = try? resolved.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
              values.isRegularFile == true,
              let size = values.fileSize, size > 0, size <= maxInputBytes,
              let rawData = try? Data(contentsOf: resolved, options: .mappedIfSafe),
              let sanitized = sanitizeSVGData(rawData) else {
            return nil
        }

        let fm = FileManager.default
        do {
            try fm.createDirectory(at: tempDirectory, withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
        } catch {
            return nil
        }

        let mtime = Int64((values.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000)
        let digest = stableHash("\(resolved.path)#\(size)#\(mtime)")
        let outputURL = tempDirectory.appendingPathComponent("svg_\(digest).svg")

        if !fm.fileExists(atPath: outputURL.path) {
            guard fm.createFile(atPath: outputURL.path, contents: sanitized, attributes: [.posixPermissions: 0o600]) else {
                return nil
            }
            pruneOldFiles(in: tempDirectory, keeping: outputURL.lastPathComponent)
        }
        return outputURL
    }

    /// Attempts native CoreSVG vector decoding via `NSImage` into a Retina raster bitmap.
    static func rasterizeVectorImage(at sanitizedSVGURL: URL, maxPixelSize: CGFloat) -> NSImage? {
        guard let nsImage = NSImage(contentsOf: sanitizedSVGURL) else { return nil }
        let sourceSize = nsImage.size
        guard sourceSize.width.isFinite, sourceSize.height.isFinite,
              sourceSize.width >= 4, sourceSize.height >= 4 else {
            return nil
        }
        let maxEdge = max(sourceSize.width, sourceSize.height)
        let scale = min(2.0, maxPixelSize / max(1, maxEdge))
        let targetW = max(1, Int((sourceSize.width * scale).rounded()))
        let targetH = max(1, Int((sourceSize.height * scale).rounded()))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: targetW,
            pixelsHigh: targetH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return nil
        }
        rep.size = NSSize(width: CGFloat(targetW) / 2, height: CGFloat(targetH) / 2)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        guard let graphics = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.current = graphics
        graphics.imageInterpolation = .high
        nsImage.draw(
            in: NSRect(origin: .zero, size: rep.size),
            from: .zero,
            operation: .sourceOver,
            fraction: 1.0
        )
        let result = NSImage(size: rep.size)
        result.addRepresentation(rep)
        return result
    }

    private static func sanitizeElement(_ element: XMLElement) {
        // 1. Sanitize attributes
        if let attributes = element.attributes {
            for attr in attributes {
                guard let name = attr.name else { continue }
                let lowerName = name.lowercased()
                let localName = (attr.localName ?? name).lowercased()

                // Strip all on* event handlers (onload, onclick, onerror, onbegin, ...).
                if localName.hasPrefix("on") || lowerName.hasPrefix("on") {
                    element.removeAttribute(forName: name)
                    continue
                }

                let val = attr.stringValue ?? ""
                if urlAttributes.contains(localName) || lowerName.hasSuffix(":href") {
                    if !isSafeURLAttributeValue(val) {
                        element.removeAttribute(forName: name)
                    }
                    continue
                }

                if localName == "style" {
                    let cleanedStyle = sanitizeStyleString(val)
                    if cleanedStyle.isEmpty {
                        element.removeAttribute(forName: name)
                    } else {
                        attr.stringValue = cleanedStyle
                    }
                    continue
                }

                if containsUnsafeExternalReference(val) {
                    let cleaned = stripUnsafeURLFunctions(in: val)
                    if cleaned.isEmpty || containsUnsafeExternalReference(cleaned) {
                        element.removeAttribute(forName: name)
                    } else {
                        attr.stringValue = cleaned
                    }
                }
            }
        }

        // 2. Sanitize inline <style> text
        if element.localName?.lowercased() == "style" {
            let cleaned = sanitizeStyleString(element.stringValue ?? "")
            element.stringValue = cleaned
        }

        // 3. Recurse on child nodes and strip forbidden elements / processing instructions
        guard let children = element.children else { return }
        for child in children.reversed() {
            if child.kind == .processingInstruction {
                child.detach()
                continue
            }
            guard let childElem = child as? XMLElement else { continue }
            let tag = (childElem.localName ?? childElem.name ?? "").lowercased()
            if forbiddenElements.contains(tag) {
                childElem.detach()
            } else {
                sanitizeElement(childElem)
            }
        }
    }

    private static func isSafeURLAttributeValue(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }
        if trimmed.hasPrefix("#") { return true }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("data:image/png;")
            || lower.hasPrefix("data:image/jpeg;")
            || lower.hasPrefix("data:image/jpg;")
            || lower.hasPrefix("data:image/webp;")
            || lower.hasPrefix("data:image/gif;") {
            return true
        }
        return false
    }

    private static func containsUnsafeExternalReference(_ value: String) -> Bool {
        let lower = value.lowercased()
        let forbiddenTokens = [
            "http://", "https://", "ws://", "wss://",
            "javascript:", "vbscript:", "file://", "ftp://",
            "data:text/html", "data:image/svg", "@import", "expression(",
        ]
        if forbiddenTokens.contains(where: { lower.contains($0) }) { return true }
        return lower.contains("url(") && !lower.contains("url(#") && !lower.contains("url('#") && !lower.contains("url(\"#")
    }

    private static func sanitizeStyleString(_ raw: String) -> String {
        var result = raw
        if let importRegex = try? NSRegularExpression(pattern: #"@import[^;]*;?"#, options: [.caseInsensitive]) {
            let range = NSRange(location: 0, length: (result as NSString).length)
            result = importRegex.stringByReplacingMatches(in: result, range: range, withTemplate: "")
        }
        if let exprRegex = try? NSRegularExpression(pattern: #"expression\s*\([^)]*\)"#, options: [.caseInsensitive]) {
            let range = NSRange(location: 0, length: (result as NSString).length)
            result = exprRegex.stringByReplacingMatches(in: result, range: range, withTemplate: "")
        }
        result = stripUnsafeURLFunctions(in: result)
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func stripUnsafeURLFunctions(in raw: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"url\s*\(\s*([^)]*)\)"#, options: [.caseInsensitive]) else {
            return raw
        }
        let ns = raw as NSString
        let matches = regex.matches(in: raw, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return raw }
        var mutable = raw
        for match in matches.reversed() {
            let inner = ns.substring(with: match.range(at: 1))
                .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'")))
            if !inner.hasPrefix("#") {
                if let swiftRange = Range(match.range, in: mutable) {
                    mutable.replaceSubrange(swiftRange, with: "none")
                }
            }
        }
        return mutable
    }

    private static func stableHash(_ input: String) -> String {
        var hash: UInt64 = 14695981039346656037
        for byte in input.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return String(format: "%016llx", hash)
    }

    private static func pruneOldFiles(in directory: URL, keeping currentName: String) {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ), urls.count > maxCachedFiles else { return }
        let sorted = urls.sorted { a, b in
            let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return da < db
        }
        let overflow = urls.count - maxCachedFiles
        for url in sorted.prefix(overflow) where url.lastPathComponent != currentName {
            try? fm.removeItem(at: url)
        }
    }
}
