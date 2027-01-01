import AppKit
@testable import ToolService

extension VisualToolsStress {
    static func colorChecks() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("sentinel", forType: .string)
        let initial = board.changeCount
        var copied = 0
        for _ in 0..<100 {
            for (sample, allow) in [(nil as NSColor?, true), (.red, false),
                                    (NSColor(patternImage: NSImage(size: NSSize(width: 2, height: 2))), true)] {
                let ok = ToolService.finishSampling(sample, format: .hex, to: board,
                    shouldCopy: { allow }, onCopy: { _ in copied += 1 })
                guard ok != true, copied == 0, board.changeCount == initial else { throw StressFailure("Sample cancellation") }
            }
        }
        for format in ScreenColorFormat.allCases {
            guard ToolService.finishSampling(.blue, format: format, to: board,
                shouldCopy: { true }, onCopy: { _ in copied += 1 }) == true else { throw StressFailure("Sample \(format)") }
        }
        guard copied == ScreenColorFormat.allCases.count else { throw StressFailure("Color callback count") }
        log("300 cancelled, disabled or invalid samples, \(copied) valid private copies")
    }
}
