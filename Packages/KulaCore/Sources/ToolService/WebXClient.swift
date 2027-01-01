import Contracts
import Foundation

/// Wire formats and endpoint selection for bounded link previews of X posts.
enum WebXClient {
    struct Target: Sendable {
        let handle: String?
        let id: String
        let isArticlePath: Bool

        var handleSegment: String { handle ?? "i" }
    }

    private static let hosts: Set<String> = [
        "x.com", "www.x.com", "mobile.x.com", "m.x.com",
        "twitter.com", "www.twitter.com", "mobile.twitter.com", "m.twitter.com",
        "fxtwitter.com", "vxtwitter.com", "fixupx.com", "fixvx.com", "twittpr.com",
        "api.fxtwitter.com", "api.vxtwitter.com", "api.fixupx.com", "api.fixvx.com", "api.twittpr.com",
        "nitter.net", "xcancel.com"
    ]
    private static let statusPath = try! NSRegularExpression(
        pattern: #"^/(?:i/web/|i/|([a-z0-9_]+)/)(status(?:es)?|article)/([0-9]+)(?:/|$)"#,
        options: [.caseInsensitive]
    )

    static func target(for url: URL) -> Target? {
        if url.host?.lowercased() == "publish.twitter.com" {
            guard PublicFetchPolicy.standardShapeAllows(url),
                  let inner = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?.first(where: { $0.name == "url" })?.value,
                  let embedded = URL(string: inner) else { return nil }
            return directTarget(embedded)
        }
        return directTarget(url)
    }

    private static func directTarget(_ url: URL) -> Target? {
        guard let host = url.host?.lowercased(), hosts.contains(host),
              PublicFetchPolicy.standardShapeAllows(url) else { return nil }
        let path = url.path
        let ns = path as NSString
        guard let match = statusPath.firstMatch(in: path, range: NSRange(location: 0, length: ns.length)) else {
            return nil
        }
        let handle = match.range(at: 1)
        return Target(handle: handle.location == NSNotFound ? nil : ns.substring(with: handle),
                      id: ns.substring(with: match.range(at: 3)),
                      isArticlePath: ns.substring(with: match.range(at: 2)).lowercased() == "article")
    }

    static func syndicationURL(id: String) -> URL? {
        URL(string: "https://cdn.syndication.twimg.com/tweet-result?id=\(id)&lang=en&token=0")
    }

    private static func fxStatusURL(handle: String, id: String) -> URL? {
        var url = URLComponents(string: "https://api.fxtwitter.com")
        url?.path = "/\(handle)/status/\(id)"
        return url?.url
    }

    static func fxStatusURLs(handle: String, id: String) -> [URL] {
        [handle, "2"].compactMap { fxStatusURL(handle: $0, id: id) }
    }

    struct Post: Sendable {
        let raw: JSONValue
        let author: JSONValue?
        let article: JSONValue?
        let text: String
        let createdAt: String?
        let handle: String?
        let id: String?
        let avatar: String?
        let isVerified: Bool
        let badge: String?
        private let source: Source

        enum Source { case syndication, fx }

        init?(_ raw: JSONValue?, source: Source) {
            guard let raw, case .object = raw, raw["__typename"]?.stringValue != "TweetTombstone" else { return nil }
            self.raw = raw
            self.source = source
            let isSyndication = source == .syndication
            let author = raw[isSyndication ? "user" : "author"]
            self.author = author?.objectValue == nil ? nil : author
            let name = author?["screen_name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            handle = name?.isEmpty == false ? name : nil
            id = raw[isSyndication ? "id_str" : "id"]?.stringValue
            article = raw["article"]?.objectValue == nil ? nil : raw["article"]
            let note = raw["note_tweet"]?["note_tweet_results"]?["result"]?["text"]?.stringValue
            text = note ?? raw["text"]?.stringValue ?? ""
            let date = raw["created_at"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            createdAt = date?.isEmpty == false ? date : nil
            avatar = isSyndication
                ? author?["profile_image_url_https"]?.stringValue?.replacingOccurrences(of: "_normal.", with: "_200x200.")
                : author?["avatar_url"]?.stringValue
            isVerified = author?["verified"]?.boolValue == true || author?["is_blue_verified"]?.boolValue == true
                || author?["verification"]?["verified"]?.boolValue == true
            badge = author?["highlighted_label"]?["badge"]?["url"]?.stringValue
        }

        var quote: Post? { Post(raw[source == .syndication ? "quoted_tweet" : "quote"], source: source) }
        var articleTitle: String? { article?["title"]?.stringValue }
        var articlePreview: String? { article?["preview_text"]?.stringValue }
        var articleCover: String? { article?["cover_media"]?["media_info"]?["original_img_url"]?.stringValue }
        var favoriteCount: Int? { raw["favorite_count"]?.numberValue.flatMap(Int.init(exactly:)) }
    }

    static func syndication(_ data: Data, expectedID: String? = nil) -> Post? {
        guard let value = try? JSONDecoder().decode(JSONValue.self, from: data),
              let post = Post(value, source: .syndication) else { return nil }
        // Head previews can use partial metadata. Thread traversal always needs a matching ID.
        if let expectedID, post.id != expectedID { return nil }
        if let id = post.id, id.isEmpty || !id.utf8.allSatisfy({ (48...57).contains($0) }) { return nil }
        return post
    }

    struct Conversation: Sendable {
        let status: Post
        let thread: [Post]
    }

    static func fxTwitter(_ data: Data) -> Conversation? {
        guard let root = try? JSONDecoder().decode(JSONValue.self, from: data),
              root["code"] == nil || root["code"]?.numberValue == 200,
              let post = Post(root["tweet"], source: .fx) ?? Post(root["status"], source: .fx) else { return nil }
        return Conversation(status: post, thread: (root["thread"]?.arrayValue ?? []).compactMap { Post($0, source: .fx) })
    }

    static func parseDate(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let iso = ISO8601DateFormatter()
        if let date = iso.date(from: trimmed) { return iso.string(from: date) }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions.insert(.withFractionalSeconds)
        if let date = fractional.date(from: trimmed) { return iso.string(from: date) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in ["EEE MMM dd HH:mm:ss Z yyyy", "EEE, dd MMM yyyy HH:mm:ss Z"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: trimmed) { return iso.string(from: date) }
        }
        return nil
    }
}
