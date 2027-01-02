import DirectActions

/// The displayed query and the consumed command token have separate lifetimes.
public struct LauncherInputState: Equatable {
    public private(set) var text = ""
    public private(set) var command: KeywordCommand?
    public private(set) var pendingKeyword: String?
    public private(set) var links = false
    public var linkToken = "link"

    public init() {}

    public var hasScope: Bool { command != nil || links }

    public var rawQuery: String {
        if links { return linkToken + " " + text }
        return command.map { $0.keyword + " " + text } ?? text
    }

    public mutating func edit(_ value: String, keywords: KeywordRegistry) {
        pendingKeyword = nil
        if !hasScope, let query = Self.match(value, keyword: linkToken) {
            links = true
            text = query
        } else if !hasScope, let (matched, query) = keywords.matchInput(value) {
            command = matched
            text = query
        } else {
            text = value
        }
    }

    public mutating func replaceRawQuery(_ value: String, keywords: KeywordRegistry) {
        leaveCommand()
        edit(value, keywords: keywords)
    }

    /// Keep the input editable until the user picks a command sharing this keyword.
    public mutating func showChoices(for keyword: String, input: String) {
        leaveCommand()
        pendingKeyword = keyword
        text = input
    }

    public mutating func enterWebsite(_ website: KeywordCommand, query: String) {
        leaveCommand()
        command = website
        text = query
    }

    public mutating func enterLinks(_ query: String) {
        leaveCommand()
        links = true
        text = query
    }

    public mutating func leaveCommand() {
        pendingKeyword = nil
        command = nil
        links = false
    }

    /// Native text editing calls this even when the field has no characters to delete.
    public mutating func backspaceOnEmptyText() -> Bool {
        guard text.isEmpty, hasScope else { return false }
        leaveCommand()
        return true
    }

    /// Like keyword commands, the token is committed only by a following space.
    private static func match(_ input: String, keyword: String) -> String? {
        guard !keyword.isEmpty else { return nil }
        let trimmed = input.drop(while: { $0.isWhitespace })
        guard let space = trimmed.firstIndex(where: { $0.isWhitespace }),
              trimmed[..<space].caseInsensitiveCompare(keyword) == .orderedSame else { return nil }
        return String(trimmed[space...].drop(while: { $0.isWhitespace }))
    }
}
