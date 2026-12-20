import CoreServices
import Dispatch
import Foundation
import os

// MARK: - FSEvents Stream Ownership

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

// MARK: - Workspace Watcher

/// Off-`@MainActor` actor managing one debounced `FSEvents` stream and coalesced read-only
/// background Git status/diff refreshes per workspace.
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

    // MARK: Lifecycle & Registration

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

            Task { [weak self] in
                await self?.refreshWorkspace(id: workspaceID, forcePublish: true)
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

    // MARK: Snapshot Refresh & Probing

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

    /// Computes a complete `WorkspaceGitSnapshot` off `@MainActor` for `rootURL`.
    /// Transient subprocess failures are reported as `.nonGit` here; use `probeGitSnapshot` to
    /// distinguish a genuine non-Git folder from a failed / timed-out probe.
    @concurrent
    static func computeGitSnapshot(for rootURL: URL) async -> WorkspaceGitSnapshot {
        await probeGitSnapshot(for: rootURL) ?? .nonGit
    }

    /// Returns `nil` when the probe failed transiently (spawn failure such as `EMFILE`, or a
    /// timeout) so callers never mistake a Git repository for a non-Git folder.
    @concurrent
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

    // MARK: Stream Event Handling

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
}
