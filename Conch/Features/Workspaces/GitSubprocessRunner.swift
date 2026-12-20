import Darwin
import Dispatch
import Foundation
import os

// MARK: - Git Subprocess Runner

/// Deadlock-free async runner for `/usr/bin/git` with `GIT_OPTIONAL_LOCKS=0` and a timeout guard.
nonisolated enum GitSubprocessRunner {
    struct Output: Sendable {
        let exitCode: Int32
        let stdout: String
        let stderr: String
        let timedOut: Bool
    }

    private static let maxStdoutBytes = 16 * 1024 * 1024
    private static let maxStderrBytes = 1 * 1024 * 1024
    private static let pipeChunkSize = 64 * 1024

    private static let scrubbedGitEnvironmentKeys: [String] = [
        "GIT_DIR",
        "GIT_WORK_TREE",
        "GIT_INDEX_FILE",
        "GIT_OBJECT_DIRECTORY",
        "GIT_ALTERNATE_OBJECT_DIRECTORIES",
        "GIT_CONFIG_PARAMETERS",
        "GIT_CONFIG_COUNT",
        "GIT_CONFIG_GLOBAL",
        "GIT_EXTERNAL_DIFF",
        "GIT_PAGER",
        "GIT_ASKPASS",
    ]

    private static let runnerQueue = DispatchQueue(
        label: "com.conch.workspace-watcher.git",
        qos: .utility,
        attributes: .concurrent
    )

    static func run(
        arguments: [String],
        in workspaceURL: URL,
        timeoutSeconds: TimeInterval = 5.0
    ) async -> Output {
        await withCheckedContinuation { continuation in
            runnerQueue.async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
                process.arguments =
                    [
                        "-C", workspaceURL.path,
                        "-c", "core.fsmonitor=false",
                        "-c", "core.pager=cat",
                        "-c", "diff.external=",
                    ] + arguments

                var environment = ProcessInfo.processInfo.environment
                for key in scrubbedGitEnvironmentKeys {
                    environment.removeValue(forKey: key)
                }
                environment["GIT_OPTIONAL_LOCKS"] = "0"
                environment["GIT_TERMINAL_PROMPT"] = "0"
                environment["LC_ALL"] = "C"
                process.environment = environment

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                let stdoutBuffer = OSAllocatedUnfairLock(initialState: Data())
                let stderrBuffer = OSAllocatedUnfairLock(initialState: Data())
                let resumedLock = OSAllocatedUnfairLock(initialState: false)
                let readGroup = DispatchGroup()
                let timeoutTaskLock = OSAllocatedUnfairLock<(task: Task<Void, Never>?, terminated: Bool)>(
                    initialState: (nil, false)
                )

                let finish: @Sendable (Int32, Bool) -> Void = { exitCode, timedOut in
                    let shouldResume = resumedLock.withLock { alreadyResumed -> Bool in
                        if alreadyResumed { return false }
                        alreadyResumed = true
                        return true
                    }
                    guard shouldResume else { return }

                    let stdoutData = stdoutBuffer.withLock { $0 }
                    let stderrData = stderrBuffer.withLock { $0 }
                    continuation.resume(
                        returning: Output(
                            exitCode: exitCode,
                            stdout: String(decoding: stdoutData, as: UTF8.self),
                            stderr: String(decoding: stderrData, as: UTF8.self),
                            timedOut: timedOut
                        )
                    )
                }

                process.terminationHandler = { terminated in
                    timeoutTaskLock.withLock { state in
                        state.terminated = true
                        state.task?.cancel()
                        state.task = nil
                    }
                    let status = terminated.terminationStatus
                    // Resume only after BOTH pipes have reached EOF so stdout is never dropped.
                    readGroup.notify(queue: runnerQueue) {
                        finish(status, false)
                    }
                }

                // Enter before starting the process so terminationHandler can never observe a 0 count.
                readGroup.enter()
                readGroup.enter()

                do {
                    try process.run()
                } catch {
                    readGroup.leave()
                    readGroup.leave()
                    try? stdoutPipe.fileHandleForWriting.close()
                    try? stderrPipe.fileHandleForWriting.close()
                    try? stdoutPipe.fileHandleForReading.close()
                    try? stderrPipe.fileHandleForReading.close()
                    finish(-1, false)
                    return
                }

                // Close the parent's copies of the write ends so readers observe EOF on exit.
                try? stdoutPipe.fileHandleForWriting.close()
                try? stderrPipe.fileHandleForWriting.close()

                let stdoutHandle = stdoutPipe.fileHandleForReading
                let stderrHandle = stderrPipe.fileHandleForReading

                runnerQueue.async {
                    let data = readBounded(from: stdoutHandle, maxBytes: maxStdoutBytes)
                    stdoutBuffer.withLock { $0 = data }
                    try? stdoutHandle.close()
                    readGroup.leave()
                }
                runnerQueue.async {
                    let data = readBounded(from: stderrHandle, maxBytes: maxStderrBytes)
                    stderrBuffer.withLock { $0 = data }
                    try? stderrHandle.close()
                    readGroup.leave()
                }

                let timeoutTask = Task.detached(priority: .utility) {
                    try? await Task.sleep(for: .seconds(timeoutSeconds))
                    guard !Task.isCancelled else { return }
                    let shouldTerminate = timeoutTaskLock.withLock { !$0.terminated }
                    guard shouldTerminate else { return }
                    finish(-1, true)
                    if process.isRunning {
                        process.terminate()
                    }
                    try? await Task.sleep(for: .milliseconds(250))
                    let shouldKill = timeoutTaskLock.withLock { !$0.terminated }
                    if shouldKill, process.isRunning {
                        let pid = process.processIdentifier
                        if pid > 0 {
                            _ = Darwin.kill(pid, SIGKILL)
                        }
                    }
                }
                timeoutTaskLock.withLock { state in
                    if state.terminated {
                        timeoutTask.cancel()
                    } else {
                        state.task = timeoutTask
                    }
                }
            }
        }
    }

    private static func readBounded(from handle: FileHandle, maxBytes: Int) -> Data {
        var result = Data()
        while let chunk = try? handle.read(upToCount: pipeChunkSize), !chunk.isEmpty {
            if result.count < maxBytes {
                let remaining = maxBytes - result.count
                if chunk.count <= remaining {
                    result.append(chunk)
                } else {
                    result.append(chunk.prefix(remaining))
                }
            }
        }
        return result
    }
}
