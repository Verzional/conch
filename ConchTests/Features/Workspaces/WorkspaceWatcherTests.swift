import Foundation
import Testing
import os

@testable import Conch

struct WorkspaceWatcherTests {
    private func makeTempDirectory(prefix: String = "conch-watcher") throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @discardableResult
    private func runGit(_ arguments: [String], in directory: URL) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", directory.path] + arguments
        var env = ProcessInfo.processInfo.environment
        env["GIT_AUTHOR_NAME"] = "Conch Test"
        env["GIT_AUTHOR_EMAIL"] = "test@conch.local"
        env["GIT_COMMITTER_NAME"] = "Conch Test"
        env["GIT_COMMITTER_EMAIL"] = "test@conch.local"
        process.environment = env

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        try process.run()
        try? stdoutPipe.fileHandleForWriting.close()
        try? stderrPipe.fileHandleForWriting.close()

        let outBox = OSAllocatedUnfairLock(initialState: Data())
        let errBox = OSAllocatedUnfairLock(initialState: Data())
        let group = DispatchGroup()
        let outHandle = stdoutPipe.fileHandleForReading
        let errHandle = stderrPipe.fileHandleForReading

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let data = (try? outHandle.readToEnd()) ?? Data()
            outBox.withLock { $0 = data }
            try? outHandle.close()
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let data = (try? errHandle.readToEnd()) ?? Data()
            errBox.withLock { $0 = data }
            try? errHandle.close()
            group.leave()
        }

        process.waitUntilExit()
        group.wait()

        let outText = String(decoding: outBox.withLock { $0 }, as: UTF8.self)
        let errText = String(decoding: errBox.withLock { $0 }, as: UTF8.self)
        #expect(
            process.terminationStatus == 0,
            "git \(arguments.joined(separator: " ")) failed: \(errText)"
        )
        return outText
    }

    // MARK: - Filter Tests

    @Test func filterIgnoresBuildArtifactsLockfilesAndNoisyGitPathsWhileAllowingSourceAndRefs() {
        let root = "/tmp/my-repo"

        // Ignored build/dependency trees & metadata.
        #expect(
            !WorkspaceWatcherFilter.shouldTriggerRefresh(
                eventPath: "\(root)/node_modules/pkg/index.js", workspaceRoot: root))
        #expect(
            !WorkspaceWatcherFilter.shouldTriggerRefresh(
                eventPath: "\(root)/packages/web/node_modules/a.js", workspaceRoot: root))
        #expect(
            !WorkspaceWatcherFilter.shouldTriggerRefresh(
                eventPath: "\(root)/DerivedData/Conch/Build/a.o", workspaceRoot: root))
        #expect(
            !WorkspaceWatcherFilter.shouldTriggerRefresh(
                eventPath: "\(root)/target/debug/app", workspaceRoot: root))
        #expect(
            !WorkspaceWatcherFilter.shouldTriggerRefresh(eventPath: "\(root)/dist/bundle.js", workspaceRoot: root))
        #expect(
            !WorkspaceWatcherFilter.shouldTriggerRefresh(
                eventPath: "\(root)/.build/debug/main", workspaceRoot: root))
        #expect(
            !WorkspaceWatcherFilter.shouldTriggerRefresh(
                eventPath: "\(root)/.next/cache/chunk.js", workspaceRoot: root))
        #expect(
            !WorkspaceWatcherFilter.shouldTriggerRefresh(
                eventPath: "\(root)/.turbo/runs.json", workspaceRoot: root))
        #expect(
            !WorkspaceWatcherFilter.shouldTriggerRefresh(
                eventPath: "\(root)/.venv/lib/site.py", workspaceRoot: root))
        #expect(
            !WorkspaceWatcherFilter.shouldTriggerRefresh(
                eventPath: "\(root)/src/__pycache__/mod.pyc", workspaceRoot: root))
        #expect(!WorkspaceWatcherFilter.shouldTriggerRefresh(eventPath: "\(root)/.DS_Store", workspaceRoot: root))
        #expect(
            !WorkspaceWatcherFilter.shouldTriggerRefresh(eventPath: "\(root)/src/.DS_Store", workspaceRoot: root))

        // Ignored home-directory system/cache trees.
        #expect(
            !WorkspaceWatcherFilter.shouldTriggerRefresh(
                eventPath: "\(root)/Library/Application Support/Conch/conch.sqlite-wal", workspaceRoot: root))
        #expect(
            !WorkspaceWatcherFilter.shouldTriggerRefresh(
                eventPath: "\(root)/.Trash/deleted.txt", workspaceRoot: root))
        #expect(
            !WorkspaceWatcherFilter.shouldTriggerRefresh(eventPath: "\(root)/.cache/pip/http", workspaceRoot: root)
        )
        #expect(
            !WorkspaceWatcherFilter.shouldTriggerRefresh(
                eventPath: "\(root)/.local/share/state.db", workspaceRoot: root))
        #expect(
            !WorkspaceWatcherFilter.shouldTriggerRefresh(
                eventPath: "\(root)/Applications/Conch.app", workspaceRoot: root))
        #expect(
            !WorkspaceWatcherFilter.shouldTriggerRefresh(eventPath: "\(root)/Movies/clip.mov", workspaceRoot: root)
        )
        #expect(
            !WorkspaceWatcherFilter.shouldTriggerRefresh(eventPath: "\(root)/Music/track.mp3", workspaceRoot: root)
        )
        #expect(
            !WorkspaceWatcherFilter.shouldTriggerRefresh(
                eventPath: "\(root)/Pictures/shot.png", workspaceRoot: root))

        // Ignored .git internals and lockfiles.
        #expect(!WorkspaceWatcherFilter.shouldTriggerRefresh(eventPath: "\(root)/.git", workspaceRoot: root))
        #expect(
            !WorkspaceWatcherFilter.shouldTriggerRefresh(
                eventPath: "\(root)/.git/objects/ab/1234", workspaceRoot: root))
        #expect(
            !WorkspaceWatcherFilter.shouldTriggerRefresh(eventPath: "\(root)/.git/logs/HEAD", workspaceRoot: root))
        #expect(
            !WorkspaceWatcherFilter.shouldTriggerRefresh(
                eventPath: "\(root)/.git/hooks/pre-commit", workspaceRoot: root))
        #expect(
            !WorkspaceWatcherFilter.shouldTriggerRefresh(
                eventPath: "\(root)/.git/info/exclude", workspaceRoot: root))
        #expect(
            !WorkspaceWatcherFilter.shouldTriggerRefresh(eventPath: "\(root)/.git/index.lock", workspaceRoot: root)
        )
        #expect(
            !WorkspaceWatcherFilter.shouldTriggerRefresh(
                eventPath: "\(root)/.git/refs/heads/main.lock", workspaceRoot: root))

        // Paths outside workspace root are rejected.
        #expect(
            !WorkspaceWatcherFilter.shouldTriggerRefresh(
                eventPath: "/tmp/other-repo/file.swift", workspaceRoot: root))

        // Allowed source files and key .git state pointers.
        #expect(WorkspaceWatcherFilter.shouldTriggerRefresh(eventPath: root, workspaceRoot: root))
        #expect(
            WorkspaceWatcherFilter.shouldTriggerRefresh(
                eventPath: "\(root)/Sources/App.swift", workspaceRoot: root))
        #expect(WorkspaceWatcherFilter.shouldTriggerRefresh(eventPath: "\(root)/README.md", workspaceRoot: root))
        #expect(WorkspaceWatcherFilter.shouldTriggerRefresh(eventPath: "\(root)/.git/HEAD", workspaceRoot: root))
        #expect(WorkspaceWatcherFilter.shouldTriggerRefresh(eventPath: "\(root)/.git/index", workspaceRoot: root))
        #expect(
            WorkspaceWatcherFilter.shouldTriggerRefresh(eventPath: "\(root)/.git/MERGE_HEAD", workspaceRoot: root))
        #expect(
            WorkspaceWatcherFilter.shouldTriggerRefresh(eventPath: "\(root)/.git/REBASE_HEAD", workspaceRoot: root)
        )
        #expect(
            WorkspaceWatcherFilter.shouldTriggerRefresh(
                eventPath: "\(root)/.git/refs/heads/main", workspaceRoot: root))
        #expect(
            WorkspaceWatcherFilter.shouldTriggerRefresh(
                eventPath: "\(root)/.git/refs/heads/feat/watcher", workspaceRoot: root))
    }

    @Test func filterRejectsPathTraversalAndAbsolutePaths() throws {
        let root = try makeTempDirectory(prefix: "conch-path-guard")
        defer { try? FileManager.default.removeItem(at: root) }

        #expect(throws: WorkspaceGitError.self) {
            _ = try WorkspaceWatcherFilter.resolvedFileURL(relativePath: "../outside.txt", in: root)
        }
        #expect(throws: WorkspaceGitError.self) {
            _ = try WorkspaceWatcherFilter.resolvedFileURL(relativePath: "nested/../../outside.txt", in: root)
        }
        #expect(throws: WorkspaceGitError.self) {
            _ = try WorkspaceWatcherFilter.resolvedFileURL(relativePath: "/etc/passwd", in: root)
        }
        #expect(throws: WorkspaceGitError.self) {
            _ = try WorkspaceWatcherFilter.resolvedFileURL(relativePath: "   ", in: root)
        }

        let valid = try WorkspaceWatcherFilter.resolvedFileURL(relativePath: "src/Main.swift", in: root)
        #expect(
            valid.path
                == root.resolvingSymlinksInPath().standardizedFileURL
                .appendingPathComponent("src/Main.swift").path
        )

        // Dangling symlinks pointing outside the workspace root must be rejected.
        let fm = FileManager.default
        let danglingAbsolute = root.appendingPathComponent("dangling-abs")
        try fm.createSymbolicLink(
            atPath: danglingAbsolute.path,
            withDestinationPath: "/tmp/conch-nonexistent-escape-\(UUID().uuidString)"
        )
        #expect(throws: WorkspaceGitError.self) {
            _ = try WorkspaceWatcherFilter.resolvedFileURL(relativePath: "dangling-abs", in: root)
        }

        let danglingRelative = root.appendingPathComponent("dangling-rel")
        try fm.createSymbolicLink(
            atPath: danglingRelative.path,
            withDestinationPath: "../../conch-nonexistent-escape-\(UUID().uuidString)"
        )
        #expect(throws: WorkspaceGitError.self) {
            _ = try WorkspaceWatcherFilter.resolvedFileURL(relativePath: "dangling-rel", in: root)
        }
    }

    // MARK: - Parser Tests

    @Test func parserHandlesBranchesDetachedHeadPorcelainNumstatAndAggregateTotals() {
        #expect(GitOutputParser.parseBranch(abbrevRefOutput: "main\n", shortHashOutput: nil) == "main")
        #expect(
            GitOutputParser.parseBranch(abbrevRefOutput: "HEAD\n", shortHashOutput: "a1b2c3d\n")
                == "detached@a1b2c3d"
        )
        #expect(GitOutputParser.parseBranch(abbrevRefOutput: "  \n", shortHashOutput: nil) == nil)

        // NUL-delimited porcelain output including staged-only, index rename, spaces, deleted, and untracked.
        let porcelain = [
            " M Sources/App State.swift",
            "M  StagedOnly.swift",
            "R  RenamedStaged.swift",
            "OldStaged.swift",
            "RM RenamedAndEdited.swift",
            "OldEdited.swift",
            " D Removed.swift",
            "?? Notes/new file.md",
            "?? Assets/icon.png",
            "",
        ].joined(separator: "\0")

        let entries = GitOutputParser.parsePorcelainStatus(porcelain)
        #expect(
            entries == [
                .init(path: "Sources/App State.swift", status: .modified),
                .init(path: "RenamedAndEdited.swift", status: .modified),
                .init(path: "Removed.swift", status: .deleted),
                .init(path: "Notes/new file.md", status: .untracked),
                .init(path: "Assets/icon.png", status: .untracked),
            ]
        )

        let numstatRaw = [
            "12\t4\tSources/App State.swift",
            "3\t1\tRenamedAndEdited.swift",
            "0\t20\tRemoved.swift",
            "-\t-\tBinaryTracked.bin",
            "",
        ].joined(separator: "\0")

        let numstat = GitOutputParser.parseNumstat(numstatRaw)
        #expect(numstat["Sources/App State.swift"] == .init(added: 12, removed: 4, isBinary: false))
        #expect(numstat["Removed.swift"] == .init(added: 0, removed: 20, isBinary: false))
        #expect(numstat["BinaryTracked.bin"] == .init(added: 0, removed: 0, isBinary: true))

        let snapshot = GitOutputParser.buildSnapshot(
            branch: "feat/watcher",
            porcelainEntries: entries,
            numstat: numstat,
            untrackedLineCounts: [
                "Notes/new file.md": (lines: 5, isBinary: false),
                "Assets/icon.png": (lines: 0, isBinary: true),
            ]
        )

        #expect(snapshot.branch == "feat/watcher")
        #expect(snapshot.linesAdded == 20)  // 12 + 3 + 0 + 5 + 0
        #expect(snapshot.linesRemoved == 25)  // 4 + 1 + 20 + 0 + 0
        #expect(
            snapshot.unstagedFiles.map(\.path) == [
                "Assets/icon.png",
                "Notes/new file.md",
                "Removed.swift",
                "RenamedAndEdited.swift",
                "Sources/App State.swift",
            ])
        #expect(snapshot.unstagedFiles[0].isBinary)
        #expect(snapshot.unstagedFiles[1].linesAdded == 5)
    }

    // MARK: - Real Temporary Git Repository Integration Tests

    @Test func nonGitDirectoryReturnsNonGitSnapshot() async throws {
        let dir = try makeTempDirectory(prefix: "conch-nongit")
        defer { try? FileManager.default.removeItem(at: dir) }

        let snapshot = await WorkspaceWatcher.computeGitSnapshot(for: dir)
        #expect(snapshot == .nonGit)
        #expect(snapshot.branch == nil)
        #expect(snapshot.unstagedFiles.isEmpty)
    }

    @Test func watcherDetectsEditsAndUntrackedFiles() async throws {
        let repo = try makeTempDirectory(prefix: "conch-git-repo")
        defer { try? FileManager.default.removeItem(at: repo) }

        try runGit(["init", "-b", "main"], in: repo)
        let readmeURL = repo.appendingPathComponent("README.md")
        try "line 1\nline 2\nline 3\n".write(to: readmeURL, atomically: true, encoding: .utf8)
        try runGit(["add", "README.md"], in: repo)
        try runGit(["commit", "-m", "initial"], in: repo)

        let watcher = WorkspaceWatcher()
        let workspaceID = UUID()

        // Clean repo: branch reported, zero unstaged files.
        let clean = await watcher.refreshWorkspace(id: workspaceID, fallbackRootURL: repo)
        #expect(clean.branch == "main")
        #expect(clean.linesAdded == 0)
        #expect(clean.linesRemoved == 0)
        #expect(clean.unstagedFiles.isEmpty)

        // Modify tracked file (+2, -1) and add untracked text file (+3) + untracked binary file.
        try "line 1\nline 2 edited\nline 3\nline 4\n".write(
            to: readmeURL,
            atomically: true,
            encoding: .utf8
        )
        let notesURL = repo.appendingPathComponent("notes with spaces.txt")
        try "alpha\nbeta\ngamma\n".write(to: notesURL, atomically: true, encoding: .utf8)
        let binURL = repo.appendingPathComponent("blob.bin")
        try Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x01, 0x02]).write(to: binURL)

        let dirty = await watcher.refreshWorkspace(id: workspaceID, fallbackRootURL: repo)
        #expect(dirty.branch == "main")
        #expect(dirty.linesAdded == 5)  // 2 from README.md + 3 from notes with spaces.txt
        #expect(dirty.linesRemoved == 1)
        #expect(dirty.unstagedFiles.count == 3)

        let readmeEntry = try #require(dirty.unstagedFiles.first { $0.path == "README.md" })
        #expect(readmeEntry.status == .modified)
        #expect(readmeEntry.linesAdded == 2)
        #expect(readmeEntry.linesRemoved == 1)

        let notesEntry = try #require(dirty.unstagedFiles.first { $0.path == "notes with spaces.txt" })
        #expect(notesEntry.status == .untracked)
        #expect(notesEntry.linesAdded == 3)
        #expect(!notesEntry.isBinary)

        let binEntry = try #require(dirty.unstagedFiles.first { $0.path == "blob.bin" })
        #expect(binEntry.status == .untracked)
        #expect(binEntry.isBinary)
        #expect(binEntry.linesAdded == 0)
    }

    @Test @MainActor func appStateAppliesGitSnapshot() async throws {
        let root = try makeTempDirectory(prefix: "conch-appstate-git")
        defer { try? FileManager.default.removeItem(at: root) }

        let repo = root.appendingPathComponent("project", isDirectory: true)
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        try runGit(["init", "-b", "main"], in: repo)

        let fileURL = repo.appendingPathComponent("hello.swift")
        try "let a = 1\n".write(to: fileURL, atomically: true, encoding: .utf8)
        try runGit(["add", "hello.swift"], in: repo)
        try runGit(["commit", "-m", "init"], in: repo)

        let suiteName = "conch.git.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let appState = AppState(
            userDefaults: defaults,
            configURL: root.appendingPathComponent("config.toml"),
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: root.appendingPathComponent("conch.sqlite"),
            loadPersistedWorkspaces: false,
            startWatchingWorkspaces: false
        )
        let workspace = appState.addWorkspace(url: repo)

        try "let a = 1\nlet b = 2\n".write(to: fileURL, atomically: true, encoding: .utf8)
        await appState.refreshGitStatus(for: workspace)

        #expect(workspace.gitBranch == "main")
        #expect(workspace.linesAdded == 1)
        #expect(workspace.linesRemoved == 0)
        #expect(workspace.unstagedFileCount == 1)
        #expect(workspace.unstagedFiles.map(\.path) == ["hello.swift"])
    }

    // MARK: - Unstaged Popover Display & AppState Transitions

    @Test func unstagedFileDisplaySplitsPathsAndMapsStatusBadges() {
        let rootFile = UnstagedFileDisplay.splitPath("README.md")
        #expect(rootFile.fileName == "README.md")
        #expect(rootFile.directoryPath == nil)

        let nestedFile = UnstagedFileDisplay.splitPath("Conch/Features/Tabs/TabBarView.swift")
        #expect(nestedFile.fileName == "TabBarView.swift")
        #expect(nestedFile.directoryPath == "Conch/Features/Tabs")

        let rootDir = UnstagedFileDisplay.splitPath("scratch/")
        #expect(rootDir.fileName == "scratch/")
        #expect(rootDir.directoryPath == nil)

        let nestedDir = UnstagedFileDisplay.splitPath("docs/drafts/")
        #expect(nestedDir.fileName == "drafts/")
        #expect(nestedDir.directoryPath == "docs")

        #expect(UnstagedFileDisplay.statusBadge(for: .modified) == "M")
        #expect(UnstagedFileDisplay.statusBadge(for: .added) == "A")
        #expect(UnstagedFileDisplay.statusBadge(for: .deleted) == "D")
        #expect(UnstagedFileDisplay.statusBadge(for: .renamed) == "R")
        #expect(UnstagedFileDisplay.statusBadge(for: .untracked) == "?")
    }

    @Test @MainActor func appStateUnstagedPopoverIsMutuallyExclusiveAndClosesOnWorkspaceSwitch()
        throws
    {
        let root = try makeTempDirectory(prefix: "conch-popover-state")
        defer { try? FileManager.default.removeItem(at: root) }

        let ws1Dir = root.appendingPathComponent("one", isDirectory: true)
        let ws2Dir = root.appendingPathComponent("two", isDirectory: true)
        try FileManager.default.createDirectory(at: ws1Dir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: ws2Dir, withIntermediateDirectories: true)

        let suiteName = "conch.popover.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let appState = AppState(
            userDefaults: defaults,
            configURL: root.appendingPathComponent("config.toml"),
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: root.appendingPathComponent("conch.sqlite"),
            loadPersistedWorkspaces: false,
            startWatchingWorkspaces: false
        )
        let ws1 = appState.addWorkspace(url: ws1Dir)
        let ws2 = appState.addWorkspace(url: ws2Dir)
        appState.activeWorkspaceID = ws1.id

        // Opening Quick Switcher then toggling Unstaged Popover closes Quick Switcher.
        appState.toggleQuickSwitcher()
        #expect(appState.isQuickSwitcherOpen)
        #expect(!appState.isUnstagedPopoverOpen)

        appState.toggleUnstagedPopover()
        #expect(appState.isUnstagedPopoverOpen)
        #expect(!appState.isQuickSwitcherOpen)

        // Opening Quick Switcher closes Unstaged Popover.
        appState.toggleQuickSwitcher()
        #expect(appState.isQuickSwitcherOpen)
        #expect(!appState.isUnstagedPopoverOpen)

        // Switching active workspace dismisses Unstaged Popover.
        appState.toggleUnstagedPopover()
        #expect(appState.isUnstagedPopoverOpen)
        appState.activeWorkspaceID = ws2.id
        #expect(!appState.isUnstagedPopoverOpen)
    }

    @Test func watcherSkipsFSEventStreamForNonGitWorkspacesAndEnablesForGitRepos() async throws {
        let nonGitDir = try makeTempDirectory(prefix: "conch-nongit")
        let gitDir = try makeTempDirectory(prefix: "conch-git")
        defer {
            try? FileManager.default.removeItem(at: nonGitDir)
            try? FileManager.default.removeItem(at: gitDir)
        }

        try runGit(["init", "-b", "main"], in: gitDir)
        try "hello\n".write(
            to: gitDir.appendingPathComponent("README.md"),
            atomically: true,
            encoding: .utf8
        )
        try runGit(["add", "README.md"], in: gitDir)
        try runGit(["commit", "-m", "initial"], in: gitDir)

        let nonGitID = UUID()
        let gitID = UUID()
        let (stream, continuation) = AsyncStream<(UUID, WorkspaceGitSnapshot)>.makeStream()
        let watcher = WorkspaceWatcher { id, snapshot in
            continuation.yield((id, snapshot))
        }
        await watcher.syncWorkspaces([
            (id: nonGitID, rootURL: nonGitDir),
            (id: gitID, rootURL: gitDir),
        ])

        var published: [UUID: WorkspaceGitSnapshot] = [:]
        for await (id, snapshot) in stream {
            published[id] = snapshot
            if published.count == 2 {
                break
            }
        }
        continuation.finish()

        #expect(published[nonGitID] == .nonGit)
        #expect(published[gitID]?.branch == "main")
        #expect(!(await watcher.hasActiveStream(for: nonGitID)))
        #expect(await watcher.hasActiveStream(for: gitID))

        await watcher.stopAll()
    }

    @Test func probeReportsNonGitForPlainAndMissingDirectories() async throws {
        let plainDir = try makeTempDirectory(prefix: "conch-probe-plain")
        defer { try? FileManager.default.removeItem(at: plainDir) }

        #expect(await WorkspaceWatcher.probeGitSnapshot(for: plainDir) == .nonGit)

        // A working directory that does not exist makes `git -C` exit with a non-zero status (not a
        // spawn failure), which is a definitive non-Git answer rather than a transient one.
        let missing = plainDir.appendingPathComponent("missing", isDirectory: true)
        #expect(await WorkspaceWatcher.probeGitSnapshot(for: missing) == .nonGit)
    }

    @Test func fileDescriptorLimitIsRaisedAboveGUIDefault() {
        let raised = ProcessLimits.raiseFileDescriptorLimit()
        #expect(raised >= 1024)

        var limit = rlimit()
        #expect(getrlimit(RLIMIT_NOFILE, &limit) == 0)
        #expect(limit.rlim_cur >= 1024)
    }

    @Test @MainActor func appStatePopulatesGitBranchFromWatcherAutomatically() async throws {
        let root = try makeTempDirectory(prefix: "conch-appstate-git")
        defer { try? FileManager.default.removeItem(at: root) }

        let repo = root.appendingPathComponent("repo", isDirectory: true)
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        try runGit(["init", "-b", "main"], in: repo)
        try "hello\n".write(
            to: repo.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try runGit(["add", "README.md"], in: repo)
        try runGit(["commit", "-m", "initial"], in: repo)

        let suiteName = "conch.git.branch.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let appState = AppState(
            userDefaults: defaults,
            configURL: root.appendingPathComponent("config.toml"),
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: root.appendingPathComponent("conch.sqlite"),
            loadPersistedWorkspaces: false,
            startWatchingWorkspaces: true
        )
        let workspace = appState.addWorkspace(url: repo)

        var attempts = 0
        while workspace.gitBranch == nil, attempts < 100 {
            try await Task.sleep(for: .milliseconds(50))
            attempts += 1
        }
        #expect(workspace.gitBranch == "main")
        appState.stopWatchingWorkspaces()
    }

    @Test func stopAllSyncTearsDownActiveFSEventStreamImmediately() async throws {
        let repo = try makeTempDirectory(prefix: "conch-stop-sync")
        defer { try? FileManager.default.removeItem(at: repo) }

        try runGit(["init", "-b", "main"], in: repo)
        let tracked = repo.appendingPathComponent("a.txt")
        try "v1\n".write(to: tracked, atomically: true, encoding: .utf8)
        try runGit(["add", "a.txt"], in: repo)
        try runGit(["commit", "-m", "initial"], in: repo)

        let workspaceID = UUID()
        let watcher = WorkspaceWatcher()
        await watcher.syncWorkspaces([(id: workspaceID, rootURL: repo)])
        _ = await watcher.refreshWorkspace(id: workspaceID, forcePublish: true)

        #expect(await watcher.hasActiveStream(for: workspaceID))
        watcher.stopAllSync()
        #expect(!(await watcher.hasActiveStream(for: workspaceID)))
    }

    @Test func concurrentRefreshWaiterReceivesFreshPostMutationSnapshot() async throws {
        let repo = try makeTempDirectory(prefix: "conch-reentrant-refresh")
        defer { try? FileManager.default.removeItem(at: repo) }

        try runGit(["init", "-b", "main"], in: repo)
        let file = repo.appendingPathComponent("notes.txt")
        try "line 1\n".write(to: file, atomically: true, encoding: .utf8)
        try runGit(["add", "notes.txt"], in: repo)
        try runGit(["commit", "-m", "initial"], in: repo)

        let workspaceID = UUID()
        let watcher = WorkspaceWatcher()
        await watcher.syncWorkspaces([(id: workspaceID, rootURL: repo)])
        let baseline = await watcher.refreshWorkspace(id: workspaceID, forcePublish: true)
        #expect(baseline.unstagedFiles.isEmpty)

        // Kick off an initial refresh, mutate disk while it is in flight, and queue a concurrent
        // follow-up refresh; the waiter must observe the post-edit state rather than a stale snapshot.
        async let firstRefresh = watcher.refreshWorkspace(id: workspaceID)
        try "line 1\nline 2\nline 3\n".write(to: file, atomically: true, encoding: .utf8)
        let secondRefresh = await watcher.refreshWorkspace(id: workspaceID, forcePublish: true)
        _ = await firstRefresh

        #expect(secondRefresh.unstagedFiles.map(\.path) == ["notes.txt"])
        #expect(secondRefresh.linesAdded == 2)
        watcher.stopAllSync()
    }

    // MARK: - UntrackedFileLineCounter Tests

    @Test func untrackedFileLineCounterHandlesEmptyTrailingNewlinesBinariesSizeCapsAndSafety()
        throws
    {
        let root = try makeTempDirectory(prefix: "conch-line-counter")
        defer { try? FileManager.default.removeItem(at: root) }

        // 1. Empty file -> 0 lines, non-binary.
        let emptyFile = root.appendingPathComponent("empty.txt")
        try Data().write(to: emptyFile)
        let emptyResult = UntrackedFileLineCounter.countLines(at: emptyFile)
        #expect(emptyResult.lines == 0)
        #expect(!emptyResult.isBinary)

        // 2. LF-terminated multi-line text -> exact line count.
        let lfFile = root.appendingPathComponent("lf.txt")
        try "alpha\nbeta\ngamma\n".write(to: lfFile, atomically: true, encoding: .utf8)
        let lfResult = UntrackedFileLineCounter.countLines(at: lfFile)
        #expect(lfResult.lines == 3)
        #expect(!lfResult.isBinary)

        // 3. Non-LF trailing line -> counts final partial line.
        let noTrailingLF = root.appendingPathComponent("no-lf.txt")
        try "alpha\nbeta".write(to: noTrailingLF, atomically: true, encoding: .utf8)
        let noTrailingResult = UntrackedFileLineCounter.countLines(at: noTrailingLF)
        #expect(noTrailingResult.lines == 2)
        #expect(!noTrailingResult.isBinary)

        // Single line without trailing newline.
        let singleLine = root.appendingPathComponent("single.txt")
        try "only-one".write(to: singleLine, atomically: true, encoding: .utf8)
        let singleResult = UntrackedFileLineCounter.countLines(at: singleLine)
        #expect(singleResult.lines == 1)
        #expect(!singleResult.isBinary)

        // 4. Small binary file with NUL byte -> 0 lines, binary.
        let smallBinary = root.appendingPathComponent("small.bin")
        try Data([0x41, 0x42, 0x00, 0x43, 0x0A]).write(to: smallBinary)
        let smallBinaryResult = UntrackedFileLineCounter.countLines(at: smallBinary)
        #expect(smallBinaryResult.lines == 0)
        #expect(smallBinaryResult.isBinary)

        // 5. >512 KB text file -> capped to 0 lines, non-binary.
        let largeText = root.appendingPathComponent("large.txt")
        let largeTextData = Data(
            repeating: UInt8(ascii: "a"), count: UntrackedFileLineCounter.maxTextFileBytes + 64)
        try largeTextData.write(to: largeText)
        let largeTextResult = UntrackedFileLineCounter.countLines(at: largeText)
        #expect(largeTextResult.lines == 0)
        #expect(!largeTextResult.isBinary)

        // 6. >512 KB binary file with NUL byte in prefix -> 0 lines, binary.
        let largeBinary = root.appendingPathComponent("large.bin")
        var largeBinaryData = Data(
            repeating: UInt8(ascii: "b"),
            count: UntrackedFileLineCounter.maxTextFileBytes + 64
        )
        largeBinaryData[128] = 0x00
        try largeBinaryData.write(to: largeBinary)
        let largeBinaryResult = UntrackedFileLineCounter.countLines(at: largeBinary)
        #expect(largeBinaryResult.lines == 0)
        #expect(largeBinaryResult.isBinary)

        // 7. Directory and missing-file safety -> 0 lines, non-binary.
        let subDir = root.appendingPathComponent("subdir", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        let dirResult = UntrackedFileLineCounter.countLines(at: subDir)
        #expect(dirResult.lines == 0)
        #expect(!dirResult.isBinary)

        let missingFile = root.appendingPathComponent("does-not-exist.txt")
        let missingResult = UntrackedFileLineCounter.countLines(at: missingFile)
        #expect(missingResult.lines == 0)
        #expect(!missingResult.isBinary)
    }
}
