import Foundation
import Contracts
import DirectActions

/// Result of local routing. The terminal only runs via explicit `>`.
public enum Route: Sendable, Equatable {
    case empty
    case calculation(expression: String, value: Double)
    case timestamp(UnixTimestampConversion)
    case conversion(ConversionResult)
    case currency(CurrencyQuery)
    case timeZone(TimeZoneQuery)
    case keyword(KeywordCommand, query: String)
    case terminal(command: String)
    case search(query: String)
}

public struct IntentRouter: Sendable {
    public var keywords: KeywordRegistry
    public var terminalKeyword: String
    public var defaultCurrencyCode: String
    public var defaultTimeZoneIdentifier: String
    public var useNumberGroupingSeparator: Bool

    public init(keywords: KeywordRegistry = KeywordRegistry(),
                terminalKeyword: String = LauncherInputState.defaultTerminalKeyword,
                defaultCurrencyCode: String = CurrencyPresentation.defaultCode,
                defaultTimeZoneIdentifier: String = TimeZonePresentation.defaultIdentifier,
                useNumberGroupingSeparator: Bool = false) {
        self.keywords = keywords
        self.terminalKeyword = terminalKeyword
        self.defaultCurrencyCode = defaultCurrencyCode
        self.defaultTimeZoneIdentifier = defaultTimeZoneIdentifier
        self.useNumberGroupingSeparator = useNumberGroupingSeparator
    }

    /// Priority: explicit terminal → calculation → unit / currency / timezone → keyword → search.
    public func route(_ raw: String) -> Route {
        route(raw, includeTimeZone: true)
    }

    public func route(_ raw: String, includeTimeZone: Bool) -> Route {
        let input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if input.isEmpty { return .empty }
        if let command = LauncherInputState.matchTerminal(raw, keyword: terminalKeyword) {
            let cmd = command.trimmingCharacters(in: .whitespacesAndNewlines)
            return cmd.isEmpty ? .search(query: input) : .terminal(command: cmd)
        }
        if let timestamp = UnixTimestampConversion(input) { return .timestamp(timestamp) }
        if let v = Calculator.evaluate(input) { return .calculation(expression: input, value: v) }
        if let c = UnitConverter.convert(input) { return .conversion(c) }
        if let q = CurrencyQuery.parse(input, defaultTarget: defaultCurrencyCode) { return .currency(q) }
        if includeTimeZone, let tz = TimeZoneConverter.parse(input, defaultTarget: defaultTimeZoneIdentifier) { return .timeZone(tz) }
        if let (cmd, q) = keywords.match(input) { return .keyword(cmd, query: q) }
        return .search(query: input)
    }

    /// Whether the route should also run search providers alongside its direct result.
    public func includesSearch(_ route: Route) -> Bool {
        switch route {
        case .search: true
        case .empty, .terminal, .calculation, .timestamp, .conversion, .currency, .timeZone, .keyword: false
        }
    }

    /// Builds direct-result rows for a non-search route (currency is resolved asynchronously by the caller).
    public func directResults(for route: Route) -> [SearchResult] {
        switch route {
        case .calculation(let expr, let v):
            let s = Calculator.format(v, groupingSeparator: useNumberGroupingSeparator)
            return [SearchResult(source: .calculator, target: TargetRef(kind: "calc", identifier: expr),
                                 title: s, subtitle: expr, actions: [.copy(s)], score: 100)]
        case .timestamp(let value):
            return [SearchResult(source: .calculator, target: TargetRef(kind: "calc", identifier: value.input),
                                 title: value.output, subtitle: value.input, actions: [.copy(value.output)], score: 100)]
        case .conversion(let c):
            let v = c.formattedValue(groupingSeparator: useNumberGroupingSeparator)
            let display = c.display(groupingSeparator: useNumberGroupingSeparator)
            return [SearchResult(source: .conversion, target: TargetRef(kind: "unit", identifier: display),
                                 title: "\(v) \(c.toSymbol)", subtitle: CoreLocalization.format("%@  ↩ 复制", String(describing: display)), actions: [.copy(v)], score: 100)]
        case .keyword(let cmd, let q):
            guard let url = cmd.url(for: q) else { return [] }
            return [SearchResult(source: .keyword, target: TargetRef(kind: "url", identifier: url.absoluteString),
                                 title: CoreLocalization.format("%@：%@", CoreLocalization.text(cmd.name), q),
                                 subtitle: url.absoluteString, actions: [.openURL(url)], score: 100)]
        case .terminal(let cmd):
            return [SearchResult(source: .terminal, target: TargetRef(kind: "terminal", identifier: cmd),
                                 title: CoreLocalization.format("运行：%@", String(describing: cmd)), subtitle: CoreLocalization.text("↩ 在终端中运行"), actions: [.runTerminal(command: cmd)], score: 100)]
        case .timeZone(let q):
            let rows = TimeZoneConverter.conversions(q, preferredTarget: defaultTimeZoneIdentifier)
            return rows.map { row in
                let offset = row.target.offsetText == row.target.name ? "" : " \(row.target.offsetText)"
                let badge = row.target.badgeText.map { " \($0)" } ?? ""
                return SearchResult(
                    source: .timeZone,
                    target: TargetRef(kind: "tz", identifier: row.target.identifier),
                    title: "\(row.target.name)\(offset) \(row.target.formattedTime)\(badge)",
                    subtitle: "",
                    actions: [],
                    score: 100
                )
            }
        case .currency, .search, .empty:
            return []
        }
    }
}
