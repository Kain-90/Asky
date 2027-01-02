import AppKit

/// Text a plugin asks Asky to paste, with an optional caret position inside it.
public struct PluginTextPaste: Equatable, Sendable {
    public let text: String
    /// Characters between the requested caret position and the end of the text.
    public let cursorStepsFromEnd: Int?
    /// The same distance in UTF-16 units, for editors inside Asky.
    public let trailingUTF16Count: Int?

    public init(text: String, cursor: Int?) {
        let trailing = cursor.map { text.dropFirst($0) }
        self.text = text
        cursorStepsFromEnd = trailing?.count
        trailingUTF16Count = trailing?.utf16.count
    }

    @MainActor
    @discardableResult
    public func copy(to pasteboard: NSPasteboard = .general) -> Bool {
        ClipboardAccess.copyText(text, to: pasteboard)
    }

    /// Pastes into `target` without polluting Asky's clipboard history, repositions the caret,
    /// and restores the previous pasteboard snapshot afterward.
    @MainActor
    public func paste(into target: ClipboardPasteTarget) async -> ClipboardPasteTarget.Result {
        guard let snapshot = ClipboardAccess.snapshotForTemporaryCopy(), ClipboardAccess.copyTransient(text) else {
            return .unavailable
        }
        let transientChangeCount = NSPasteboard.general.changeCount
        let outcome = await target.pasteText(
            expectedChangeCount: transientChangeCount,
            cursorStepsFromEnd: cursorStepsFromEnd,
            trailingUTF16Count: trailingUTF16Count
        )
        if outcome == .posted {
            try? await Task.sleep(for: .milliseconds(220))
        }
        if NSPasteboard.general.changeCount == transientChangeCount {
            _ = ClipboardAccess.restorePasteboardSnapshot(snapshot)
        }
        return outcome
    }
}
