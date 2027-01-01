import Foundation

/// Stateless, off-`@MainActor` service for Git worktree lifecycle operations (`list`, `add`,
/// non-forced `remove`, `prune`, and local branch listing). Kept strictly separate from
/// `WorkspaceWatcher` so passive repo watching remains read-only (ADR-007, ADR-012).
nonisolated enum GitWorktreeService {
    private static let readTimeoutSeconds: TimeInterval = 5.0
    private static let mutateTimeoutSeconds: TimeInterval = 30.0
    private static let pruneTimeoutSeconds: TimeInterval = 10.0

    static func listWorktrees(in directoryURL: URL) async throws -> [GitWorktree] {
        let output = await GitSubprocessRunner.run(
            arguments: ["worktree", "list", "--porcelain", "-z"],
            in: directoryURL,
            timeoutSeconds: readTimeoutSeconds
        )
        if output.timedOut {
            throw GitWorktreeError.timedOut
        }
        guard output.exitCode == 0 else {
            throw GitWorktreeError.fromGitStderr(output.stderr, action: .list)
        }
        return GitWorktreeParser.parsePorcelainZ(output.stdout)
    }

    static func listLocalBranches(in directoryURL: URL) async -> [String] {
        let output = await GitSubprocessRunner.run(
            arguments: ["for-each-ref", "--format=%(refname:short)", "refs/heads"],
            in: directoryURL,
            timeoutSeconds: readTimeoutSeconds
        )
        guard !output.timedOut, output.exitCode == 0 else {
            return []
        }
        return GitWorktreeParser.parseBranchList(output.stdout)
    }

    static func createWorktree(
        _ request: GitWorktreeCreateRequest,
        in directoryURL: URL
    ) async throws -> URL {
        if let branchError = GitWorktreeValidator.validateBranchName(request.branchName) {
            throw GitWorktreeError.invalidBranchName(branchError)
        }
        if let destinationError = GitWorktreeValidator.validateDestinationURL(
            request.destinationURL
        ) {
            throw GitWorktreeError.invalidDestination(destinationError)
        }

        let destinationURL = request.destinationURL.standardizedFileURL
        var arguments: [String]
        switch request.mode {
        case .newBranch:
            arguments = [
                "worktree", "add", "-b", request.branchName, "--", destinationURL.path,
            ]
            if let baseRef = request.baseRef?.trimmingCharacters(in: .whitespacesAndNewlines),
                !baseRef.isEmpty
            {
                if baseRef.hasPrefix("-") {
                    throw GitWorktreeError.invalidBranchName("Base ref cannot start with '-'.")
                }
                arguments.append(baseRef)
            }
        case .existingBranch:
            arguments = [
                "worktree", "add", "--", destinationURL.path, request.branchName,
            ]
        }

        let output = await GitSubprocessRunner.run(
            arguments: arguments,
            in: directoryURL,
            timeoutSeconds: mutateTimeoutSeconds
        )
        if output.timedOut {
            throw GitWorktreeError.timedOut
        }
        guard output.exitCode == 0 else {
            throw GitWorktreeError.fromGitStderr(
                output.stderr,
                action: .create,
                branch: request.branchName
            )
        }
        return destinationURL
    }

    /// Safely removes a linked worktree without `--force`. Refuses to remove the main worktree
    /// and surfaces Git's refusal cleanly if uncommitted or untracked changes are present.
    static func removeWorktree(_ worktree: GitWorktree, in directoryURL: URL) async throws {
        guard !worktree.isMain else {
            throw GitWorktreeError.cannotRemoveMainWorktree
        }

        let output = await GitSubprocessRunner.run(
            arguments: ["worktree", "remove", "--", worktree.url.path],
            in: directoryURL,
            timeoutSeconds: mutateTimeoutSeconds
        )
        if output.timedOut {
            throw GitWorktreeError.timedOut
        }
        guard output.exitCode == 0 else {
            throw GitWorktreeError.fromGitStderr(
                output.stderr,
                action: .remove,
                branch: worktree.branchDisplayLabel
            )
        }
    }

    static func pruneWorktrees(in directoryURL: URL) async throws {
        let output = await GitSubprocessRunner.run(
            arguments: ["worktree", "prune"],
            in: directoryURL,
            timeoutSeconds: pruneTimeoutSeconds
        )
        if output.timedOut {
            throw GitWorktreeError.timedOut
        }
        guard output.exitCode == 0 else {
            throw GitWorktreeError.fromGitStderr(output.stderr, action: .prune)
        }
    }
}
