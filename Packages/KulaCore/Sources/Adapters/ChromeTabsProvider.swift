import Foundation
import AppKit
import Contracts
import ToolService
import Search

public typealias ChromeBridge = LauncherChromeBridge

/// Launcher provider: cached results are shown first; the cache is refreshed in the background with a bounded lifetime.
public final class ChromeTabsProvider: SearchProvider, @unchecked Sendable {
    public let source = SearchSource.chromeTab
    let bridge: ChromeBridge
    let cache = CacheBox()
    let maxAge: TimeInterval

    final class CacheBox: @unchecked Sendable {
        let lock = NSLock()
        var tabs: [ChromeBridge.Tab] = []
        var at = Date.distantPast
        var generation = 0
        var refresh: Task<Void, Never>?
    }

    public init(bridge: ChromeBridge = .init(), maxAge: TimeInterval = 5) {
        self.bridge = bridge
        self.maxAge = maxAge
    }

    /// Pure in-memory tab search when a snapshot is already warm; returns `nil` if not yet fetched.
    public func searchCached(_ query: String, limit: Int) -> [SearchResult]? {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard limit > 0 else { return [] }
        guard bridge.isRunning else { return [] }
        let (tabs, loaded, stale) = cache.lock.withLock {
            (cache.tabs, cache.at != .distantPast, Date().timeIntervalSince(cache.at) > maxAge)
        }
        guard loaded else { return nil }
        if stale { refreshInBackground() }
        return rankTabs(tabs, query: q, limit: limit)
    }

    public func search(_ query: String, limit: Int) async -> [SearchResult] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !Task.isCancelled, limit > 0, bridge.isRunning else { return [] }
        let (snapshot, stale, generation) = cache.lock.withLock {
            (cache.tabs, Date().timeIntervalSince(cache.at) > maxAge, cache.generation)
        }
        var tabs = snapshot
        if stale {
            if snapshot.isEmpty {
                tabs = (try? await bridge.tabs(authorizedOnly: true)) ?? []
                guard !Task.isCancelled, cache.lock.withLock({
                    guard generation == cache.generation else { return false }
                    cache.tabs = tabs
                    cache.at = Date()
                    return true
                }) else { return [] }
            } else {
                refreshInBackground()
            }
        }
        return rankTabs(tabs, query: q, limit: limit)
    }

    private func rankTabs(_ tabs: [ChromeBridge.Tab], query q: String, limit: Int) -> [SearchResult] {
        if q.isEmpty {
            return tabs.prefix(limit).map { tab in
                SearchResult(source: .chromeTab, target: tab.ref, title: tab.title.isEmpty ? tab.url : tab.title,
                             subtitle: tab.url, actions: [.switchTo, .copy(tab.url)], score: 1)
            }
        }
        let pinyinQuery = PinyinMatcher.normalizeQuery(q)
        return tabs.compactMap { t -> SearchResult? in
            let title = t.title.lowercased(), url = t.url.lowercased()
            let directScore: Double = title.hasPrefix(q) ? 0.9 : title.contains(q) ? 0.7 : url.contains(q) ? 0.5 : 0
            let pinyinScore: Double
            if let pinyinQuery, let candidate = PinyinCandidate(t.title),
               let s = PinyinMatcher.score(queryBytes: pinyinQuery, in: candidate) {
                pinyinScore = s
            } else {
                pinyinScore = 0
            }
            let score = max(directScore, pinyinScore)
            guard score > 0 else { return nil }
            return SearchResult(source: .chromeTab, target: t.ref, title: t.title.isEmpty ? t.url : t.title,
                                subtitle: t.url, actions: [.switchTo, .copy(t.url)], score: score)
        }.sorted { $0.score > $1.score }.prefix(limit).map { $0 }
    }

    /// Link suggestions must not inherit possibly private URLs.
    public var cachedURLs: [URL] {
        cache.lock.withLock { cache.tabs.compactMap { $0.browser.mayIncludePrivateTabs ? nil : URL(string: $0.url) } }
    }

    public func invalidate() {
        cache.lock.withLock {
            cache.generation += 1
            cache.refresh?.cancel()
            cache.refresh = nil
            cache.tabs = []
            cache.at = .distantPast
        }
    }

    func refreshInBackground() {
        cache.lock.withLock {
            guard cache.refresh == nil, !Task.isCancelled else { return }
            let generation = cache.generation
            cache.refresh = Task { [bridge, cache] in
                guard !Task.isCancelled else { return }
                let tabs = try? await bridge.tabs(authorizedOnly: true)
                cache.lock.withLock {
                    guard generation == cache.generation else { return }
                    if let tabs { cache.tabs = tabs; cache.at = Date() }
                    cache.refresh = nil
                }
            }
        }
    }
}
