import Contracts
import DirectActions
import Foundation
import os

/// Errors thrown while running a system command; messages are localized through `CoreLocalization`.
public struct SystemCommandError: LocalizedError, Equatable, Sendable {
    public enum Code: String, Equatable, Sendable {
        case timedOut
        case failed
    }

    public let code: Code
    public let message: String

    public var errorDescription: String? { message }

    public init(_ code: Code, _ message: String) {
        self.code = code
        self.message = message
    }
}

/// Pure, shell-free process invocation specification.
public struct SystemCommandSpec: Equatable, Sendable {
    public let executablePath: String
    public let arguments: [String]
    public let timeout: TimeInterval

    public init(executablePath: String, arguments: [String], timeout: TimeInterval = 20) {
        self.executablePath = executablePath
        self.arguments = arguments
        self.timeout = timeout
    }
}

public struct SystemCommandOutput: Equatable, Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String

    public init(exitCode: Int32, stdout: String, stderr: String) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

/// Cancellation may race both launch and normal termination.
private final class CommandProcess: Sendable {
    enum Stop { case cancelled, timedOut }
    let process = Process()
    private let state = OSAllocatedUnfairLock(
        initialState: (launched: false, identity: Optional<PluginProcessTree.Entry>.none, stop: Optional<Stop>.none)
    )

    func stop(_ reason: Stop) {
        let target: (running: Bool, identity: PluginProcessTree.Entry?) = state.withLock {
            guard $0.stop == nil else { return (false, nil) }
            $0.stop = reason
            return ($0.launched, $0.identity)
        }
        if target.running { terminate(launched: target.identity) }
    }

    private func terminate(launched: PluginProcessTree.Entry?) {
        PluginProcessTree.terminate(process, launched: launched)
    }

    func run(_ spec: SystemCommandSpec) throws -> SystemCommandOutput {
        let output = try CommandPipe()
        let error = try CommandPipe()
        process.executableURL = URL(fileURLWithPath: spec.executablePath)
        process.arguments = spec.arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output.pipe
        process.standardError = error.pipe
        guard state.withLock({ $0.stop == nil }) else { throw CancellationError() }
        let identity = try PluginProcessTree.launch(process)
        let alreadyStopped = state.withLock {
            $0.launched = true
            $0.identity = identity
            return $0.stop != nil
        }
        if alreadyStopped { terminate(launched: identity) }
        let deadline = ContinuousClock.now + .seconds(min(spec.timeout, 60))
        while process.isRunning && state.withLock({ $0.stop == nil }) {
            if ContinuousClock.now >= deadline { stop(.timedOut); break }
            usleep(10_000)
        }
        PluginProcessTree.terminate(process, launched: identity, wait: true)
        let stdout = output.finish(), stderr = error.finish()
        switch state.withLock({ $0.stop }) {
        case .cancelled: throw CancellationError()
        case .timedOut: throw SystemCommandError(.timedOut, CoreLocalization.text("操作超时，请重试"))
        case nil: break
        }
        return SystemCommandOutput(exitCode: process.terminationStatus, stdout: stdout, stderr: stderr)
    }
}

public enum SystemCommandRunner {
    public static func execute(_ spec: SystemCommandSpec) async throws -> SystemCommandOutput {
        try Task.checkCancellation()
        let child = CommandProcess()
        return try await withTaskCancellationHandler {
            let result = try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    continuation.resume(with: Result { try child.run(spec) })
                }
            }
            try Task.checkCancellation()
            return result
        } onCancel: {
            child.stop(.cancelled)
        }
    }

    @discardableResult
    public static func run(_ spec: SystemCommandSpec, acceptedExitCodes: Set<Int32> = [0]) async throws -> String {
        let output = try await execute(spec)
        guard acceptedExitCodes.contains(output.exitCode) else {
            let reason = output.stderr.isEmpty ? CoreLocalization.text("macOS 拒绝了此操作") : output.stderr
            throw SystemCommandError(.failed, reason)
        }
        return output.stdout
    }
}
