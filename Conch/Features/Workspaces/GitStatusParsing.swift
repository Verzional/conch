import Darwin
import Foundation

// MARK: - Errors & Path Filtering

nonisolated enum WorkspaceGitError: Error, Equatable, Sendable {
    case invalidPath(String)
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

// MARK: - Git Output Parser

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

            let status: WorkspaceGitFile.Status =
                switch y {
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

// MARK: - Untracked File Line Counter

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
