import Contracts
import Foundation
import LocalStore
import Testing
import os
@testable import ToolService

private final class BlockingWriteAdapter: ToolAdapter, @unchecked Sendable {
    let definition: ToolDefinition
    let runs = OSAllocatedUnfairLock(initialState: 0)

    init(_ name: String, writeKind: WriteKind = .modify, rule: ConfirmationRule = .always, source: DataSourceID = .calendar) {
        definition = ToolDefinition(
            name: name,
            summary: name,
            source: source,
            effect: .write,
            writeKind: writeKind,
            confirmation: rule,
            externallyExposable: true,
            agentExposable: true
        )
    }

    func preview(_ arguments: JSONValue) async throws -> ConfirmationPreview {
        ConfirmationPreview(target: definition.name, changes: ["edit"])
    }

    func execute(_ arguments: JSONValue) async throws -> AdapterOutput {
        runs.withLock { $0 += 1 }
        return AdapterOutput(output: ["ok": true])
    }
}

@Suite("AlmaSysSecurity")
struct AlmaSysSecurityTests {
    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: "alma-sys-sec-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - 3. ToolService.authorize Timeout & SystemPermissions.pending Cleanup

    @Test func authorizeTimeoutCleansUpSystemPermissionsPendingAndReturnsTimeoutError() async throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let hungTask = await MainActor.run { () -> Task<PermissionState, Error> in
            let task = Task<PermissionState, Error> {
                try await Task.sleep(for: .seconds(60))
                return .authorized
            }
            SystemPermissions.registerPendingTask(task, for: .calendar)
            return task
        }
        defer { hungTask.cancel() }

        let service = ToolService(
            store: try LocalStore(inMemoryWithRoot: dir),
            policy: { PolicySnapshot(enabledSources: [.calendar]) },
            presenter: { _ in .approved },
            authorizeTimeout: .milliseconds(120),
            authorize: { _, _ in
                try await Task.sleep(for: .seconds(30))
            }
        )
        await service.register(BlockingWriteAdapter("cal_edit", writeKind: .modify, source: .calendar))

        let start = ContinuousClock.now
        let result = await service.submit(ActionRequest(
            tool: "cal_edit",
            arguments: [:],
            origin: .agent(sessionID: "s-timeout"),
            intent: .explicitRequest
        ))
        #expect(start.duration(to: .now) < .seconds(3))
        #expect(result.status == .failed)
        #expect(result.error?.code == .timeout)
        let stillPending = await MainActor.run { SystemPermissions.hasPendingRequest(.calendar) }
        #expect(!stillPending)
    }

    // MARK: - 4. Four-State ConfirmationDecision, Session Cache & Parallel Auto-Release

    @Test func confirmationDecisionCodableAndBackwardCompatibility() throws {
        let decisions: [ConfirmationDecision] = [
            .approved,
            .approvedForSession,
            .rejected,
            .rejectedWithReason("改到周五下午"),
        ]
        for decision in decisions {
            let encoded = try JSONEncoder().encode(decision)
            let decoded = try JSONDecoder().decode(ConfirmationDecision.self, from: encoded)
            #expect(decoded == decision)
        }
        #expect(try JSONDecoder().decode(ConfirmationDecision.self, from: Data(#""approved""#.utf8)) == .approved)
        #expect(try JSONDecoder().decode(ConfirmationDecision.self, from: Data(#""rejected""#.utf8)) == .rejected)
        #expect(ConfirmationDecision.approved.rawValue == "approved")
        #expect(ConfirmationDecision.rejected.rawValue == "rejected")
    }

    @Test func sessionApprovalCachesNonDeleteToolsReleasesParallelWaitersAndNeverCachesDelete() async throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let promptCount = OSAllocatedUnfairLock(initialState: 0)
        let (firstAskedStream, firstAsked) = AsyncStream<Void>.makeStream()
        let (secondAskedStream, secondAsked) = AsyncStream<Void>.makeStream()
        let (releaseFirstStream, releaseFirst) = AsyncStream<Void>.makeStream()

        let service = ToolService(
            store: try LocalStore(inMemoryWithRoot: dir),
            policy: { PolicySnapshot(enabledSources: [.calendar]) },
            presenter: { request in
                let index = promptCount.withLock { count -> Int in
                    count += 1
                    return count
                }
                if request.tool == "safe_modify" {
                    if index == 1 {
                        firstAsked.yield(())
                        for await _ in releaseFirstStream { break }
                        return .approvedForSession
                    } else if index == 2 {
                        secondAsked.yield(())
                        try? await Task.sleep(for: .seconds(10))
                        return .rejected
                    }
                    return .rejected
                }
                if request.tool == "danger_delete" {
                    return .approvedForSession
                }
                return .rejectedWithReason("请改为周五 15:00")
            }
        )

        let modify = BlockingWriteAdapter("safe_modify", writeKind: .modify, rule: .always)
        let delete = BlockingWriteAdapter("danger_delete", writeKind: .delete, rule: .always)
        let rejectable = BlockingWriteAdapter("reason_modify", writeKind: .modify, rule: .always)
        await service.register(modify)
        await service.register(delete)
        await service.register(rejectable)

        let sessionA = CallerOrigin.agent(sessionID: "session-A")
        let sessionB = CallerOrigin.agent(sessionID: "session-B")

        // Launch two concurrent calls for the same (sessionID, toolName).
        let call1 = Task {
            await service.submit(ActionRequest(tool: "safe_modify", arguments: ["n": 1], origin: sessionA, intent: .explicitRequest))
        }
        for await _ in firstAskedStream { break }
        let call2 = Task {
            await service.submit(ActionRequest(tool: "safe_modify", arguments: ["n": 2], origin: sessionA, intent: .explicitRequest))
        }
        for await _ in secondAskedStream { break }

        // Approving call1 for the session must immediately release pending call2 as well.
        releaseFirst.yield(())
        releaseFirst.finish()
        let r1 = await call1.value
        let r2 = await call2.value
        #expect(r1.status == .completed)
        #expect(r2.status == .completed)
        #expect(await service.hasSessionApproval(sessionID: "session-A", toolName: "safe_modify"))

        // Third call in same session skips presenter completely.
        let countBeforeThird = promptCount.withLock { $0 }
        let r3 = await service.submit(ActionRequest(tool: "safe_modify", arguments: ["n": 3], origin: sessionA, intent: .explicitRequest))
        #expect(r3.status == .completed)
        #expect(promptCount.withLock { $0 } == countBeforeThird)

        // Different session does NOT inherit session-A approval.
        let rOther = await service.submit(ActionRequest(tool: "safe_modify", arguments: ["n": 4], origin: sessionB, intent: .explicitRequest))
        #expect(rOther.status == .rejected)

        // Delete tools MUST NEVER be cached even if presenter returns .approvedForSession.
        let del1 = await service.submit(ActionRequest(tool: "danger_delete", arguments: ["id": "1"], origin: sessionA, intent: .explicitRequest))
        #expect(del1.status == .completed)
        #expect(!(await service.hasSessionApproval(sessionID: "session-A", toolName: "danger_delete")))
        let beforeSecondDel = promptCount.withLock { $0 }
        let del2 = await service.submit(ActionRequest(tool: "danger_delete", arguments: ["id": "2"], origin: sessionA, intent: .explicitRequest))
        #expect(del2.status == .completed)
        #expect(promptCount.withLock { $0 } == beforeSecondDel + 1)

        // .rejectedWithReason propagates user's redirection reason in ToolError.message.
        let rejected = await service.submit(ActionRequest(tool: "reason_modify", arguments: [:], origin: sessionA, intent: .explicitRequest))
        #expect(rejected.status == .rejected)
        #expect(rejected.error?.code == .userRejected)
        #expect(rejected.error?.message.contains("请改为周五 15:00") == true)
    }

    // MARK: - 5. ForbiddenAutomationTargets & HapticFeedback

    @Test func forbiddenAutomationTargetsBlocks30PlusHighRiskBundlesCaseInsensitively() {
        #expect(ForbiddenAutomationTargets.bundleIdentifiers.count >= 30)
        let mustBlock = [
            "com.apple.systempreferences",
            "COM.APPLE.SYSTEMSETTINGS",
            "com.apple.tccd",
            "com.apple.tcc.AuthorizationPromptService",
            "com.apple.SecurityAgent",
            "com.apple.Passwords",
            "com.apple.keychainaccess",
            "com.1password.1password",
            "com.bitwarden.desktop",
            "org.keepassxc.keepassxc",
            "com.dashlane.Dashlane",
            "in.sinew.Enpass-Desktop",
            "com.apple.WindowServer",
            "com.apple.dock",
        ]
        for bundle in mustBlock {
            #expect(ForbiddenAutomationTargets.isForbidden(bundleIdentifier: bundle), "Must block \(bundle)")
            #expect(throws: ToolError.self) {
                try ForbiddenAutomationTargets.validate(bundleIdentifier: bundle)
            }
        }
        let allowed = ["com.apple.Safari", "com.apple.finder", "com.apple.TextEdit", "com.example.MySettingsViewer", nil]
        for bundle in allowed {
            #expect(!ForbiddenAutomationTargets.isForbidden(bundleIdentifier: bundle))
        }
    }

    @Test func hapticFeedbackSequenceParsingClampsDelaysAndSteps() {
        let steps = HapticFeedback.parseSequence("weak, 30, strong, 9999, medium, -20, alignment")
        #expect(steps == [
            .pulse(.weak),
            .delayMilliseconds(30),
            .pulse(.strong),
            .delayMilliseconds(HapticFeedback.maxStepDelayMilliseconds),
            .pulse(.medium),
            .pulse(.alignment),
        ])

        let huge = Array(repeating: "weak", count: 64).joined(separator: ",")
        #expect(HapticFeedback.parseSequence(huge).count == HapticFeedback.maxSequenceSteps)

        let previous = HapticFeedback.isEnabled
        HapticFeedback.isEnabled = false
        defer { HapticFeedback.isEnabled = previous }
        HapticFeedback.perform(.weak)
        HapticFeedback.performSequence("weak,20,strong")
    }
}
