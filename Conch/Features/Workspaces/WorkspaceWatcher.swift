import CoreServices
import Darwin
import Dispatch
import Foundation
import os

nonisolated enum WorkspaceGitError: Error, Equatable, Sendable {
    case unknownWorkspace(UUID)
    case invalidPath(String)
    case commandFailed(exitCode: Int32, stderr: String)
    case timedOut
}

/// Pure path filtering and path-traversal boundary checks for `WorkspaceWatcher`.
nonisolated enum WorkspaceWatcherFilter {
    private static let ignoredDirectories: Set<String> = [
        "node_modules",
        "DerivedData",
        "target",
        "dist",
        ".build",
        ".next",
        ".turbo",
        ".nuxt",
        ".svelte-kit",
        "__pycache__",
        ".venv",
        "Library",
        ".Trash",
        ".cache",
        ".local",
        "Applications",
        "Movies",
        "Music",
        "Pictures",
    ]

    private static let allowedGitTopLevelFiles: Set<String> = [
        "HEAD",
        "index",
        "MERGE_HEAD",
        "REBASE_HEAD",
    ]

    /// Returns `true` if an `FSEvents` path inside `workspaceRoot` should trigger a Git refresh.
    static func shouldTriggerRefresh(eventPath: String, workspaceRoot: String) -> Bool {
        let normalizedRoot = trimTrailingSlashes(workspaceRoot)
        let normalizedEvent = trimTrailingSlashes(eventPath)
        guard !normalizedRoot.isEmpty, !normalizedEvent.isEmpty else { return false }

        if normalizedEvent == normalizedRoot {
            return true
        }

        let prefix = normalizedRoot == "/" ? "/" : normalizedRoot + "/"
        guard normalizedEvent.hasPrefix(prefix) else {
            return false
        }

        let relative = String(normalizedEvent.dropFirst(prefix.count))
        let components = relative.split(separator: "/").map(String.init)
        guard let lastComponent = components.last else { return true }

        if lastComponent == ".DS_Store" || lastComponent.hasSuffix(".lock") {
            return false
        }

        for component in components where ignoredDirectories.contains(component) {
            return false
        }

        if components.first == ".git" {
            guard components.count >= 2 else { return false }
            let second = components[1]
            if allowedGitTopLevelFiles.contains(second) {
                return components.count == 2
            }
            if second == "refs" {
                return components.count >= 3 && components[2] == "heads"
            }
            return false
        }

        return true
    }

    /// Validates that `relativePath` is strictly inside `workspaceRoot` (rejecting absolute paths,
    /// NUL bytes, `..` traversal, and symlink escapes) and returns its resolved file URL.
    static func resolvedFileURL(relativePath: String, in workspaceRoot: URL) throws -> URL {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
            !trimmed.hasPrefix("/"),
            !trimmed.contains("\0")
        else {
            throw WorkspaceGitError.invalidPath(relativePath)
        }

        let normalizedRelative = trimmed.replacingOccurrences(of: "\\", with: "/")
        let components = normalizedRelative.split(separator: "/", omittingEmptySubsequences: false)
        guard !components.contains(where: { $0 == ".." }) else {
            throw WorkspaceGitError.invalidPath(relativePath)
        }

        let standardizedRoot = workspaceRoot.standardizedFileURL
        let rootPrefix = standardizedRoot.path == "/" ? "/" : standardizedRoot.path + "/"
        let candidate = standardizedRoot.appendingPathComponent(normalizedRelative).standardizedFileURL

        guard candidate.path.hasPrefix(rootPrefix) else {
            throw WorkspaceGitError.invalidPath(relativePath)
        }

        // Verify symlink resolution (including dangling symlinks) does not escape the workspace root.
        let canonicalRoot = standardizedRoot.resolvingSymlinksInPath().standardizedFileURL
        let canonicalPrefix = canonicalRoot.path == "/" ? "/" : canonicalRoot.path + "/"
        let canonicalCandidate = try resolveCanonicalCandidate(
            candidate,
            relativePath: relativePath
        )
        guard canonicalCandidate.path.hasPrefix(canonicalPrefix) else {
            throw WorkspaceGitError.invalidPath(relativePath)
        }

        return canonicalCandidate
    }

    private static func resolveCanonicalCandidate(
        _ candidate: URL,
        relativePath: String
    ) throws -> URL {
        let fm = FileManager.default
        var current = candidate
        var hops = 0
        let maxSymlinkHops = 16

        while true {
            var st = stat()
            let isSymlink = lstat(current.path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFLNK
            if !isSymlink {
                break
            }
            hops += 1
            guard hops <= maxSymlinkHops else {
                throw WorkspaceGitError.invalidPath(relativePath)
            }
            if fm.fileExists(atPath: current.path) {
                return current.resolvingSymlinksInPath().standardizedFileURL
            }
            guard let destination = try? fm.destinationOfSymbolicLink(atPath: current.path) else {
                throw WorkspaceGitError.invalidPath(relativePath)
            }
            if destination.hasPrefix("/") {
                current = URL(fileURLWithPath: destination).standardizedFileURL
            } else {
                let parent = current.deletingLastPathComponent().resolvingSymlinksInPath()
                    .standardizedFileURL
                current = parent.appendingPathComponent(destination).standardizedFileURL
            }
        }

        if fm.fileExists(atPath: current.path) {
            return current.resolvingSymlinksInPath().standardizedFileURL
        }
        let parent = current.deletingLastPathComponent().resolvingSymlinksInPath()
            .standardizedFileURL
        return parent.appendingPathComponent(current.lastPathComponent).standardizedFileURL
    }

    private static func trimTrailingSlashes(_ path: String) -> String {
        guard path.count > 1 else { return path }
        var result = path
        while result.count > 1, result.hasSuffix("/") {
            result.removeLast()
        }
        return result
    }
}

/// Pure parsers for Git branch, NUL-delimited porcelain status, and NUL-delimited numstat output.
nonisolated enum GitOutputParser {
    struct PorcelainEntry: Equatable, Sendable {
        let path: String
        let status: WorkspaceGitFile.Status
    }

    struct NumstatEntry: Equatable, Sendable {
        let added: Int
        let removed: Int
        let isBinary: Bool
    }

    static func parseBranch(abbrevRefOutput: String, shortHashOutput: String?) -> String? {
        let trimmed = abbrevRefOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed == "HEAD" {
            if let shortHash = shortHashOutput?.trimmingCharacters(in: .whitespacesAndNewlines),
                !shortHash.isEmpty
            {
                return "detached@\(shortHash)"
            }
            return "HEAD"
        }
        return trimmed
    }

    /// Parses `git status --porcelain=v1 -z --untracked-files=normal` output, extracting unstaged
    /// working-tree changes (`Y` column) and untracked entries (`??`).
    static func parsePorcelainStatus(_ output: String) -> [PorcelainEntry] {
        guard !output.isEmpty else { return [] }
        let fields = output.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
        var entries: [PorcelainEntry] = []

        var index = 0
        while index < fields.count {
            let record = fields[index]
            index += 1
            guard record.count >= 4 else { continue }

            let xIndex = record.startIndex
            let yIndex = record.index(after: xIndex)
            let spaceIndex = record.index(after: yIndex)
            guard record[spaceIndex] == " " else { continue }

            let x = record[xIndex]
            let y = record[yIndex]
            let pathStart = record.index(after: spaceIndex)
            let rawPath = String(record[pathStart...])

            // Rename/copy in the index emits a second NUL-delimited field for the original path.
            if x == "R" || x == "C" {
                index += 1
            }

            let normalizedPath = normalizeRelativePath(rawPath)
            guard !normalizedPath.isEmpty else { continue }

            if x == "?" && y == "?" {
                entries.append(PorcelainEntry(path: normalizedPath, status: .untracked))
                continue
            }

            guard y != " " && y != "!" && y != "?" else { continue }

            let status: WorkspaceGitFile.Status = switch y {
            case "M", "T", "U":
                .modified
            case "D":
                .deleted
            case "A":
                .added
            case "R", "C":
                .renamed
            default:
                .modified
            }
            entries.append(PorcelainEntry(path: normalizedPath, status: status))
        }

        return entries
    }

    /// Parses `git diff --numstat -z` output for tracked unstaged working-tree line deltas.
    static func parseNumstat(_ output: String) -> [String: NumstatEntry] {
        guard !output.isEmpty else { return [:] }
        let fields = output.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
        var result: [String: NumstatEntry] = [:]

        var index = 0
        while index < fields.count {
            let record = fields[index]
            index += 1
            guard !record.isEmpty else { continue }

            let tabs = record.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard tabs.count == 3 else { continue }

            let addedToken = String(tabs[0])
            let removedToken = String(tabs[1])
            let pathToken = String(tabs[2])

            let resolvedPath: String
            if pathToken.isEmpty {
                // Rename format in `git diff --numstat -z`: `<add>\t<del>\t\0<old>\0<new>\0`.
                guard index + 1 < fields.count else { break }
                let newPath = fields[index + 1]
                index += 2
                resolvedPath = normalizeRelativePath(newPath)
            } else {
                resolvedPath = normalizeRelativePath(pathToken)
            }

            guard !resolvedPath.isEmpty else { continue }

            if addedToken == "-" || removedToken == "-" {
                result[resolvedPath] = NumstatEntry(added: 0, removed: 0, isBinary: true)
            } else {
                let added = Int(addedToken) ?? 0
                let removed = Int(removedToken) ?? 0
                result[resolvedPath] = NumstatEntry(added: added, removed: removed, isBinary: false)
            }
        }

        return result
    }

    static func buildSnapshot(
        branch: String?,
        porcelainEntries: [PorcelainEntry],
        numstat: [String: NumstatEntry],
        untrackedLineCounts: [String: (lines: Int, isBinary: Bool)]
    ) -> WorkspaceGitSnapshot {
        var filesByPath: [String: WorkspaceGitFile] = [:]
        filesByPath.reserveCapacity(porcelainEntries.count)

        for entry in porcelainEntries {
            let file: WorkspaceGitFile
            if entry.status == .untracked {
                let info = untrackedLineCounts[entry.path]
                file = WorkspaceGitFile(
                    path: entry.path,
                    status: .untracked,
                    linesAdded: info?.lines ?? 0,
                    linesRemoved: 0,
                    isBinary: info?.isBinary ?? false
                )
            } else {
                let stat = numstat[entry.path]
                file = WorkspaceGitFile(
                    path: entry.path,
                    status: entry.status,
                    linesAdded: stat?.added ?? 0,
                    linesRemoved: stat?.removed ?? 0,
                    isBinary: stat?.isBinary ?? false
                )
            }
            filesByPath[entry.path] = file
        }

        let sortedFiles = filesByPath.values.sorted { $0.path < $1.path }
        let totalAdded = sortedFiles.reduce(0) { $0 + $1.linesAdded }
        let totalRemoved = sortedFiles.reduce(0) { $0 + $1.linesRemoved }

        return WorkspaceGitSnapshot(
            branch: branch,
            linesAdded: totalAdded,
            linesRemoved: totalRemoved,
            unstagedFiles: sortedFiles
        )
    }

    private static func normalizeRelativePath(_ raw: String) -> String {
        var path = raw.replacingOccurrences(of: "\\", with: "/")
        while path.hasPrefix("./") {
            path.removeFirst(2)
        }
        return path
    }
}

/// Pure Swift line counter for untracked files (capped at 512 KB, skips binaries via NUL check).
nonisolated enum UntrackedFileLineCounter {
    static let maxTextFileBytes: Int = 512 * 1024
    static let binaryCheckPrefixBytes: Int = 4096

    static func countLines(at fileURL: URL) -> (lines: Int, isBinary: Bool) {
        guard
            let values = try? fileURL.resourceValues(
                forKeys: [.isRegularFileKey, .isDirectoryKey, .fileSizeKey]
            ),
            values.isRegularFile == true,
            values.isDirectory != true,
            let fileSize = values.fileSize,
            fileSize > 0
        else {
            return (0, false)
        }

        if fileSize > maxTextFileBytes {
            if let handle = try? FileHandle(forReadingFrom: fileURL) {
                defer { try? handle.close() }
                if let prefix = try? handle.read(upToCount: binaryCheckPrefixBytes),
                    prefix.contains(0)
                {
                    return (0, true)
                }
            }
            return (0, false)
        }

        guard let data = try? Data(contentsOf: fileURL, options: [.mappedIfSafe]), !data.isEmpty
        else {
            return (0, false)
        }

        let inspectCount = min(data.count, binaryCheckPrefixBytes)
        if data.prefix(inspectCount).contains(0) {
            return (0, true)
        }

        var lineCount = 0
        for byte in data where byte == 0x0A {
            lineCount += 1
        }
        if data.last != 0x0A {
            lineCount += 1
        }
        return (lineCount, false)
    }
}

/// Deadlock-free async runner for `/usr/bin/git` with `GIT_OPTIONAL_LOCKS=0` and a timeout guard.
private nonisolated enum GitSubprocessRunner {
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

/// Immutable callback context retained by `FSEventStream` for its lifetime.
private nonisolated final class FSEventContextBox: Sendable {
    let workspaceID: UUID
    let canonicalRootPath: String
    let onRelevantEvent: @Sendable (UUID) -> Void

    init(
        workspaceID: UUID,
        canonicalRootPath: String,
        onRelevantEvent: @escaping @Sendable (UUID) -> Void
    ) {
        self.workspaceID = workspaceID
        self.canonicalRootPath = canonicalRootPath
        self.onRelevantEvent = onRelevantEvent
    }
}

/// Owns one `CoreServices` `FSEventStreamRef` for a watched workspace directory.
///
/// Synchronization invariant for `@unchecked Sendable`:
/// The underlying `FSEventStreamRef` pointer is guarded by `streamLock`, making `stop()`
/// idempotent and thread-safe across both `WorkspaceWatcher` actor isolation and synchronous
/// app-termination teardown (`stopAllSync()`). The C callback executes strictly on `eventQueue`
/// and only reads the immutable `Sendable` `FSEventContextBox`.
private nonisolated final class FSEventStreamHandle: @unchecked Sendable {
    private struct StreamBox: @unchecked Sendable {
        var ref: FSEventStreamRef?
    }

    private let streamLock = OSAllocatedUnfairLock<StreamBox>(initialState: StreamBox(ref: nil))

    init?(
        workspaceID: UUID,
        rootURL: URL,
        eventQueue: DispatchQueue,
        latency: CFTimeInterval = 0.15,
        onRelevantEvent: @escaping @Sendable (UUID) -> Void
    ) {
        let canonicalRoot = rootURL.resolvingSymlinksInPath().standardizedFileURL.path
        let box = FSEventContextBox(
            workspaceID: workspaceID,
            canonicalRootPath: canonicalRoot,
            onRelevantEvent: onRelevantEvent
        )

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(box).toOpaque(),
            retain: { pointer in
                guard let pointer else { return nil }
                _ = Unmanaged<FSEventContextBox>.fromOpaque(pointer).retain()
                return pointer
            },
            release: { pointer in
                guard let pointer else { return }
                Unmanaged<FSEventContextBox>.fromOpaque(pointer).release()
            },
            copyDescription: nil
        )

        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes
                | kFSEventStreamCreateFlagFileEvents
                | kFSEventStreamCreateFlagNoDefer
                | kFSEventStreamCreateFlagIgnoreSelf
        )

        let callback: FSEventStreamCallback = {
            _,
            clientCallBackInfo,
            numEvents,
            eventPaths,
            eventFlags,
            _ in
            guard let clientCallBackInfo else { return }
            let box = Unmanaged<FSEventContextBox>.fromOpaque(clientCallBackInfo)
                .takeUnretainedValue()

            let paths = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as? [String]
            let count = min(numEvents, paths?.count ?? 0)

            let rescanMask = FSEventStreamEventFlags(
                kFSEventStreamEventFlagMustScanSubDirs
                    | kFSEventStreamEventFlagRootChanged
                    | kFSEventStreamEventFlagUserDropped
                    | kFSEventStreamEventFlagKernelDropped
            )

            for index in 0..<count {
                if (eventFlags[index] & rescanMask) != 0 {
                    box.onRelevantEvent(box.workspaceID)
                    return
                }
                if let path = paths?[index],
                    WorkspaceWatcherFilter.shouldTriggerRefresh(
                        eventPath: path,
                        workspaceRoot: box.canonicalRootPath
                    )
                {
                    box.onRelevantEvent(box.workspaceID)
                    return
                }
            }
        }

        let pathsToWatch = [canonicalRoot] as CFArray
        guard
            let createdStream = FSEventStreamCreate(
                kCFAllocatorDefault,
                callback,
                &context,
                pathsToWatch,
                FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                latency,
                flags
            )
        else {
            return nil
        }

        FSEventStreamSetDispatchQueue(createdStream, eventQueue)
        if !FSEventStreamStart(createdStream) {
            FSEventStreamInvalidate(createdStream)
            FSEventStreamRelease(createdStream)
            return nil
        }

        let streamBox = StreamBox(ref: createdStream)
        streamLock.withLock { $0 = streamBox }
    }

    func stop() {
        let taken: StreamBox = streamLock.withLock { box in
            let current = box
            box = StreamBox(ref: nil)
            return current
        }
        guard let activeStream = taken.ref else { return }
        FSEventStreamStop(activeStream)
        FSEventStreamInvalidate(activeStream)
        FSEventStreamRelease(activeStream)
    }

    deinit {
        stop()
    }
}

/// Off-`@MainActor` actor managing one debounced `FSEvents` stream and coalesced background Git
/// refreshes per workspace, plus real `git add` / `git checkout` / Trash actions.
actor WorkspaceWatcher {
    private struct WatchedEntry {
        let id: UUID
        let rootURL: URL
        var streamHandle: FSEventStreamHandle?
        var debounceTask: Task<Void, Never>?
        var isRefreshing: Bool = false
        var needsFollowUpRefresh: Bool = false
        var pendingForcePublish: Bool = false
        var refreshWaiters: [CheckedContinuation<WorkspaceGitSnapshot, Never>] = []
        var lastSnapshot: WorkspaceGitSnapshot?
        var transientFailureCount: Int = 0
    }

    private struct ActiveStreamsState: Sendable {
        var isTerminating: Bool = false
        var handles: [UUID: FSEventStreamHandle] = [:]
    }

    private static let debounceMilliseconds: Int = 250
    private static let transientRetryDelayMilliseconds: Int = 1000
    private static let maxTransientRetries: Int = 3

    private let eventQueue = DispatchQueue(
        label: "com.conch.workspace-watcher.fsevents",
        qos: .utility
    )
    private let activeStreamsLock = OSAllocatedUnfairLock<ActiveStreamsState>(
        initialState: ActiveStreamsState()
    )
    private var entries: [UUID: WatchedEntry] = [:]
    private var onSnapshot: (@Sendable (UUID, WorkspaceGitSnapshot) -> Void)?

    init(onSnapshot: (@Sendable (UUID, WorkspaceGitSnapshot) -> Void)? = nil) {
        self.onSnapshot = onSnapshot
    }

    func setSnapshotHandler(_ handler: (@Sendable (UUID, WorkspaceGitSnapshot) -> Void)?) {
        onSnapshot = handler
    }

    /// Synchronizes watched workspaces: starts `FSEvents` + runs an initial Git scan for newly
    /// added workspaces, stops streams for removed workspaces, and leaves unchanged ones alone.
    func syncWorkspaces(_ workspaces: [(id: UUID, rootURL: URL)]) {
        let desiredIDs = Set(workspaces.map(\.id))

        for existingID in Array(entries.keys) where !desiredIDs.contains(existingID) {
            removeEntry(id: existingID)
        }

        for item in workspaces {
            let standardized = item.rootURL.standardizedFileURL
            if let existing = entries[item.id] {
                if existing.rootURL.standardizedFileURL == standardized {
                    continue
                }
                removeEntry(id: item.id)
            }

            let workspaceID = item.id
            entries[workspaceID] = WatchedEntry(
                id: workspaceID,
                rootURL: standardized,
                streamHandle: nil
            )

            Task {
                await self.refreshWorkspace(id: workspaceID, forcePublish: true)
            }
        }
    }

    func hasActiveStream(for id: UUID) -> Bool {
        activeStreamsLock.withLock { $0.handles[id] != nil }
    }

    /// Immediately stops and releases all `FSEvents` streams and pending debounce tasks.
    func stopAll() {
        for id in Array(entries.keys) {
            removeEntry(id: id)
        }
        let leftover = activeStreamsLock.withLock { state -> [FSEventStreamHandle] in
            let handles = Array(state.handles.values)
            state.handles.removeAll()
            return handles
        }
        for handle in leftover {
            handle.stop()
        }
    }

    /// Synchronously stops and invalidates all active `FSEventStream`s (safe to invoke directly
    /// from `applicationWillTerminate` without hopping onto the actor or spawning a detached Task).
    nonisolated func stopAllSync() {
        let handles = activeStreamsLock.withLock { state -> [FSEventStreamHandle] in
            state.isTerminating = true
            let active = Array(state.handles.values)
            state.handles.removeAll()
            return active
        }
        for handle in handles {
            handle.stop()
        }
    }

    /// Computes and publishes a fresh Git snapshot for a watched workspace (or an unwatched folder
    /// when `fallbackRootURL` is provided).
    @discardableResult
    func refreshWorkspace(
        id: UUID,
        fallbackRootURL: URL? = nil,
        forcePublish: Bool = false
    ) async -> WorkspaceGitSnapshot {
        if entries[id] == nil {
            guard let fallbackRootURL else { return .nonGit }
            let snapshot = await Self.computeGitSnapshot(for: fallbackRootURL.standardizedFileURL)
            onSnapshot?(id, snapshot)
            return snapshot
        }

        guard var entry = entries[id] else { return .nonGit }
        if entry.isRefreshing {
            entry.needsFollowUpRefresh = true
            if forcePublish {
                entry.pendingForcePublish = true
            }
            entries[id] = entry
            return await withCheckedContinuation { continuation in
                if var current = entries[id], current.isRefreshing {
                    current.refreshWaiters.append(continuation)
                    entries[id] = current
                } else {
                    continuation.resume(returning: entries[id]?.lastSnapshot ?? .nonGit)
                }
            }
        }

        entry.debounceTask?.cancel()
        entry.debounceTask = nil
        entry.isRefreshing = true
        entry.needsFollowUpRefresh = false
        entry.pendingForcePublish = false
        entries[id] = entry

        var latestSnapshot = entry.lastSnapshot ?? .nonGit
        var shouldForcePublish = forcePublish

        while true {
            guard let current = entries[id] else {
                return latestSnapshot
            }
            let probedRootURL = current.rootURL
            let probed = await Self.probeGitSnapshot(for: probedRootURL)
            guard var refreshed = entries[id], refreshed.rootURL == probedRootURL else {
                return probed ?? latestSnapshot
            }

            guard let snapshot = probed else {
                // Transient probe failure (e.g. EMFILE / timeout): keep the last known snapshot and
                // schedule a bounded retry instead of marking a Git repository as non-Git.
                let hadPendingFollowUp =
                    refreshed.needsFollowUpRefresh || refreshed.pendingForcePublish
                let waiters = refreshed.refreshWaiters
                refreshed.refreshWaiters.removeAll()
                refreshed.needsFollowUpRefresh = false
                refreshed.pendingForcePublish = false
                refreshed.isRefreshing = false
                refreshed.transientFailureCount += 1
                if (refreshed.lastSnapshot == nil || hadPendingFollowUp || shouldForcePublish),
                    refreshed.transientFailureCount <= Self.maxTransientRetries
                {
                    refreshed.debounceTask?.cancel()
                    refreshed.debounceTask = Task { [weak self] in
                        try? await Task.sleep(
                            for: .milliseconds(Self.transientRetryDelayMilliseconds))
                        guard !Task.isCancelled else { return }
                        await self?.refreshWorkspace(id: id, forcePublish: true)
                    }
                }
                entries[id] = refreshed
                for waiter in waiters {
                    waiter.resume(returning: latestSnapshot)
                }
                return latestSnapshot
            }

            refreshed.transientFailureCount = 0
            latestSnapshot = snapshot
            if snapshot.branch != nil {
                if refreshed.streamHandle == nil {
                    let workspaceID = refreshed.id
                    if let created = FSEventStreamHandle(
                        workspaceID: workspaceID,
                        rootURL: refreshed.rootURL,
                        eventQueue: eventQueue,
                        onRelevantEvent: { [weak self] changedID in
                            Task {
                                await self?.handleFSEvent(workspaceID: changedID)
                            }
                        }
                    ) {
                        let registered = activeStreamsLock.withLock { state -> Bool in
                            guard !state.isTerminating else { return false }
                            state.handles[workspaceID] = created
                            return true
                        }
                        if registered {
                            refreshed.streamHandle = created
                        } else {
                            created.stop()
                        }
                    }
                }
            } else if let stream = refreshed.streamHandle {
                unregisterAndStopStream(for: refreshed.id, handle: stream)
                refreshed.streamHandle = nil
            }
            if shouldForcePublish || refreshed.lastSnapshot != snapshot {
                refreshed.lastSnapshot = snapshot
                onSnapshot?(id, snapshot)
            }
            shouldForcePublish = false

            if refreshed.needsFollowUpRefresh {
                let pendingForce = refreshed.pendingForcePublish
                refreshed.needsFollowUpRefresh = false
                refreshed.pendingForcePublish = false
                entries[id] = refreshed
                shouldForcePublish = pendingForce
                continue
            }

            let waiters = refreshed.refreshWaiters
            refreshed.refreshWaiters.removeAll()
            refreshed.isRefreshing = false
            entries[id] = refreshed
            for waiter in waiters {
                waiter.resume(returning: latestSnapshot)
            }
            return latestSnapshot
        }
    }

    /// Stages a single repo-relative file via `git add -- <relativePath>` and refreshes status.
    @discardableResult
    func stageFile(
        relativePath: String,
        in workspaceID: UUID,
        fallbackRootURL: URL? = nil
    ) async throws -> WorkspaceGitSnapshot {
        try await stageFiles(
            relativePaths: [relativePath],
            in: workspaceID,
            fallbackRootURL: fallbackRootURL
        )
    }

    /// Stages one or more repo-relative files in a single `git add -- <paths...>` call and
    /// performs one coalesced status refresh.
    @discardableResult
    func stageFiles(
        relativePaths: [String],
        in workspaceID: UUID,
        fallbackRootURL: URL? = nil
    ) async throws -> WorkspaceGitSnapshot {
        let rootURL = try resolveWorkspaceRoot(for: workspaceID, fallbackRootURL: fallbackRootURL)

        var seen: Set<String> = []
        var uniquePaths: [String] = []
        uniquePaths.reserveCapacity(relativePaths.count)
        for path in relativePaths {
            _ = try WorkspaceWatcherFilter.resolvedFileURL(relativePath: path, in: rootURL)
            if seen.insert(path).inserted {
                uniquePaths.append(path)
            }
        }

        guard !uniquePaths.isEmpty else {
            return await refreshWorkspace(
                id: workspaceID,
                fallbackRootURL: fallbackRootURL,
                forcePublish: true
            )
        }

        let result = await GitSubprocessRunner.run(
            arguments: ["add", "--"] + uniquePaths,
            in: rootURL
        )
        if result.timedOut {
            throw WorkspaceGitError.timedOut
        }
        guard result.exitCode == 0 else {
            throw WorkspaceGitError.commandFailed(
                exitCode: result.exitCode,
                stderr: result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }

        return await refreshWorkspace(
            id: workspaceID,
            fallbackRootURL: fallbackRootURL,
            forcePublish: true
        )
    }

    /// Reverts a single repo-relative file: moves untracked files to Trash, or restores tracked
    /// files via `git checkout -- <relativePath>`, then refreshes status.
    @discardableResult
    func revertFile(
        relativePath: String,
        status: WorkspaceGitFile.Status,
        in workspaceID: UUID,
        fallbackRootURL: URL? = nil
    ) async throws -> WorkspaceGitSnapshot {
        let rootURL = try resolveWorkspaceRoot(for: workspaceID, fallbackRootURL: fallbackRootURL)
        let resolvedURL = try WorkspaceWatcherFilter.resolvedFileURL(
            relativePath: relativePath,
            in: rootURL
        )

        if status == .untracked {
            try FileManager.default.trashItem(at: resolvedURL, resultingItemURL: nil)
        } else {
            let result = await GitSubprocessRunner.run(
                arguments: ["checkout", "--", relativePath],
                in: rootURL
            )
            if result.timedOut {
                throw WorkspaceGitError.timedOut
            }
            guard result.exitCode == 0 else {
                throw WorkspaceGitError.commandFailed(
                    exitCode: result.exitCode,
                    stderr: result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                )
            }
        }

        return await refreshWorkspace(
            id: workspaceID,
            fallbackRootURL: fallbackRootURL,
            forcePublish: true
        )
    }

    /// Computes a complete `WorkspaceGitSnapshot` off `@MainActor` for `rootURL`.
    /// Transient subprocess failures are reported as `.nonGit` here; use `probeGitSnapshot` to
    /// distinguish a genuine non-Git folder from a failed / timed-out probe.
    static func computeGitSnapshot(for rootURL: URL) async -> WorkspaceGitSnapshot {
        await probeGitSnapshot(for: rootURL) ?? .nonGit
    }

    /// Returns `nil` when the probe failed transiently (spawn failure such as `EMFILE`, or a
    /// timeout) so callers never mistake a Git repository for a non-Git folder.
    static func probeGitSnapshot(for rootURL: URL) async -> WorkspaceGitSnapshot? {
        let workTreeCheck = await GitSubprocessRunner.run(
            arguments: ["rev-parse", "--is-inside-work-tree"],
            in: rootURL
        )
        if workTreeCheck.timedOut || workTreeCheck.exitCode == -1 {
            return nil
        }
        guard workTreeCheck.exitCode == 0,
            workTreeCheck.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "true"
        else {
            return .nonGit
        }

        let branchOutput = await GitSubprocessRunner.run(
            arguments: ["rev-parse", "--abbrev-ref", "HEAD"],
            in: rootURL
        )
        let rawBranch: String
        if branchOutput.exitCode == 0 {
            rawBranch = branchOutput.stdout
        } else {
            // Unborn branch (fresh `git init` with zero commits yet): fall back to symbolic-ref.
            let symbolic = await GitSubprocessRunner.run(
                arguments: ["symbolic-ref", "--short", "HEAD"],
                in: rootURL
            )
            if (branchOutput.timedOut || branchOutput.exitCode == -1)
                && (symbolic.timedOut || symbolic.exitCode == -1)
            {
                return nil
            }
            rawBranch = symbolic.exitCode == 0 ? symbolic.stdout : ""
        }

        var shortHash: String?
        if rawBranch.trimmingCharacters(in: .whitespacesAndNewlines) == "HEAD" {
            let hashOutput = await GitSubprocessRunner.run(
                arguments: ["rev-parse", "--short", "HEAD"],
                in: rootURL
            )
            if hashOutput.exitCode == 0 {
                shortHash = hashOutput.stdout
            }
        }

        let branch = GitOutputParser.parseBranch(
            abbrevRefOutput: rawBranch,
            shortHashOutput: shortHash
        )

        async let statusRun = GitSubprocessRunner.run(
            arguments: ["status", "--porcelain=v1", "-z", "--untracked-files=normal"],
            in: rootURL
        )
        async let numstatRun = GitSubprocessRunner.run(
            arguments: ["diff", "--no-ext-diff", "--no-textconv", "--numstat", "-z"],
            in: rootURL
        )

        let (statusOutput, numstatOutput) = await (statusRun, numstatRun)

        let porcelainEntries =
            statusOutput.exitCode == 0
            ? GitOutputParser.parsePorcelainStatus(statusOutput.stdout)
            : []
        let numstat =
            numstatOutput.exitCode == 0
            ? GitOutputParser.parseNumstat(numstatOutput.stdout)
            : [:]

        var untrackedLineCounts: [String: (lines: Int, isBinary: Bool)] = [:]
        for entry in porcelainEntries where entry.status == .untracked {
            if let fileURL = try? WorkspaceWatcherFilter.resolvedFileURL(
                relativePath: entry.path,
                in: rootURL
            ) {
                untrackedLineCounts[entry.path] = UntrackedFileLineCounter.countLines(at: fileURL)
            }
        }

        return GitOutputParser.buildSnapshot(
            branch: branch,
            porcelainEntries: porcelainEntries,
            numstat: numstat,
            untrackedLineCounts: untrackedLineCounts
        )
    }

    private func handleFSEvent(workspaceID: UUID) {
        guard var entry = entries[workspaceID] else { return }
        entry.debounceTask?.cancel()
        entry.debounceTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(Self.debounceMilliseconds))
            guard !Task.isCancelled else { return }
            await self?.refreshWorkspace(id: workspaceID)
        }
        entries[workspaceID] = entry
    }

    private func removeEntry(id: UUID) {
        guard let existing = entries.removeValue(forKey: id) else { return }
        existing.debounceTask?.cancel()
        if let stream = existing.streamHandle {
            unregisterAndStopStream(for: id, handle: stream)
        } else {
            _ = activeStreamsLock.withLock { $0.handles.removeValue(forKey: id) }
        }
        let fallback = existing.lastSnapshot ?? .nonGit
        for waiter in existing.refreshWaiters {
            waiter.resume(returning: fallback)
        }
    }

    private func unregisterAndStopStream(for id: UUID, handle: FSEventStreamHandle) {
        activeStreamsLock.withLock { state in
            if state.handles[id] === handle {
                state.handles.removeValue(forKey: id)
            }
        }
        handle.stop()
    }

    private func resolveWorkspaceRoot(for workspaceID: UUID, fallbackRootURL: URL?) throws -> URL {
        if let entry = entries[workspaceID] {
            return entry.rootURL
        }
        if let fallbackRootURL {
            return fallbackRootURL.standardizedFileURL
        }
        throw WorkspaceGitError.unknownWorkspace(workspaceID)
    }
}
