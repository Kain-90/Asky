import Testing
import Foundation
import Contracts
@testable import Adapters

@Suite struct AdapterPolicyTests {
    @Test func appleScriptLiteralEscapesInjection() {
        #expect(AppleScript.literal(#"a"b\c"#) == #""a\"b\\c""#)
        let hostile = #"" & (do shell script "rm -rf ~") & ""#
        let lit = AppleScript.literal(hostile)
        // Every quote inside must be escaped, so the literal cannot be terminated early.
        let inner = lit.dropFirst().dropLast()
        var prev: Character = " "
        for ch in inner { if ch == "\"" { #expect(prev == "\\") }; prev = ch }
    }

    @Test func parsesRecordsAndDropsMalformed() {
        let s = "1\u{1F}2\u{1F}t\u{1F}u\u{1E}bad\u{1E}3\u{1F}4\u{1F}\u{1F}x"
        let r = AppleScript.parseRecords(s, fields: 4)
        #expect(r == [["1", "2", "t", "u"], ["3", "4", "", "x"]])
        #expect(AppleScript.mapError(code: -1743, message: "").code == .permissionDenied)
    }

    @Test func registryFollowsExposurePolicy() {
        let tools = NativeTools().adapters().map(\.definition)
        #expect(Set(tools.map(\.name)).count == tools.count)
        for t in tools {
            if t.effect == .write { #expect(t.writeKind != nil && t.confirmation != .never, "\(t.name)") }
            if t.name == "calendar_update_event" {
                #expect(t.confirmation == .explicitDirectOtherwiseConfirm)
            } else if t.writeKind == .modify || t.writeKind == .delete || t.writeKind == .handoff {
                #expect(t.confirmation == .always, "\(t.name)")
            }
            #expect(t.inputSchema["additionalProperties"] == false, "\(t.name)")
        }
        #expect(!tools.contains { $0.name.contains("send") })
    }
}
