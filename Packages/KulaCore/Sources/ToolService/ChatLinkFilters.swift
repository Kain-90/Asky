import Foundation

/// Host and image filters for link previews.
extension ChatLinkService {
    private static let trackerHostSuffixes = [
        "scorecardresearch.com",
        "doubleclick.net",
        "google-analytics.com",
        "googletagmanager.com",
        "googlesyndication.com",
        "adservice.google.com",
        "quantserve.com",
        "chartbeat.net",
        "omtrdc.net"
    ]

    private static let noiseDirectorySegments = [
        "/icons/", "/icon/", "/sprites/", "/sprite/", "/emoji/", "/emojis/",
        "/badges/", "/avatars/", "/avatar/"
    ]

    private static let noiseTokenRegex = try! NSRegularExpression(
        pattern: #"(?<![a-z0-9])(favicon|sprite|sprites|spacer|blank|transparent|1x1|pixel|spinner|loading|placeholder|qrcode|arrow|arrows|chevron|caret|rating|ratings|score-\d+|dianping-score|btn|ic|icon|icons|badge|badges)(?![a-z])"#,
        options: .caseInsensitive
    )

    static func isLikelyTrackerOrNoise(_ url: URL) -> Bool {
        let host = (url.host ?? "").lowercased()
        if trackerHostSuffixes.contains(where: { host == $0 || host.hasSuffix("." + $0) }) {
            return true
        }
        if host.hasPrefix("pixel.") || host.hasPrefix("beacon.") || host.hasPrefix("metrics.") {
            return true
        }
        let path = url.path.lowercased()
        if (host == "www.facebook.com" || host == "facebook.com") && path == "/tr" {
            return true
        }
        if noiseDirectorySegments.contains(where: { path.contains($0) }) {
            return true
        }
        let filename = url.deletingPathExtension().lastPathComponent
        let filenameRange = NSRange(location: 0, length: (filename as NSString).length)
        if noiseTokenRegex.firstMatch(in: filename, range: filenameRange) != nil {
            return true
        }
        return false
    }

    static func isXiaohongshuHost(_ rawHost: String) -> Bool {
        let host = rawHost.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        if host == "xiaohongshu.com" || host.hasSuffix(".xiaohongshu.com") {
            return true
        }
        let labels = host.split(separator: ".").map(String.init)
        guard labels.count >= 2,
              labels[labels.count - 2] == "xhslink",
              let tld = labels.last,
              (2...10).contains(tld.count),
              tld.unicodeScalars.allSatisfy({ ($0.value >= 97 && $0.value <= 122) }) else {
            return false
        }
        return true
    }
}
