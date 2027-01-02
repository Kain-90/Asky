import AppKit
import Carbon.HIToolbox
import Contracts
import ToolService

/// Section headers and results in the order they are drawn.
enum LauncherListRow: Identifiable {
    case header(id: String, title: String)
    case result(index: Int, value: SearchResult)

    var id: String {
        switch self {
        case .header(let id, _): id
        case .result(_, let value): value.id
        }
    }
}

extension LauncherModel {
    /// Flatten sections so even an unrealized row has a scroll target in the lazy stack.
    var listRows: [LauncherListRow] {
        let visible = Array(results.enumerated())
        if let first = visible.first, hasAnswerCard {
            var rows: [LauncherListRow] = [.result(index: first.offset, value: first.element)]
            if visible.count > 1 {
                rows.append(.header(id: "answer-commands", title: L10n.text("搜索指令")))
                rows += visible.dropFirst().map { .result(index: $0.offset, value: $0.element) }
            }
            return rows
        }
        guard let sections = groupedResultSections else {
            return visible.map { .result(index: $0.offset, value: $0.element) }
        }
        return sections.groups.flatMap { group -> [LauncherListRow] in
            let header = LauncherListRow.header(id: "section:\(group.title)", title: group.title)
            return (sections.showsHeaders ? [header] : []) + group.indices.map {
                .result(index: $0, value: visible[$0].element)
            }
        }
    }

    /// Requests waiting for the user stay above the results of an empty root search.
    var pendingConfirmationCount: Int {
        let isRootEmptyQuery = !hasScope && query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return isRootEmptyQuery ? app.confirmations.queue.count : 0
    }

    var splitListHeader: String? {
        let showsRecent = filter == .files && folderScope == nil
            && inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return showsRecent ? L10n.text("最近项目", table: .launcher)
            : (filter == .quickLinks ? L10n.text("快速链接") : nil)
    }

    func makeRowNumbers() -> RowNumberKeys {
        RowNumberKeys(
            layout: { [weak self] in self?.rowNumberLayout },
            isReserved: { [weak self] in self?.reservesRowNumber(keyCode: $0) ?? true },
            onHide: { [weak self] in
                guard let self, self.hasDeferredResults else { return }
                self.hasDeferredResults = false
                // A newer query publishes its own rows.
                if !self.hasStaleResults { self.publish() }
            }
        )
    }

    /// Nil while something other than the list owns the keyboard.
    private var rowNumberLayout: RowNumberKeys.Layout? {
        guard activeForm == nil, !isActionsMenuPresented, !isAppMenuPresented, !typeMenu.isPresented, !tagMenu.isPresented,
              (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return nil }
        typealias Row = RowNumberKeys.Layout.Row
        if let pluginUI {
            guard pluginUI.page?.type == "list", !pluginUI.rows.isEmpty else { return nil }
            var group: String?
            return .init(rows: pluginUI.rows.flatMap { item -> [Row] in
                defer { group = item.listGroup }
                return (item.listGroup != nil && item.listGroup != group ? [.header] : []) + [Row(id: item.id)]
            })
        }
        guard !results.isEmpty else { return nil }
        if usesSplitResultLayout {
            let rows = results.map { Row(id: $0.id) }
            return splitListHeader == nil ? .init(rows: rows) : .init(top: 0, rows: [.header] + rows)
        }
        let list = listRows
        var rows = list.map { row -> Row in
            switch row {
            case .header: .header
            case .result(let index, let value):
                index == 0 && hasAnswerCard
                    ? Row(id: value.id, height: LauncherLayout.answerCardHeight + LauncherLayout.answerCardSpacing)
                    : Row(id: value.id, height: LauncherLayout.rowHeight)
            }
        }
        if pendingConfirmationCount > 0 {
            let pending = Row(id: nil, height: LauncherLayout.rowHeight * CGFloat(pendingConfirmationCount))
            rows = [.header, pending] + rows
        }
        return .init(top: listTopInset(for: list), rows: rows)
    }

    /// A section header already carries its own space above.
    func listTopInset(for rows: [LauncherListRow]) -> CGFloat {
        if pendingConfirmationCount > 0 { return 0 }
        if case .header = rows.first { return 0 }
        return LauncherLayout.listTopPadding
    }

    private func reservesRowNumber(keyCode: UInt16) -> Bool {
        if let number = RowNumberKeys.digit(for: keyCode), let pluginUI,
           pluginUI.actions.contains(where: { $0.shortcut == "cmd+\(number)" }) { return true }
        return app.reservesCommandKey(keyCode, alongside: .execute)
    }

    /// Same as selecting the row and pressing Return.
    func openNumberedRow(_ event: NSEvent) -> Bool {
        guard let row = rowNumbers.row(for: event) else { return false }
        guard !event.isARepeat else { return true }
        // Deferred rows arrive here, so find the row by identity afterwards.
        rowNumbers.spend()
        guard let id = row else { return true }
        let index: Int?
        if let pluginUI { index = pluginUI.rows.firstIndex { $0.id == id } }
        else { index = hasStaleResults ? nil : results.firstIndex { $0.id == id } }
        guard let index else { return true }
        selection = index
        submit()
        return true
    }
}

extension AppModel {
    /// A shortcut the user recorded keeps working; the row number on the same key steps aside.
    func reservesCommandKey(_ keyCode: UInt16, alongside action: LocalShortcutAction) -> Bool {
        ShortcutCoordinator.conflictingTitle(in: ShortcutCoordinator(app: self).activePreferences, for: .local(action),
                                             code: UInt32(keyCode), modifiers: UInt32(cmdKey)) != nil
    }
}
