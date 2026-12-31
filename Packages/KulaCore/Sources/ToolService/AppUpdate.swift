import CryptoKit
import Foundation
import Contracts

public enum AppUpdateError: LocalizedError, Equatable {
    case network(String)
    case invalidBundle
    case notWritable(String)
    case installFailed(String)

    public var errorDescription: String? {
        switch self {
        case .network(let detail):
            String(format: CoreLocalization.text("无法连接 GitHub：%@"), detail)
        case .invalidBundle: CoreLocalization.text("安装包中没有有效的 Asky.app。")
        case .notWritable(let path):
            String(format: CoreLocalization.text("没有权限写入 %@，无法替换旧版本。"), path)
        case .installFailed(let detail):
            String(format: CoreLocalization.text("安装失败：%@"), detail)
        }
    }
}

/// Version, checksum and download helpers shared by app installation and plugins.
public enum AppUpdate {
    static let repository = "Niall-Young/Asky"

    static func normalizedVersion(_ tag: String) -> String {
        let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.first == "v" || trimmed.first == "V" ? String(trimmed.dropFirst()) : trimmed
    }

    /// Numeric component comparison so "0.0.10" > "0.0.9" and "1.0" == "1.0.0".
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        let parse = { (s: String) -> [Int] in normalizedVersion(s).split(separator: ".").map { Int($0) ?? 0 } }
        let a = parse(candidate), b = parse(current)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    /// `shasum -a 256` format: "<hex>  <file name>".
    static func parseChecksum(_ text: String) -> String? {
        guard let hex = text.split(whereSeparator: \.isWhitespace).first.map(String.init)?.lowercased(),
              hex.count == 64, hex.allSatisfy(\.isHexDigit) else { return nil }
        return hex
    }

    static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func request(_ url: URL, timeoutInterval: TimeInterval = 30) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: timeoutInterval)
        if url.host == "api.github.com" {
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        }
        request.setValue("Asky-Updater", forHTTPHeaderField: "User-Agent")
        return request
    }

    static func sessionConfiguration(requestTimeout: TimeInterval, resourceTimeout: TimeInterval) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = requestTimeout
        configuration.timeoutIntervalForResource = resourceTimeout
        configuration.waitsForConnectivity = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return configuration
    }

    public static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        return false
    }

    static func run(_ executable: String, _ arguments: [String]) throws {
        let result = try PluginProcess.commandSync(executable, arguments, cwd: nil, seconds: 300,
                                                   control: PluginProcessControl())
        guard result.exitCode == 0 else {
            throw AppUpdateError.installFailed(result.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    static let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
}

extension ToolService {
    public static var currentAppVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    public static var currentAppBuild: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
    }

    public static var appRepositoryURL: URL { URL(string: "https://github.com/\(AppUpdate.repository)")! }
}
