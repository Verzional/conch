import Foundation

// MARK: - Worktree Models

/// Represents a single Git worktree entry parsed from `git worktree list --porcelain -z`.
nonisolated struct GitWorktree: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let url: URL
    let headCommit: String?
    let branch: String?
    let isDetached: Bool
    let isBare: Bool
    let isMain: Bool
    let isLocked: Bool
    let lockReason: String?
    let isPrunable: Bool
    let pruneReason: String?

    var folderName: String {
        url.lastPathComponent
    }

    var branchDisplayLabel: String {
        if isBare {
            return "bare"
        }
        if let branch, !branch.isEmpty {
            return branch
        }
        if let headCommit, !headCommit.isEmpty {
            return "detached @ \(headCommit.prefix(7))"
        }
        return "detached"
    }
}

nonisolated enum GitWorktreeCreateMode: String, CaseIterable, Identifiable, Sendable {
    case newBranch
    case existingBranch

    var id: String { rawValue }
}

nonisolated struct GitWorktreeCreateRequest: Equatable, Sendable {
    let mode: GitWorktreeCreateMode
    let branchName: String
    let baseRef: String?
    let destinationURL: URL
}

nonisolated enum GitWorktreeAction: Equatable, Sendable {
    case list
    case create
    case remove
    case prune
}

nonisolated enum GitWorktreeError: LocalizedError, Equatable, Sendable {
    case notAGitRepository
    case invalidBranchName(String)
    case invalidDestination(String)
    case cannotRemoveMainWorktree
    case dirtyWorktree(branch: String)
    case lockedWorktree(branch: String)
    case branchAlreadyCheckedOut(branch: String)
    case gitFailed(String)
    case timedOut

    var errorTitle: String {
        switch self {
        case .notAGitRepository:
            "Not a Git repository"
        case .invalidBranchName:
            "Invalid branch name"
        case .invalidDestination:
            "Invalid destination"
        case .cannotRemoveMainWorktree:
            "Can't remove main worktree"
        case .dirtyWorktree(let branch):
            "Can't remove \(branch)"
        case .lockedWorktree(let branch):
            "Worktree \(branch) is locked"
        case .branchAlreadyCheckedOut(let branch):
            "Branch \(branch) is already checked out"
        case .gitFailed:
            "Git worktree command failed"
        case .timedOut:
            "Git command timed out"
        }
    }

    var errorDetail: String? {
        switch self {
        case .notAGitRepository:
            "Current workspace is not a Git repository."
        case .invalidBranchName(let reason):
            reason
        case .invalidDestination(let reason):
            reason
        case .cannotRemoveMainWorktree:
            "The primary repository worktree cannot be removed."
        case .dirtyWorktree:
            "Uncommitted or untracked changes exist. Commit, stash, or discard them first."
        case .lockedWorktree:
            "Unlock it with git worktree unlock before removing."
        case .branchAlreadyCheckedOut:
            "Select another local branch or create a new one."
        case .gitFailed(let message):
            message.isEmpty ? nil : message
        case .timedOut:
            "The worktree operation took too long to respond."
        }
    }

    var errorDescription: String? {
        if let errorDetail, !errorDetail.isEmpty {
            return "\(errorTitle). \(errorDetail)"
        }
        return errorTitle
    }

    /// Concise single-line summary for compact inline notices (never mentions `--force`).
    var inlineSummary: String {
        switch self {
        case .notAGitRepository:
            "Current workspace is not a Git repository."
        case .invalidBranchName(let reason):
            reason
        case .invalidDestination(let reason):
            reason
        case .cannotRemoveMainWorktree:
            "Main worktree can't be removed."
        case .dirtyWorktree:
            "Uncommitted changes — commit, stash, or discard first."
        case .lockedWorktree:
            "Worktree is locked — unlock it in Git before removing."
        case .branchAlreadyCheckedOut:
            "Branch is already checked out in another worktree."
        case .gitFailed(let message):
            message.isEmpty ? "Git worktree command failed." : message
        case .timedOut:
            "Git command timed out."
        }
    }

    /// Classifies raw `/usr/bin/git` stderr output into calm, human-readable worktree errors
    /// without leaking raw `fatal:` prefixes or suggesting `--force`.
    static func fromGitStderr(
        _ rawStderr: String,
        action: GitWorktreeAction,
        branch: String? = nil
    ) -> GitWorktreeError {
        let collapsed = collapseWhitespace(rawStderr)
        if collapsed.localizedCaseInsensitiveContains("not a git repository") {
            return .notAGitRepository
        }

        let resolvedBranch =
            branch?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? branch!.trimmingCharacters(in: .whitespacesAndNewlines)
            : "worktree"

        if action == .remove {
            if collapsed.localizedCaseInsensitiveContains("modified or untracked files") {
                return .dirtyWorktree(branch: resolvedBranch)
            }
            if collapsed.localizedCaseInsensitiveContains("locked") {
                return .lockedWorktree(branch: resolvedBranch)
            }
        }

        if action == .create {
            if collapsed.localizedCaseInsensitiveContains("already used by worktree")
                || collapsed.localizedCaseInsensitiveContains("already checked out")
            {
                return .branchAlreadyCheckedOut(branch: resolvedBranch)
            }
        }

        let cleaned = stripGitSeverityPrefixes(collapsed)
        return .gitFailed(cleaned)
    }

    private static func collapseWhitespace(_ raw: String) -> String {
        raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func stripGitSeverityPrefixes(_ text: String) -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefixes = ["fatal:", "error:", "hint:"]
        var stripped = true
        while stripped {
            stripped = false
            let lower = result.lowercased()
            for prefix in prefixes where lower.hasPrefix(prefix) {
                result = String(result.dropFirst(prefix.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                stripped = true
                break
            }
        }
        return result
    }
}

// MARK: - Parser

/// Pure parsers for `git worktree list --porcelain -z` and local branch ref listings.
nonisolated enum GitWorktreeParser {
    private static let headsPrefix = "refs/heads/"

    static func canonicalPath(for url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }

    /// Parses `git worktree list --porcelain -z` output (NUL-separated fields, `\0\0` record
    /// separators). Marks the first non-bare entry `isMain = true` per `git-worktree(1)`.
    static func parsePorcelainZ(_ output: String) -> [GitWorktree] {
        guard !output.isEmpty else { return [] }

        let fields = output.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
        var results: [GitWorktree] = []
        var hasAssignedMain = false

        var currentPath: String?
        var headCommit: String?
        var branch: String?
        var isDetached = false
        var isBare = false
        var isLocked = false
        var lockReason: String?
        var isPrunable = false
        var pruneReason: String?

        func flushRecord() {
            guard let path = currentPath, !path.isEmpty else {
                currentPath = nil
                headCommit = nil
                branch = nil
                isDetached = false
                isBare = false
                isLocked = false
                lockReason = nil
                isPrunable = false
                pruneReason = nil
                return
            }

            let url = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
            let isMain: Bool
            if !isBare && !hasAssignedMain {
                isMain = true
                hasAssignedMain = true
            } else {
                isMain = false
            }

            results.append(
                GitWorktree(
                    id: canonicalPath(for: url),
                    url: url,
                    headCommit: headCommit,
                    branch: branch,
                    isDetached: isDetached,
                    isBare: isBare,
                    isMain: isMain,
                    isLocked: isLocked,
                    lockReason: lockReason,
                    isPrunable: isPrunable,
                    pruneReason: pruneReason
                )
            )

            currentPath = nil
            headCommit = nil
            branch = nil
            isDetached = false
            isBare = false
            isLocked = false
            lockReason = nil
            isPrunable = false
            pruneReason = nil
        }

        for field in fields {
            if field.isEmpty {
                flushRecord()
                continue
            }

            if field.hasPrefix("worktree ") {
                if currentPath != nil {
                    flushRecord()
                }
                currentPath = String(field.dropFirst("worktree ".count))
            } else if field.hasPrefix("HEAD ") {
                headCommit = String(field.dropFirst("HEAD ".count))
            } else if field.hasPrefix("branch ") {
                let rawRef = String(field.dropFirst("branch ".count))
                if rawRef.hasPrefix(headsPrefix) {
                    branch = String(rawRef.dropFirst(headsPrefix.count))
                } else {
                    branch = rawRef
                }
            } else if field == "detached" {
                isDetached = true
            } else if field == "bare" {
                isBare = true
            } else if field == "locked" {
                isLocked = true
                lockReason = nil
            } else if field.hasPrefix("locked ") {
                isLocked = true
                let reason = String(field.dropFirst("locked ".count))
                lockReason = reason.isEmpty ? nil : reason
            } else if field == "prunable" {
                isPrunable = true
                pruneReason = nil
            } else if field.hasPrefix("prunable ") {
                isPrunable = true
                let reason = String(field.dropFirst("prunable ".count))
                pruneReason = reason.isEmpty ? nil : reason
            }
        }

        if currentPath != nil {
            flushRecord()
        }

        return results
    }

    /// Parses newline-delimited `git for-each-ref --format=%(refname:short) refs/heads` output,
    /// trimmed, deduplicated, and sorted alphabetically.
    static func parseBranchList(_ output: String) -> [String] {
        guard !output.isEmpty else { return [] }
        let unique = Set(
            output
                .split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        )
        return unique.sorted()
    }
}

// MARK: - Validator

/// Pure validation and destination-path suggestion helpers for Git worktree creation.
nonisolated enum GitWorktreeValidator {
    private static let forbiddenRefCharacters: Set<Character> = ["~", "^", ":", "?", "*", "[", "\\"]

    /// Validates a Git branch name according to `git-check-ref-format(1)` rules and flag-injection
    /// safety. Returns an error message string, or `nil` if valid.
    static func validateBranchName(_ raw: String) -> String? {
        guard !raw.isEmpty else {
            return "Branch name cannot be empty."
        }
        if raw.hasPrefix("-") {
            return "Branch name cannot start with '-'."
        }
        for scalar in raw.unicodeScalars {
            if scalar.value == 0 || scalar.value < 0x20 || scalar.value == 0x7F
                || CharacterSet.whitespacesAndNewlines.contains(scalar)
            {
                return "Branch name cannot contain whitespace or control characters."
            }
        }
        if raw == "@" {
            return "Branch name cannot be '@'."
        }
        if raw.contains("..") || raw.contains("@{") {
            return "Branch name cannot contain '..' or '@{'."
        }
        if raw.contains(where: { forbiddenRefCharacters.contains($0) }) {
            return "Branch name contains invalid characters (~ ^ : ? * [ \\)."
        }
        if raw.hasPrefix("/") || raw.hasSuffix("/") || raw.contains("//") {
            return "Branch name cannot start or end with '/' or contain '//'."
        }
        if raw.hasSuffix(".") {
            return "Branch name cannot end with '.'."
        }

        let components = raw.split(separator: "/", omittingEmptySubsequences: false)
        for component in components {
            if component.isEmpty || component.hasPrefix(".") || component.hasSuffix(".lock") {
                return "Branch name cannot have empty, dot-prefixed, or '.lock' components."
            }
        }

        return nil
    }

    /// Computes a sibling destination URL `<parent>/<repoName>-<sanitizedBranch>` by replacing
    /// `/` and non-alphanumeric runs with `-`.
    static func suggestedDestinationURL(mainWorktreeURL: URL, branchName: String) -> URL {
        let standardizedMain = mainWorktreeURL.standardizedFileURL
        let parent = standardizedMain.deletingLastPathComponent()
        let repoName = standardizedMain.lastPathComponent

        var sanitized = ""
        var lastWasDash = false
        for scalar in branchName.unicodeScalars {
            let isAsciiAlnum =
                (scalar.value >= 0x30 && scalar.value <= 0x39)
                || (scalar.value >= 0x41 && scalar.value <= 0x5A)
                || (scalar.value >= 0x61 && scalar.value <= 0x7A)
            if isAsciiAlnum {
                sanitized.unicodeScalars.append(scalar)
                lastWasDash = false
            } else if !lastWasDash {
                sanitized.append("-")
                lastWasDash = true
            }
        }
        let trimmed = sanitized.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let suffix = trimmed.isEmpty ? "worktree" : trimmed
        return parent.appendingPathComponent("\(repoName)-\(suffix)", isDirectory: true)
    }

    /// Validates a target worktree destination URL before running `git worktree add`.
    /// Returns an error message string, or `nil` if valid.
    static func validateDestinationURL(
        _ url: URL,
        fileManager: FileManager = .default
    ) -> String? {
        let standardized = url.standardizedFileURL
        let path = standardized.path
        guard !path.isEmpty, path != "/" else {
            return "Destination path cannot be empty or root."
        }
        if standardized.pathComponents.contains(".git") {
            return "Destination cannot be inside a .git directory."
        }
        if fileManager.fileExists(atPath: path) {
            return "Destination path already exists."
        }

        let parentPath = standardized.deletingLastPathComponent().path
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: parentPath, isDirectory: &isDirectory),
            isDirectory.boolValue
        else {
            return "Parent directory does not exist."
        }

        return nil
    }
}

// MARK: - Matcher

/// Pure filter/matcher for searching Git worktrees by branch, folder name, or path.
nonisolated enum GitWorktreeMatcher {
    static func filter(_ worktrees: [GitWorktree], query: String) -> [GitWorktree] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else {
            return worktrees.filter(\.isMain) + worktrees.filter { !$0.isMain }
        }

        var scored: [(score: Int, isMain: Bool, index: Int, worktree: GitWorktree)] = []
        for (index, worktree) in worktrees.enumerated() {
            if let matchScore = score(worktree, needle: needle) {
                scored.append((matchScore, worktree.isMain, index, worktree))
            }
        }

        scored.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score < rhs.score }
            if lhs.isMain != rhs.isMain { return lhs.isMain }
            return lhs.index < rhs.index
        }
        return scored.map(\.worktree)
    }

    private static func score(_ worktree: GitWorktree, needle: String) -> Int? {
        let branch = worktree.branchDisplayLabel.lowercased()
        let folder = worktree.folderName.lowercased()
        let path = worktree.url.path.lowercased()

        if branch == needle || folder == needle { return 0 }
        if branch.hasPrefix(needle) || folder.hasPrefix(needle) { return 1 }
        if branch.contains(needle) || folder.contains(needle) { return 2 }
        if path.contains(needle) { return 3 }
        if isSubsequence(needle, of: branch) || isSubsequence(needle, of: folder) { return 4 }
        if isSubsequence(needle, of: path) { return 5 }
        return nil
    }

    private static func isSubsequence(_ needle: String, of haystack: String) -> Bool {
        var remaining = needle[...]
        for character in haystack {
            guard let first = remaining.first else { return true }
            if character == first {
                remaining = remaining.dropFirst()
            }
        }
        return remaining.isEmpty
    }
}
