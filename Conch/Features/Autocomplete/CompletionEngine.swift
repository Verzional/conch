import Foundation

// MARK: - Completion Engine

/// Off-`@MainActor` autocomplete engine merging `~/.zsh_history`, curated bundled command specs,
/// zero-subprocess dynamic generators (`package.json` scripts, `.git/refs/heads` branches),
/// and live `pwd` filesystem paths.
actor CompletionEngine {
    static let shared = CompletionEngine()

    // MARK: Internal Cache Models

    struct FileFingerprint: Equatable {
        let modificationDate: Date?
        let size: UInt64
    }

    struct HistoryEntry {
        let command: String
        let frequency: Int
        let recencyOrder: Int
    }

    struct CachedPackageScripts {
        let path: String
        let fingerprint: FileFingerprint
        let scripts: [(name: String, command: String)]
    }

    struct HistoryCacheKey: Hashable {
        let path: String
        let shell: SupportedShell
    }

    struct CachedShellHistory {
        let fingerprint: FileFingerprint?
        let entries: [HistoryEntry]
    }

    // MARK: Constants & State

    static let bundledSpecNames = [
        "git", "pnpm", "npm", "bun", "yarn", "go", "cargo", "docker", "gh", "antigravity",
    ]

    private static let directoryOnlyCommands: Set<String> = [
        "cd", "pushd", "rmdir",
    ]

    private static let pathCommands: Set<String> = [
        "ls", "ll", "la", "cat", "bat", "rm", "cp", "mv", "open", "code", "cursor",
        "vim", "nvim", "vi", "nano", "head", "tail", "less", "more", "touch", "mkdir",
        "chmod", "chown", "stat", "file", "wc", "grep", "rg", "fd", "tree", "du",
        "sh", "bash", "zsh", "node", "python", "python3", "swift",
        "zed", "subl", "antigravity", "agy",
    ]

    static let scriptExtensions: Set<String> = [
        "sh", "zsh", "bash", "py", "rb", "js", "ts", "mjs", "cjs", "command",
    ]

    let explicitHistoryFileURL: URL?
    let homeDirectoryURL: URL
    let xdgDataHomeURL: URL?
    let bundle: Bundle

    var specsLoaded = false
    var specsByName: [String: CommandSpec] = [:]
    var rootSpecList: [CommandSpec] = []

    var historyCache: [HistoryCacheKey: CachedShellHistory] = [:]

    var cachedPackageScripts: CachedPackageScripts?

    init(
        historyFileURL: URL? = nil,
        homeDirectoryURL: URL = FileManager.default.homeDirectoryForCurrentUser,
        bundle: Bundle = .main,
        xdgDataHomeURL: URL? = nil
    ) {
        self.homeDirectoryURL = homeDirectoryURL
        self.explicitHistoryFileURL = historyFileURL
        self.xdgDataHomeURL = xdgDataHomeURL
        self.bundle = bundle
    }

    // MARK: Command Suggestions

    func suggest(
        for input: String,
        workingDirectory: URL,
        sessionHistory: [String] = [],
        workspaceCommandFrequencies: [CommandFrequency] = [],
        shell: SupportedShell = .zsh,
        limit: Int = 12
    ) async -> [CompletionItem] {
        let trimmedInput = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedInput.isEmpty, limit > 0 else { return [] }

        ensureSpecsLoaded()
        let context = CommandTokenizer.parse(input)
        guard !context.isEmpty else { return [] }

        var contextualCandidates: [CompletionItem] = []

        let explicitPathShape =
            context.activeToken.contains("/")
            || context.activeToken.hasPrefix(".")
            || context.activeToken.hasPrefix("~")

        // 1. Curated command specs + dynamic generators + live pwd filesystem paths
        var activeGenerators: Set<ArgGeneratorKind> = []
        var matchedSpec = false

        if context.tokenIndex == 0 {
            if explicitPathShape {
                contextualCandidates.append(
                    contentsOf: filesystemSuggestions(
                        for: context.activeToken,
                        workingDirectory: workingDirectory,
                        directoriesOnly: false,
                        prioritizeExecutables: true
                    )
                )
            } else {
                contextualCandidates.append(
                    contentsOf: rootCommandSuggestions(query: context.activeToken)
                )
            }
        } else if let rootCommand = context.tokens.first?.lowercased() {
            if let spec = specsByName[rootCommand] {
                matchedSpec = true
                let (specItems, generators) = specSuggestions(for: spec, context: context)
                contextualCandidates.append(contentsOf: specItems)
                activeGenerators.formUnion(generators)
            }

            if Self.directoryOnlyCommands.contains(rootCommand) {
                activeGenerators.insert(.directory)
            } else if Self.pathCommands.contains(rootCommand) {
                activeGenerators.insert(.path)
            }

            // Dynamic zero-subprocess generators
            if activeGenerators.contains(.packageScript), !context.activeToken.hasPrefix("-") {
                contextualCandidates.append(
                    contentsOf: packageScriptSuggestions(
                        in: workingDirectory,
                        query: context.activeToken
                    )
                )
            }

            if activeGenerators.contains(.gitBranch), !context.activeToken.hasPrefix("-") {
                contextualCandidates.append(
                    contentsOf: gitBranchSuggestions(
                        in: workingDirectory,
                        query: context.activeToken
                    )
                )
            }

            // Live pwd filesystem paths (including empty activeToken after space for path/dir commands)
            let wantsPathArg =
                activeGenerators.contains(.path) || activeGenerators.contains(.directory)
            let fallbackPath =
                !context.activeToken.hasPrefix("-")
                && (!matchedSpec || (activeGenerators.isEmpty && !context.activeToken.isEmpty))

            if explicitPathShape || wantsPathArg || fallbackPath {
                let directoriesOnly =
                    activeGenerators.contains(.directory) && !activeGenerators.contains(.path)
                contextualCandidates.append(
                    contentsOf: filesystemSuggestions(
                        for: context.activeToken,
                        workingDirectory: workingDirectory,
                        directoriesOnly: directoriesOnly,
                        prioritizeExecutables: false
                    )
                )
            }
        }

        // 2. History suggestions (single-line prefix-only; strict prefix when drilling paths or args)
        let isPathDrilling =
            explicitPathShape
            || (context.tokenIndex >= 1 && activeGenerators.contains(.directory))
        let historyCandidates = historySuggestions(
            for: input,
            trimmedInput: trimmedInput,
            strictPrefixOnly: isPathDrilling || context.tokenIndex >= 1,
            sessionHistory: sessionHistory,
            workspaceCommandFrequencies: workspaceCommandFrequencies,
            shell: shell
        )

        let sortedContextual = deduplicateAndSort(contextualCandidates)
        let sortedHistory = deduplicateAndSort(historyCandidates)

        // 3. Merge with contextual priority:
        //    - When activeToken is a path OR tokenIndex >= 1 has contextual candidates, contextual items
        //      ALWAYS rank above history and history is capped at <= 2 (0 unrelated entries on path drill).
        //    - At tokenIndex == 0 for non-path commands, merge root specs and prefix history by score.
        if explicitPathShape || (context.tokenIndex >= 1 && !sortedContextual.isEmpty) {
            let maxHistoryCount = min(2, sortedHistory.count)
            if isPathDrilling {
                let contextualSlice = Array(sortedContextual.prefix(limit))
                let remaining = max(0, limit - contextualSlice.count)
                let historySlice = Array(sortedHistory.prefix(min(maxHistoryCount, remaining)))
                return contextualSlice + historySlice
            } else {
                let historySlice = Array(sortedHistory.prefix(maxHistoryCount))
                let contextualLimit = max(0, limit - historySlice.count)
                let contextualSlice = Array(sortedContextual.prefix(contextualLimit))
                return contextualSlice + historySlice
            }
        }

        let merged = deduplicateAndSort(sortedContextual + sortedHistory)
        return Array(merged.prefix(limit))
    }

    // MARK: Reverse Fuzzy History Search

    /// Merges session history, SQLite command history, and (in `.all` scope) cached shell history
    /// for `⌃R` reverse fuzzy history search.
    func searchHistory(
        query: String,
        scope: HistorySearchScope,
        sessionHistory: [String],
        sqlHistory: [GlobalCommandHistoryEntry],
        shell: SupportedShell = .zsh,
        limit: Int = 50
    ) async -> [HistorySearchResult] {
        guard limit > 0 else { return [] }

        let shellHistoryEntries: [HistoryEntry] =
            scope == .all ? loadHistoryEntries(for: shell) : []

        struct MergedStats {
            var totalFrequency: Int
            var workspaceFrequency: Int
            var recencyOrder: Int
            var isCurrentWorkspace: Bool
        }

        var merged: [String: MergedStats] = [:]
        merged.reserveCapacity(
            shellHistoryEntries.count + sqlHistory.count + sessionHistory.count
        )

        var maxOrder = 0

        if scope == .all {
            for entry in shellHistoryEntries {
                let cleaned = entry.command.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleaned.isEmpty, !cleaned.contains("\n"), !cleaned.contains("\r") else {
                    continue
                }
                if let existing = merged[cleaned] {
                    merged[cleaned] = MergedStats(
                        totalFrequency: existing.totalFrequency + entry.frequency,
                        workspaceFrequency: existing.workspaceFrequency,
                        recencyOrder: max(existing.recencyOrder, entry.recencyOrder),
                        isCurrentWorkspace: existing.isCurrentWorkspace
                    )
                } else {
                    merged[cleaned] = MergedStats(
                        totalFrequency: entry.frequency,
                        workspaceFrequency: 0,
                        recencyOrder: entry.recencyOrder,
                        isCurrentWorkspace: false
                    )
                }
                if entry.recencyOrder > maxOrder {
                    maxOrder = entry.recencyOrder
                }
            }
        }

        // Apply SQL history oldest -> newest so more recently executed commands get higher recencyOrder.
        let chronologicalSQL = sqlHistory.sorted { lhs, rhs in
            if lhs.lastUsedAt != rhs.lastUsedAt {
                return lhs.lastUsedAt < rhs.lastUsedAt
            }
            return lhs.command < rhs.command
        }
        for entry in chronologicalSQL {
            if scope == .workspace && entry.workspaceCount <= 0 {
                continue
            }
            let cleaned = entry.command.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty, !cleaned.contains("\n"), !cleaned.contains("\r") else {
                continue
            }
            maxOrder += 1
            let prev = merged[cleaned]
            let isWorkspace = (prev?.isCurrentWorkspace ?? false) || entry.workspaceCount > 0
            merged[cleaned] = MergedStats(
                totalFrequency: (prev?.totalFrequency ?? 0) + max(1, entry.totalCount),
                workspaceFrequency: (prev?.workspaceFrequency ?? 0) + max(0, entry.workspaceCount),
                recencyOrder: maxOrder,
                isCurrentWorkspace: isWorkspace
            )
        }

        // Session history is chronological (oldest -> newest) and belongs to the active workspace.
        for command in sessionHistory {
            let cleaned = command.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty, !cleaned.contains("\n"), !cleaned.contains("\r") else {
                continue
            }
            maxOrder += 1
            let prev = merged[cleaned]
            merged[cleaned] = MergedStats(
                totalFrequency: (prev?.totalFrequency ?? 0) + 1,
                workspaceFrequency: (prev?.workspaceFrequency ?? 0) + 1,
                recencyOrder: maxOrder,
                isCurrentWorkspace: true
            )
        }

        guard !merged.isEmpty else { return [] }

        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let totalOrder = Double(max(1, maxOrder))

        var ranked: [(result: HistorySearchResult, recencyOrder: Int)] = []
        ranked.reserveCapacity(merged.count)

        if trimmedQuery.isEmpty {
            for (command, stats) in merged {
                let recencyScore = Int((Double(stats.recencyOrder) / totalOrder) * 1000.0)
                let workspaceLift = stats.isCurrentWorkspace ? 180 : 0
                let frequencyBonus = min(40, stats.totalFrequency * 5)
                let score = recencyScore + workspaceLift + frequencyBonus
                ranked.append(
                    (
                        HistorySearchResult(
                            command: command,
                            isCurrentWorkspace: stats.isCurrentWorkspace,
                            score: score
                        ),
                        stats.recencyOrder
                    ))
            }
        } else {
            for (command, stats) in merged {
                guard
                    let fuzzyScore = CompletionTextMatcher.fuzzyHistoryScore(
                        query: trimmedQuery,
                        candidate: command
                    )
                else {
                    continue
                }
                let recencyBonus = Int((Double(stats.recencyOrder) / totalOrder) * 140.0)
                let frequencyBonus = min(70, stats.totalFrequency * 10)
                let workspaceBonus =
                    stats.isCurrentWorkspace
                    ? (120 + min(60, stats.workspaceFrequency * 15))
                    : 0
                let score = fuzzyScore + recencyBonus + frequencyBonus + workspaceBonus
                ranked.append(
                    (
                        HistorySearchResult(
                            command: command,
                            isCurrentWorkspace: stats.isCurrentWorkspace,
                            score: score
                        ),
                        stats.recencyOrder
                    ))
            }
        }

        ranked.sort { lhs, rhs in
            if lhs.result.score != rhs.result.score {
                return lhs.result.score > rhs.result.score
            }
            if lhs.recencyOrder != rhs.recencyOrder {
                return lhs.recencyOrder > rhs.recencyOrder
            }
            return lhs.result.command.localizedStandardCompare(rhs.result.command) == .orderedAscending
        }

        return ranked.prefix(limit).map(\.result)
    }

    // MARK: Ranking & Deduplication

    private func deduplicateAndSort(_ candidates: [CompletionItem]) -> [CompletionItem] {
        var bestByInsertText: [String: CompletionItem] = [:]
        bestByInsertText.reserveCapacity(candidates.count)
        for item in candidates {
            if let existing = bestByInsertText[item.insertText] {
                if item.score > existing.score {
                    bestByInsertText[item.insertText] = item
                }
            } else {
                bestByInsertText[item.insertText] = item
            }
        }

        var bestByTitle: [String: CompletionItem] = [:]
        bestByTitle.reserveCapacity(bestByInsertText.count)
        for item in bestByInsertText.values {
            let key = "\(item.kind.rawValue):\(item.title)"
            if let existing = bestByTitle[key] {
                if item.score > existing.score {
                    bestByTitle[key] = item
                }
            } else {
                bestByTitle[key] = item
            }
        }

        return bestByTitle.values.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
    }
}
