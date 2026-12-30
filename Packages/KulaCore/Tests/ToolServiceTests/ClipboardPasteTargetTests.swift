import AppKit
import Testing
@testable import ToolService

@Suite(.serialized) @MainActor
struct ClipboardPasteTargetTests {
    @Test func weChatTextSelectionDoesNotProveThereIsNoEditor() {
        // Observed in WeChat: AXButton, AXSelectedText not settable, readable AXSelectedTextRange.
        #expect(ClipboardPasteTarget.classify(role: kAXButtonRole, enabled: true,
            selectedTextSettable: false, hasSelectionRange: true) == .unknown)
    }

    @Test func missingAccessibilityIsUnknownRatherThanNoFocus() {
        #expect(ClipboardPasteTarget.classify(role: nil, enabled: nil,
            selectedTextSettable: false, hasSelectionRange: false) == .unknown)
    }

    @Test func ordinaryButtonsAndDisabledEditorsDoNotBecomePasteTargets() {
        #expect(ClipboardPasteTarget.classify(role: kAXButtonRole, enabled: true,
            selectedTextSettable: false, hasSelectionRange: false) == .nonInput)
        #expect(ClipboardPasteTarget.classify(role: kAXTextAreaRole, enabled: false,
            selectedTextSettable: true, hasSelectionRange: true) == .nonInput)
    }

    @Test func nativeAndChromiumTextInputsRemainRecognized() {
        for role in [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole, "AXSearchField"] {
            #expect(ClipboardPasteTarget.classify(role: role, enabled: true,
                selectedTextSettable: false, hasSelectionRange: false) == .input)
        }
        #expect(ClipboardPasteTarget.classify(role: "AXGroup", enabled: true,
            selectedTextSettable: false, hasSelectionRange: false, hasEditableAncestor: true) == .input)
    }

    @Test func webCanvasTerminalAndFinderContainersRemainPasteableWithoutSelectionRange() {
        for role in ["AXWebArea", "AXGroup", kAXWindowRole, "AXOutline", "AXList", "AXBrowser", "AXCanvas", "AXLayoutArea"] {
            #expect(ClipboardPasteTarget.classify(role: role, enabled: true,
                selectedTextSettable: false, hasSelectionRange: false) == .unknown)
        }
    }

    @Test @MainActor func pasteTargetStaysActionableSoPrepareCanPromptAccessibility() throws {
        let liveApp = try #require(NSWorkspace.shared.runningApplications.first { !$0.isTerminated && $0.processIdentifier > 0 })
        let unknownTarget = ClipboardPasteTarget(application: liveApp, focusState: .unknown)
        let inputTarget = ClipboardPasteTarget(application: liveApp, focusState: .input)
        let nonInputTarget = ClipboardPasteTarget(application: liveApp, focusState: .nonInput)
        #expect(unknownTarget.canPaste)
        #expect(inputTarget.canPaste)
        #expect(!nonInputTarget.canPaste)
        #expect(!ClipboardPasteTarget.unavailable.canPaste)
    }

    @Test func destinationUsesCapturedApplicationOnlyForPasteableTargets() throws {
        let app = try #require(NSWorkspace.shared.runningApplications.first {
            !$0.isTerminated && $0.activationPolicy == .regular && $0.localizedName?.isEmpty == false
        })
        for state in [ClipboardPasteTarget.FocusState.input, .unknown] {
            let target = ClipboardPasteTarget(application: app, focusState: state)
            let destination = try #require(target.destination)
            #expect(destination.name == app.localizedName)
            #expect(target.destinationName == app.localizedName)
            #expect((destination.icon != nil) == (app.icon != nil))
        }
        #expect(ClipboardPasteTarget(application: app, focusState: .nonInput).destination == nil)
        #expect(ClipboardPasteTarget.unavailable.destination == nil)
    }
}
