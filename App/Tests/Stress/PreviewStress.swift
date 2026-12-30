import AppKit
import SwiftUI
import ToolService

@MainActor
private func makeTable() -> ChatMarkdownTableData {
    let headers = (0..<14).map { "Column \($0)" }
    var rows = [[String]]()
    for row in 0..<100 {
        var cells = (0..<14).map { "\(row):\($0)" }
        cells[0] = "中文, \"\(row)\"\nsecond line"
        rows.append(cells)
    }
    return ChatMarkdownTableData(headers: headers, alignments: Array(repeating: .leading, count: 14), rows: rows)
}

extension StressRun {
    func tablePreview() async throws {
        let table = makeTable()
        try await sample("csv", count: full ? 60 : 10) { _ in
            let data = table.csvExportData
            let text = table.csvString
            guard data == CSVTableFormatter.utf8BOM + Data(text.utf8) else { throw StressFailure("CSV export") }
        }
        try await sample("expand", count: full ? 20 : 5, settle: true) { _ in try self.expand(table) }
    }

    func previewCycle() throws { try expand(makeTable()) }

    private func expand(_ table: ChatMarkdownTableData) throws {
        try autoreleasepool {
            let state = PreviewChromeState()
            state.configureTable(csvText: table.csvString, csvFileData: table.csvExportData)
            let window = panel(PreviewWindowChrome(title: state.title, chromeState: state, perform: { _ in }, close: {}) {
                PreviewExpandedTableView(headers: table.headers, alignments: table.alignments, rows: table.rows)
            })
            defer { _ = teardown(window) }
            try draw(window)
            var closed = false
            guard let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                    timestamp: 0, windowNumber: 0, context: nil, characters: "y", charactersIgnoringModifiers: "y",
                    isARepeat: false, keyCode: 16),
                  state.handleShortcut(key, preview: state.shortcut(.launcherPreview), firstResponder: nil,
                                       perform: { _ in }, close: { closed = true }), closed,
                  state.customSavePayload?.data == table.csvExportData else { throw StressFailure("Table preview") }
        }
    }
}
