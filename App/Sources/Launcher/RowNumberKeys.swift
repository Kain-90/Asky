import AppKit
import Observation
import SwiftUI

/// ⌘1 to ⌘9 open the first nine rows on screen. Holding ⌘ alone labels those rows.
@MainActor @Observable
final class RowNumberKeys {
    /// The list as laid out, top to bottom. Rows without an ID, such as section headers, take no number.
    struct Layout {
        struct Row {
            var id: String?
            var height: CGFloat = LauncherLayout.rowHeight + LauncherLayout.rowSpacing

            static let header = Self(id: nil, height: LauncherLayout.sectionHeaderHeight)
        }

        var top: CGFloat = LauncherLayout.listTopPadding
        var rows: [Row]
    }

    /// The scrolled part of the list, without the search field above and the action bar below.
    struct Viewport: Equatable {
        var offset: CGFloat = 0
        var height: CGFloat = 0
        var header: CGFloat = 0
        var footer: CGFloat = 0
    }

    static let limit = 9
    /// Long enough that ⌘C, ⌘K and the like never flash the labels.
    static let delay = Duration.milliseconds(200)
    private static let digitKeys: [UInt16: Int] = [18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9]
    private static let keypadKeys: [UInt16: Int] = [83: 1, 84: 2, 85: 3, 86: 4, 87: 5, 88: 6, 89: 7, 91: 8, 92: 9]
    private static let modifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    /// Numbers to draw, keyed by row. Empty unless ⌘ is held.
    private(set) var numbers: [String: Int] = [:]

    @ObservationIgnored private let layout: @MainActor () -> Layout?
    /// True when the user or a plugin already gave ⌘ with this key another job.
    @ObservationIgnored private let isReserved: @MainActor (UInt16) -> Bool
    @ObservationIgnored private let onHide: @MainActor () -> Void
    @ObservationIgnored private var reservedNumbers: Set<Int> = []
    @ObservationIgnored private var isShown = false
    /// Another key was pressed during this hold, so the labels stay away until ⌘ goes up.
    @ObservationIgnored private var spent = false
    @ObservationIgnored private var revealTask: Task<Void, Never>?
    @ObservationIgnored var viewport = Viewport() {
        didSet { if viewport != oldValue { refresh() } }
    }

    init(layout: @escaping @MainActor () -> Layout?, isReserved: @escaping @MainActor (UInt16) -> Bool,
         onHide: @escaping @MainActor () -> Void) {
        self.layout = layout
        self.isReserved = isReserved
        self.onHide = onHide
    }

    static func digit(for keyCode: UInt16) -> Int? { digitKeys[keyCode] ?? keypadKeys[keyCode] }

    static func number(for event: NSEvent) -> Int? {
        guard event.type == .keyDown, event.modifierFlags.intersection(modifiers) == .command else { return nil }
        return digit(for: event.keyCode)
    }

    /// Rows that show at least half of their height between the search field and the action bar.
    static func visibleIDs(in layout: Layout, viewport: Viewport) -> [String] {
        var ids: [String] = []
        var top = viewport.header + layout.top - viewport.offset
        for row in layout.rows {
            let middle = top + row.height / 2
            top += row.height
            if middle > viewport.height - viewport.footer { break }
            guard middle >= viewport.header, let id = row.id else { continue }
            ids.append(id)
            if ids.count == limit { break }
        }
        return ids
    }

    /// Follow ⌘ going down and up. Digits are left to the list's own key handler.
    func observe(_ event: NSEvent) {
        let held = event.modifierFlags.intersection(Self.modifiers)
        switch event.type {
        case .flagsChanged:
            if !held.contains(.command) { reset() }
            else if held == .command { arm() }
            else { hide() }
        case .keyDown where held.contains(.command) && Self.number(for: event) == nil,
             .leftMouseDown where held.contains(.command), .rightMouseDown where held.contains(.command):
            spend()
        default:
            break
        }
    }

    /// The row a digit opens, `.some(nil)` when the list has no such row, or nil when the key is not ours.
    func row(for event: NSEvent) -> String?? {
        guard let number = Self.number(for: event), !isReserved(event.keyCode), let layout = layout() else { return nil }
        let ids = Self.visibleIDs(in: layout, viewport: viewport)
        return .some(ids.indices.contains(number - 1) ? ids[number - 1] : nil)
    }

    func refresh() {
        guard isShown else { return }
        var next: [String: Int] = [:]
        if let layout = layout() {
            for (index, id) in Self.visibleIDs(in: layout, viewport: viewport).enumerated()
            where !reservedNumbers.contains(index + 1) {
                next[id] = index + 1
            }
        }
        if numbers != next { numbers = next }
    }

    func spend() {
        spent = true
        hide()
    }

    func reset() {
        spent = false
        hide()
    }

    private func arm() {
        guard !spent, !isShown, revealTask == nil else { return }
        revealTask = Task { [weak self] in
            do { try await Task.sleep(for: Self.delay) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.revealTask = nil
            self.isShown = true
            self.reservedNumbers = Set(Self.digitKeys.filter { self.isReserved($0.key) }.values)
            self.refresh()
        }
    }

    private func hide() {
        revealTask?.cancel()
        revealTask = nil
        guard isShown else { return }
        isShown = false
        numbers = [:]
        onHide()
    }
}

/// The trailing edge of a row. The number takes the place of the accessory, so the title never moves.
struct RowNumberSlot<Accessory: View>: View {
    let number: Int?
    @ViewBuilder let accessory: Accessory
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .trailing) {
            accessory.opacity(number == nil ? 1 : 0)
            if let number { RowNumberLabel(number: number).transition(.opacity) }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: number == nil)
    }
}

struct RowNumberLabel: View {
    let number: Int

    var body: some View {
        LauncherActionKeyCap(value: "⌘ \(number)", size: .compact).fixedSize()
    }
}
