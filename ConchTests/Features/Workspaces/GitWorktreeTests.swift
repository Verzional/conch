import Foundation
import Testing

@testable import Conch

struct GitWorktreeTests {

    // MARK: - Parser Tests

    @Test func parsesPorcelainZWithMainLinkedDetachedLockedPrunableSpacesAndBare() {
        let output = [
            "worktree /tmp/repos/bare.git",
            "bare",
            "",
            "worktree /tmp/repos/My App",
            "HEAD 1234567890abcdef1234567890abcdef12345678",
            "branch refs/heads/main",
            "",
            "worktree /tmp/repos/My App-feat",
            "HEAD abcdef1234567890abcdef1234567890abcdef12",
            "branch refs/heads/feat/parallel-agent",
            "locked active agent session",
            "",
            "worktree /tmp/repos/My App-detached",
            "HEAD deadbeef00000000000000000000000000000000",
            "detached",
            "",
            "worktree /tmp/repos/My App-gone",
            "HEAD 9999999999999999999999999999999999999999",
            "branch refs/heads/old-branch",
            "prunable gitdir file points to non-existent location",
            "",
        ].joined(separator: "\0")

        let parsed = GitWorktreeParser.parsePorcelainZ(output)
        #expect(parsed.count == 5)

        // Bare sentinel entry is marked isBare and NOT isMain.
        #expect(parsed[0].isBare)
        #expect(!parsed[0].isMain)
        #expect(parsed[0].branchDisplayLabel == "bare")

        // First non-bare entry is marked isMain and preserves spaces in path.
        #expect(parsed[1].isMain)
        #expect(!parsed[1].isBare)
        #expect(parsed[1].url.path == "/tmp/repos/My App")
        #expect(parsed[1].folderName == "My App")
        #expect(parsed[1].branch == "main")
        #expect(parsed[1].branchDisplayLabel == "main")

        // Linked locked worktree.
        #expect(!parsed[2].isMain)
        #expect(parsed[2].branch == "feat/parallel-agent")
        #expect(parsed[2].isLocked)
        #expect(parsed[2].lockReason == "active agent session")

        // Detached HEAD worktree.
        #expect(parsed[3].isDetached)
        #expect(parsed[3].branch == nil)
        #expect(parsed[3].branchDisplayLabel == "detached @ deadbee")

        // Prunable worktree.
        #expect(parsed[4].isPrunable)
        #expect(parsed[4].pruneReason == "gitdir file points to non-existent location")
    }

    @Test func parsesAndSortsBranchListCleanly() {
        let raw = "  feat/b \nmain\n\nfix/a\nmain\n  "
        let branches = GitWorktreeParser.parseBranchList(raw)
        #expect(branches == ["feat/b", "fix/a", "main"])
        #expect(GitWorktreeParser.parseBranchList("") == [])
    }

    // MARK: - Validator & Matcher Tests

    @Test func validatesBranchNamesAndRejectsFlagInjectionAndInvalidRefs() {
        let valid = ["main", "feat/parallel-agent", "release-1.2.3", "user/fix_bug"]
        for name in valid {
            #expect(GitWorktreeValidator.validateBranchName(name) == nil, "Expected valid: \(name)")
        }

        let invalid = [
            "",
            "-flag",
            "--force",
            "has space",
            "tab\tname",
            "nul\0byte",
            "bad..range",
            "ref@{0}",
            "tilde~1",
            "caret^2",
            "colon:name",
            "glob*name",
            "quest?name",
            "bracket[name",
            "back\\slash",
            "/leading",
            "trailing/",
            "double//slash",
            "trailing.",
            "foo/.hidden",
            "foo/bar.lock",
            "@",
        ]
        for name in invalid {
            #expect(
                GitWorktreeValidator.validateBranchName(name) != nil,
                "Expected invalid: \(name)"
            )
        }
    }

    @Test func suggestsSiblingDestinationURLAndValidatesDestination() throws {
        let root = try makeTempDirectory(prefix: "conch-wt-val")
        defer { try? FileManager.default.removeItem(at: root) }

        let mainRepo = root.appendingPathComponent("Conch", isDirectory: true)
        try FileManager.default.createDirectory(at: mainRepo, withIntermediateDirectories: true)

        let suggested = GitWorktreeValidator.suggestedDestinationURL(
            mainWorktreeURL: mainRepo,
            branchName: "feat/parallel--agent_ui!"
        )
        #expect(suggested.deletingLastPathComponent().standardizedFileURL == root.standardizedFileURL)
        #expect(suggested.lastPathComponent == "Conch-feat-parallel-agent-ui")
        #expect(GitWorktreeValidator.validateDestinationURL(suggested) == nil)

        // Existing path is rejected.
        #expect(GitWorktreeValidator.validateDestinationURL(mainRepo) != nil)

        // Path inside .git is rejected.
        let insideGit = mainRepo.appendingPathComponent(".git/worktrees/sub", isDirectory: true)
        #expect(GitWorktreeValidator.validateDestinationURL(insideGit) != nil)

        // Non-existent parent directory is rejected.
        let missingParent = root.appendingPathComponent("does-not-exist/wt", isDirectory: true)
        #expect(GitWorktreeValidator.validateDestinationURL(missingParent) != nil)

        // Root path is rejected.
        #expect(GitWorktreeValidator.validateDestinationURL(URL(fileURLWithPath: "/")) != nil)
    }

    @Test func matcherFiltersAcrossBranchFolderAndPathPreservingMainFirst() {
        let linked = GitWorktree(
            id: "/repos/app-feat",
            url: URL(fileURLWithPath: "/repos/app-feat", isDirectory: true),
            headCommit: "1111111",
            branch: "feat/worktrees",
            isDetached: false,
            isBare: false,
            isMain: false,
            isLocked: false,
            lockReason: nil,
            isPrunable: false,
            pruneReason: nil
        )
        let main = GitWorktree(
            id: "/repos/app",
            url: URL(fileURLWithPath: "/repos/app", isDirectory: true),
            headCommit: "2222222",
            branch: "main",
            isDetached: false,
            isBare: false,
            isMain: true,
            isLocked: false,
            lockReason: nil,
            isPrunable: false,
            pruneReason: nil
        )

        // Empty query puts main first.
        let emptyResult = GitWorktreeMatcher.filter([linked, main], query: "")
        #expect(emptyResult.map(\.id) == ["/repos/app", "/repos/app-feat"])

        // Substring, path, and subsequence matching.
        #expect(
            GitWorktreeMatcher.filter([linked, main], query: "WORK").map(\.id) == ["/repos/app-feat"]
        )
        #expect(
            GitWorktreeMatcher.filter([linked, main], query: "repos").map(\.id)
                == ["/repos/app", "/repos/app-feat"]
        )
        #expect(
            GitWorktreeMatcher.filter([linked, main], query: "fwts").map(\.id) == ["/repos/app-feat"]
        )
        #expect(GitWorktreeMatcher.filter([linked, main], query: "nonexistent").isEmpty)
    }

    @Test func classifiesGitStderrIntoStructuredHumanReadableErrors() {
        // Dirty worktree on remove maps to `.dirtyWorktree` and never mentions `--force`.
        let dirty = GitWorktreeError.fromGitStderr(
            "fatal: '/tmp/repo-feat' contains modified or untracked files, use --force to delete it\n",
            action: .remove,
            branch: "feat/agent-1"
        )
        #expect(dirty == .dirtyWorktree(branch: "feat/agent-1"))
        #expect(dirty.errorTitle == "Can't remove feat/agent-1")
        #expect(
            dirty.errorDetail
                == "Uncommitted or untracked changes exist. Commit, stash, or discard them first."
        )
        #expect(!(dirty.errorDescription?.contains("--force") ?? false))
        #expect(!(dirty.errorDescription?.contains("fatal:") ?? false))

        // Locked worktree on remove maps to `.lockedWorktree`.
        let locked = GitWorktreeError.fromGitStderr(
            "fatal: cannot remove a locked working tree; use 'remove -f -f' to override\n",
            action: .remove,
            branch: "feat/locked"
        )
        #expect(locked == .lockedWorktree(branch: "feat/locked"))
        #expect(locked.errorTitle == "Worktree feat/locked is locked")
        #expect(locked.errorDetail?.contains("git worktree unlock") == true)

        // Already-checked-out branch on create maps to `.branchAlreadyCheckedOut`.
        let checkedOut = GitWorktreeError.fromGitStderr(
            "fatal: 'main' is already used by worktree at '/tmp/repo'\n",
            action: .create,
            branch: "main"
        )
        #expect(checkedOut == .branchAlreadyCheckedOut(branch: "main"))
        #expect(checkedOut.errorTitle == "Branch main is already checked out")
        #expect(!(checkedOut.errorDescription?.contains("fatal:") ?? false))

        // Fallback strips `fatal:` / `error:` prefixes and collapses whitespace.
        let fallback = GitWorktreeError.fromGitStderr(
            "  fatal:   error:   could not create leading directories\n  for '/x/y'  ",
            action: .create,
            branch: "feat/x"
        )
        #expect(fallback == .gitFailed("could not create leading directories for '/x/y'"))
        #expect(fallback.errorDetail == "could not create leading directories for '/x/y'")

        // Single-line inline summaries never contain newlines or `--force`.
        let summaries = [
            dirty.inlineSummary,
            locked.inlineSummary,
            checkedOut.inlineSummary,
            GitWorktreeError.cannotRemoveMainWorktree.inlineSummary,
            fallback.inlineSummary,
        ]
        #expect(dirty.inlineSummary == "Uncommitted changes — commit, stash, or discard first.")
        #expect(locked.inlineSummary == "Worktree is locked — unlock it in Git before removing.")
        #expect(checkedOut.inlineSummary == "Branch is already checked out in another worktree.")
        #expect(
            GitWorktreeError.cannotRemoveMainWorktree.inlineSummary
                == "Main worktree can't be removed."
        )
        for summary in summaries {
            #expect(!summary.isEmpty)
            #expect(!summary.contains("\n"))
            #expect(!summary.contains("--force"))
        }
    }

    // MARK: - Service Integration Tests (Real Temp Git Repo)

    @Test func listWorktreesOnNonGitDirectoryThrowsNotAGitRepository() async throws {
        let nonGitDir = try makeTempDirectory(prefix: "conch-wt-nongit")
        defer { try? FileManager.default.removeItem(at: nonGitDir) }

        do {
            _ = try await GitWorktreeService.listWorktrees(in: nonGitDir)
            Issue.record("Expected notAGitRepository error")
        } catch let error as GitWorktreeError {
            #expect(error == .notAGitRepository)
        }
    }

    @Test func worktreeLifecycleCreateListSafeRemoveDirtyRefusalAndPrune() async throws {
        let root = try makeTempDirectory(prefix: "conch-wt-integration")
        defer { try? FileManager.default.removeItem(at: root) }

        let mainDir = root.appendingPathComponent("repo", isDirectory: true)
        try FileManager.default.createDirectory(at: mainDir, withIntermediateDirectories: true)

        try runGit(["init", "-b", "main"], in: mainDir)
        try runGit(["config", "user.email", "test@conch.dev"], in: mainDir)
        try runGit(["config", "user.name", "Conch Test"], in: mainDir)
        try "hello\n".write(
            to: mainDir.appendingPathComponent("README.md"),
            atomically: true,
            encoding: .utf8
        )
        try runGit(["add", "README.md"], in: mainDir)
        try runGit(["commit", "-m", "initial"], in: mainDir)
        try runGit(["branch", "existing-feature"], in: mainDir)

        // Initial list has only main.
        let initial = try await GitWorktreeService.listWorktrees(in: mainDir)
        #expect(initial.count == 1)
        #expect(initial[0].isMain)
        #expect(initial[0].branch == "main")

        // Local branches include both main and existing-feature.
        let branches = await GitWorktreeService.listLocalBranches(in: mainDir)
        #expect(branches == ["existing-feature", "main"])

        // Create worktree with a new branch.
        let newBranchDest = root.appendingPathComponent("repo-agent-1", isDirectory: true)
        let createdNewURL = try await GitWorktreeService.createWorktree(
            GitWorktreeCreateRequest(
                mode: .newBranch,
                branchName: "feat/agent-1",
                baseRef: "main",
                destinationURL: newBranchDest
            ),
            in: mainDir
        )
        #expect(
            GitWorktreeParser.canonicalPath(for: createdNewURL)
                == GitWorktreeParser.canonicalPath(for: newBranchDest)
        )

        // Create worktree for an existing branch.
        let existingBranchDest = root.appendingPathComponent("repo-existing", isDirectory: true)
        _ = try await GitWorktreeService.createWorktree(
            GitWorktreeCreateRequest(
                mode: .existingBranch,
                branchName: "existing-feature",
                baseRef: nil,
                destinationURL: existingBranchDest
            ),
            in: mainDir
        )

        let afterCreate = try await GitWorktreeService.listWorktrees(in: mainDir)
        #expect(afterCreate.count == 3)

        // Refuses to remove the main worktree.
        let mainWorktree = try #require(afterCreate.first { $0.isMain })
        do {
            try await GitWorktreeService.removeWorktree(mainWorktree, in: mainDir)
            Issue.record("Expected cannotRemoveMainWorktree")
        } catch let error as GitWorktreeError {
            #expect(error == .cannotRemoveMainWorktree)
        }

        // Dirty worktree removal is refused cleanly without --force, preserving the dirty file.
        let agentWorktree = try #require(
            afterCreate.first(where: { $0.branch == "feat/agent-1" })
        )
        let dirtyFile = newBranchDest.appendingPathComponent("uncommitted.txt")
        try "keep me\n".write(to: dirtyFile, atomically: true, encoding: .utf8)

        do {
            try await GitWorktreeService.removeWorktree(agentWorktree, in: mainDir)
            Issue.record("Expected refusal when removing dirty worktree")
        } catch let error as GitWorktreeError {
            #expect(error == .dirtyWorktree(branch: "feat/agent-1"))
        }
        #expect(FileManager.default.fileExists(atPath: dirtyFile.path))

        // Clean worktree removal succeeds.
        let existingWorktree = try #require(
            afterCreate.first(where: { $0.branch == "existing-feature" })
        )
        try await GitWorktreeService.removeWorktree(existingWorktree, in: mainDir)
        #expect(!FileManager.default.fileExists(atPath: existingBranchDest.path))

        // Manually delete agentWorktree directory and verify pruneWorktrees clears it.
        try FileManager.default.removeItem(at: newBranchDest)
        let beforePrune = try await GitWorktreeService.listWorktrees(in: mainDir)
        #expect(beforePrune.contains { $0.isPrunable })

        try await GitWorktreeService.pruneWorktrees(in: mainDir)
        let afterPrune = try await GitWorktreeService.listWorktrees(in: mainDir)
        #expect(afterPrune.count == 1)
        #expect(afterPrune[0].isMain)
    }

    // MARK: - AppState Overlay & Deduplication Tests

    @Test @MainActor func appStateWorktreesOverlayMutualExclusivityAndCanonicalDeduplication()
        throws
    {
        let root = try makeTempDirectory(prefix: "conch-wt-state")
        defer { try? FileManager.default.removeItem(at: root) }

        let ws1Dir = root.appendingPathComponent("repo-main", isDirectory: true)
        let ws2Dir = root.appendingPathComponent("repo-other", isDirectory: true)
        let symlinkDir = root.appendingPathComponent("repo-main-link", isDirectory: true)
        try FileManager.default.createDirectory(at: ws1Dir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: ws2Dir, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: symlinkDir, withDestinationURL: ws1Dir)

        let (defaults, suiteName) = TestFixtures.makeIsolatedUserDefaults(
            prefix: "conch.worktrees.tests"
        )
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

        // Canonical path deduplication via symlink.
        let deduped = appState.addOrFocusWorkspace(at: symlinkDir)
        #expect(deduped.id == ws1.id)
        #expect(appState.workspaces.count == 2)

        // Toggle opens for active workspace and closes Quick Switcher.
        appState.toggleQuickSwitcher()
        #expect(appState.isQuickSwitcherOpen)

        appState.toggleWorktreesOverlay()
        #expect(appState.isWorktreesOverlayPresented)
        #expect(appState.worktreesTargetWorkspace?.id == ws1.id)
        #expect(!appState.isQuickSwitcherOpen)

        // Opening Unstaged Popover closes Worktrees overlay and clears target ID.
        appState.toggleUnstagedPopover()
        #expect(appState.isUnstagedPopoverOpen)
        #expect(!appState.isWorktreesOverlayPresented)
        #expect(appState.worktreesTargetWorkspaceID == nil)

        // Opening Worktrees for a specific workspace targets it and closes Shortcut Card.
        appState.toggleShortcutCard()
        #expect(appState.isShortcutCardOpen)
        appState.openWorktreesOverlay(for: ws2.id)
        #expect(appState.isWorktreesOverlayPresented)
        #expect(appState.worktreesTargetWorkspace?.id == ws2.id)
        #expect(!appState.isShortcutCardOpen)

        // Switching active workspace dismisses Worktrees overlay.
        appState.activeWorkspaceID = ws2.id
        #expect(!appState.isWorktreesOverlayPresented)
        #expect(appState.worktreesTargetWorkspaceID == nil)
    }

    // MARK: - Helpers

    private func makeTempDirectory(prefix: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func runGit(_ arguments: [String], in directory: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", directory.path] + arguments
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0, "git \(arguments.joined(separator: " ")) failed")
    }
}
