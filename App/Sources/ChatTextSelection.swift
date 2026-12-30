import AppKit
import SwiftUI
import Theme
import ToolService

enum ChatTextSelection {
    static func attributes(for scheme: ColorScheme) -> [NSAttributedString.Key: Any] {
        [
            .backgroundColor: NSColor(SolidWindowPalette.actionFill(scheme)),
            .foregroundColor: NSColor(SolidWindowPalette.actionForeground(scheme))
        ]
    }
}

private struct ChatCopyFeedbackActionKey: EnvironmentKey {
    static var defaultValue: (() -> Void)? { nil }
}
extension EnvironmentValues {
    var chatCopyFeedbackAction: (() -> Void)? {
        get { self[ChatCopyFeedbackActionKey.self] }
        set { self[ChatCopyFeedbackActionKey.self] = newValue }
    }
}
extension NSAttributedString.Key {
    static let chatSelectionText = NSAttributedString.Key("AskySelectionText")
}

/// Attachment glyphs retain readable source when copied.
class ChatSelectableTextView: NSTextView {
    var copyFeedbackAction: (() -> Void)?
    weak var selectionGroup: ChatSelectionGroup?

    var selectedContent: String { selectionGroup?.selectedText ?? localSelectedContent }

    // Only the first responder gets AppKit's selected foreground. Other blocks in
    // the same drag need the same ink without changing their cached Markdown.
    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting flag: Bool) {
        let previous = selectedRange()
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: flag)
        guard previous != selectedRange() else { return }
        if previous.length > 0, let storage = textStorage, NSMaxRange(previous) <= storage.length {
            layoutManager?.removeTemporaryAttribute(.foregroundColor, forCharacterRange: previous)
        }
        applySelectionForeground()
    }

    func applySelectionForeground() {
        let range = selectedRange()
        guard range.length > 0, let storage = textStorage, NSMaxRange(range) <= storage.length,
              let color = selectedTextAttributes[.foregroundColor] as? NSColor else { return }
        layoutManager?.addTemporaryAttribute(.foregroundColor, value: color, forCharacterRange: range)
    }

    var localSelectedContent: String {
        guard let storage = textStorage else { return "" }
        let range = selectedRange()
        guard range.location != NSNotFound, range.length > 0, NSMaxRange(range) <= storage.length else { return "" }
        var result = ""
        storage.enumerateAttributes(in: range) { attributes, segment, _ in
            if let source = attributes[.chatSelectionText] as? String { result += source }
            else if attributes[.attachment] == nil { result += (storage.string as NSString).substring(with: segment) }
        }
        return result
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if newSize.width > 0, let container = textContainer, !container.widthTracksTextView,
           container.containerSize.width != newSize.width {
            container.containerSize = NSSize(width: newSize.width, height: .greatestFiniteMagnitude)
        }
    }

    override var firstBaselineOffsetFromTop: CGFloat {
        guard let manager = layoutManager, let container = textContainer else {
            return super.firstBaselineOffsetFromTop
        }
        manager.ensureLayout(for: container)
        guard manager.numberOfGlyphs > 0 else {
            return ceil(NSFont.systemFont(ofSize: 14).ascender)
        }
        let lineRect = manager.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)
        let location = manager.location(forGlyphAt: 0)
        var baseline = lineRect.minY + location.y
        let charIndex = manager.characterIndexForGlyph(at: 0)
        if let storage = textStorage, charIndex < storage.length,
           let attachment = storage.attribute(.attachment, at: charIndex, effectiveRange: nil) as? NSTextAttachment {
            if let cell = attachment.attachmentCell {
                baseline += cell.cellBaselineOffset().y
            } else {
                baseline += attachment.bounds.origin.y
            }
        }
        return textContainerOrigin.y + baseline
    }

    override func copy(_ sender: Any?) {
        if MessageClipboard.copy(selectedContent) { copyFeedbackAction?() }
    }

    override func cursorUpdate(with event: NSEvent) {
        guard !ActionArrowCursor.applyIfCovered(event, in: window) else { return }
        super.cursorUpdate(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
        guard !ActionArrowCursor.applyIfCovered(event, in: window) else { return }
        super.mouseMoved(with: event)
    }

    override func selectAll(_ sender: Any?) {
        if let selectionGroup { selectionGroup.selectAll() }
        else { super.selectAll(sender) }
    }

    override func mouseDown(with event: NSEvent) {
        if selectionGroup?.trackDrag(from: self, event: event) == true { return }
        selectionGroup?.clear(except: self)
        super.mouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { selectionGroup?.clear(); return }
        if !event.modifierFlags.contains(.command) { selectionGroup?.clear(except: self) }
        super.keyDown(with: event)
    }
}
