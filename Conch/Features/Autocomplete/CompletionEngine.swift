import Foundation

/// Pure fuzzy/prefix ranking and zsh-history decoding helpers (strictly `nonisolated`).
nonisolated enum CompletionTextMatcher {
    /// Scores how well `candidate` matches `query`. Returns `nil` if no match.
    /// Ranking order: prefix > word-boundary > contiguous substring > ordered fuzzy subsequence.
    static func score(query: String, candidate: String) -> Int? {
        guard !candidate.isEmpty else { return nil }
        if query.isEmpty {
            return 100
        }

        let lowerQuery = query.lowercased()
        let lowerCandidate = candidate.lowercased()

        if lowerCandidate.hasPrefix(lowerQuery) {
            let exactCaseBonus = candidate.hasPrefix(query) ? 40 : 0
            let lengthPenalty = min(120, max(0, candidate.count - query.count))
            return 900 + exactCaseBonus - lengthPenalty
        }

        if let range = lowerCandidate.range(of: lowerQuery) {
            let startOffset = lowerCandidate.distance(
                from: lowerCandidate.startIndex,
                to: range.lowerBound
            )
            let isWordBoundary: Bool
            if range.lowerBound == lowerCandidate.startIndex {
                isWordBoundary = true
            } else {
                let prev = lowerCandidate[lowerCandidate.index(before: range.lowerBound)]
                isWordBoundary = prev == "-" || prev == "_" || prev == "/" || prev == "." || prev == " "
            }

            if isWordBoundary {
                return 650 - min(120, startOffset * 4)
            }
            return 450 - min(120, startOffset * 3)
        }

        // Ordered fuzzy subsequence fallback
        var candidateIndex = lowerCandidate.startIndex
        var firstMatchOffset: Int?
        var lastMatchOffset = 0
        var currentOffset = 0

        for qChar in lowerQuery {
            var found = false
            while candidateIndex < lowerCandidate.endIndex {
                let cChar = lowerCandidate[candidateIndex]
                candidateIndex = lowerCandidate.index(after: candidateIndex)
                if cChar == qChar {
                    if firstMatchOffset == nil { firstMatchOffset = currentOffset }
                    lastMatchOffset = currentOffset
                    currentOffset += 1
                    found = true
                    break
                }
                currentOffset += 1
            }
            if !found { return nil }
        }

        let span = max(0, lastMatchOffset - (firstMatchOffset ?? 0))
        return max(50, 250 - min(150, span * 3))
    }

    /// Scores single-line history commands without fuzzy-subsequence pollution.
    /// Requires a full-line prefix match (or contiguous token-start prefix when `strictPrefixOnly` is false).
    static func historyScore(
        query: String,
        candidate: String,
        strictPrefixOnly: Bool = false
    ) -> Int? {
        guard !query.isEmpty,
            !candidate.isEmpty,
            !candidate.contains("\n"),
            !candidate.contains("\r")
        else {
            return nil
        }

        let lowerQuery = query.lowercased()
        let lowerCandidate = candidate.lowercased()

        if lowerCandidate.hasPrefix(lowerQuery) {
            let exactCaseBonus = candidate.hasPrefix(query) ? 40 : 0
            let lengthPenalty = min(120, max(0, candidate.count - query.count))
            return 900 + exactCaseBonus - lengthPenalty
        }

        guard !strictPrefixOnly,
            lowerQuery.count >= 2,
            !lowerQuery.hasPrefix(" "),
            !lowerQuery.contains("/")
        else {
            return nil
        }

        let tokenNeedle = " \(lowerQuery)"
        guard let range = lowerCandidate.range(of: tokenNeedle) else {
            return nil
        }
        let startOffset = lowerCandidate.distance(
            from: lowerCandidate.startIndex,
            to: range.lowerBound
        )
        return 580 - min(120, startOffset * 3)
    }

    /// Multi-token fuzzy matcher for `⌃R` reverse history search.
    /// Every whitespace-separated query token must match via `score(query:candidate:)`.
    static func fuzzyHistoryScore(query: String, candidate: String) -> Int? {
        guard !candidate.isEmpty,
            !candidate.contains("\n"),
            !candidate.contains("\r")
        else {
            return nil
        }

        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let tokens = trimmedQuery.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty else { return nil }

        var tokenScoreSum = 0
        for token in tokens {
            guard let tokenScore = score(query: token, candidate: candidate) else {
                return nil
            }
            tokenScoreSum += tokenScore
        }

        var combined = tokenScoreSum / tokens.count
        let lowerCandidate = candidate.lowercased()
        let lowerQuery = trimmedQuery.lowercased()

        if tokens.count > 1 {
            if lowerCandidate.hasPrefix(lowerQuery) {
                combined += 160
            } else if lowerCandidate.contains(lowerQuery) {
                combined += 100
            } else if tokensAppearInOrder(tokens.map { $0.lowercased() }, in: lowerCandidate) {
                combined += 80
            }
        }

        let lengthPenalty = min(60, max(0, candidate.count - trimmedQuery.count) / 2)
        return max(1, combined - lengthPenalty)
    }

    private static func tokensAppearInOrder(_ lowerTokens: [String], in lowerCandidate: String)
        -> Bool
    {
        var searchStart = lowerCandidate.startIndex
        for token in lowerTokens {
            if let range = lowerCandidate.range(of: token, range: searchStart..<lowerCandidate.endIndex)
            {
                searchStart = range.upperBound
            } else {
                return false
            }
        }
        return true
    }

    /// Decodes raw `~/.zsh_history` bytes, reversing zsh metafication (`0x83` + `byte ^ 0x20`),
    /// stripping extended-history `: timestamp:elapsed;` headers, and joining `\` continuations.
    static func parseZshHistory(data: Data) -> [String] {
        guard !data.isEmpty else { return [] }

        var unmeta: [UInt8] = []
        unmeta.reserveCapacity(data.count)
        var i = data.startIndex
        while i < data.endIndex {
            let byte = data[i]
            if byte == 0x83 {
                let next = data.index(after: i)
                if next < data.endIndex {
                    unmeta.append(data[next] ^ 0x20)
                    i = data.index(after: next)
                    continue
                }
            }
            unmeta.append(byte)
            i = data.index(after: i)
        }

        let decoded = String(decoding: unmeta, as: UTF8.self)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        var commands: [String] = []
        var pending = ""

        for rawLine in decoded.components(separatedBy: "\n") {
            let continued: Bool
            if hasOddTrailingBackslashes(rawLine) {
                pending.append(String(rawLine.dropLast()))
                pending.append("\n")
                continued = true
            } else {
                pending.append(rawLine)
                continued = false
            }

            if continued { continue }

            let cleaned = stripExtendedHistoryPrefix(pending)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            pending = ""

            if !cleaned.isEmpty {
                commands.append(cleaned)
            }
        }

        let tail = stripExtendedHistoryPrefix(pending)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty {
            commands.append(tail)
        }

        return commands
    }

    private static func hasOddTrailingBackslashes(_ line: String) -> Bool {
        var count = 0
        for ch in line.reversed() {
            if ch == "\\" {
                count += 1
            } else {
                break
            }
        }
        return count % 2 == 1
    }

    private static func stripExtendedHistoryPrefix(_ line: String) -> String {
        guard line.hasPrefix(": ") else { return line }
        guard let semicolon = line.firstIndex(of: ";") else { return line }
        let header = line[line.index(line.startIndex, offsetBy: 2)..<semicolon]
        let parts = header.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 2,
            !parts[0].isEmpty,
            parts[0].allSatisfy(\.isNumber),
            !parts[1].isEmpty,
            parts[1].allSatisfy(\.isNumber)
        else {
            return line
        }
        return String(line[line.index(after: semicolon)...])
    }

    /// Parses `~/.bash_history` bytes, ignoring `#<digits>` timestamp comments (`HISTTIMEFORMAT`),
    /// trimming whitespace, and skipping blank lines.
    static func parseBashHistory(data: Data) -> [String] {
        guard !data.isEmpty else { return [] }

        let decoded = String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        var commands: [String] = []
        for rawLine in decoded.components(separatedBy: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if trimmed.hasPrefix("#") {
                let rest = trimmed.dropFirst()
                if !rest.isEmpty && rest.allSatisfy(\.isASCII) && rest.allSatisfy(\.isNumber) {
                    continue
                }
            }
            commands.append(trimmed)
        }
        return commands
    }

    /// Parses Fish's YAML-like `fish_history` (`- cmd: <command>` entries, ignoring `when:`/`paths:`
    /// metadata) and unescapes `\\` -> `\` and `\n` -> newline.
    static func parseFishHistory(data: Data) -> [String] {
        guard !data.isEmpty else { return [] }

        let decoded = String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let prefix = "- cmd: "
        var commands: [String] = []
        for rawLine in decoded.components(separatedBy: "\n") {
            guard rawLine.hasPrefix(prefix) else { continue }
            let escapedPayload = rawLine.dropFirst(prefix.count)
            let unescaped = unescapeFishHistoryPayload(escapedPayload)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !unescaped.isEmpty {
                commands.append(unescaped)
            }
        }
        return commands
    }

    private static func unescapeFishHistoryPayload(_ payload: Substring) -> String {
        var result = ""
        result.reserveCapacity(payload.count)
        var i = payload.startIndex
        while i < payload.endIndex {
            let ch = payload[i]
            if ch == "\\" {
                let next = payload.index(after: i)
                if next < payload.endIndex {
                    let escapedChar = payload[next]
                    switch escapedChar {
                    case "\\":
                        result.append("\\")
                        i = payload.index(after: next)
                        continue
                    case "n":
                        result.append("\n")
                        i = payload.index(after: next)
                        continue
                    default:
                        break
                    }
                }
            }
            result.append(ch)
            i = payload.index(after: i)
        }
        return result
    }
}

/// Off-`@MainActor` autocomplete engine merging `~/.zsh_history`, curated bundled command specs,
/// zero-subprocess dynamic generators (`package.json` scripts, `.git/refs/heads` branches),
/// and live `pwd` filesystem paths.
actor CompletionEngine {
    static let shared = CompletionEngine()

    private struct FileFingerprint: Equatable {
        let modificationDate: Date?
        let size: UInt64
    }

    private struct HistoryEntry {
        let command: String
        let frequency: Int
        let recencyOrder: Int
    }

    private struct CachedPackageScripts {
        let path: String
        let fingerprint: FileFingerprint
        let scripts: [(name: String, command: String)]
    }

    private static let bundledSpecNames = [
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

    private static let scriptExtensions: Set<String> = [
        "sh", "zsh", "bash", "py", "rb", "js", "ts", "mjs", "cjs", "command",
    ]

    private struct HistoryCacheKey: Hashable {
        let path: String
        let shell: SupportedShell
    }

    private struct CachedShellHistory {
        let fingerprint: FileFingerprint?
        let entries: [HistoryEntry]
    }

    private let explicitHistoryFileURL: URL?
    private let homeDirectoryURL: URL
    private let xdgDataHomeURL: URL?
    private let bundle: Bundle

    private var specsLoaded = false
    private var specsByName: [String: CommandSpec] = [:]
    private var rootSpecList: [CommandSpec] = []

    private var historyCache: [HistoryCacheKey: CachedShellHistory] = [:]

    private var cachedPackageScripts: CachedPackageScripts?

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
                ranked.append((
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
                ranked.append((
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

    // MARK: - Specs Loading & Traversal

    private func ensureSpecsLoaded() {
        guard !specsLoaded else { return }
        specsLoaded = true

        let decoder = JSONDecoder()
        for name in Self.bundledSpecNames {
            guard let url = specResourceURL(named: name),
                let data = try? Data(contentsOf: url),
                let spec = try? decoder.decode(CommandSpec.self, from: data)
            else {
                continue
            }
            rootSpecList.append(spec)
            specsByName[spec.name.lowercased()] = spec
            for alias in spec.aliases ?? [] {
                specsByName[alias.lowercased()] = spec
            }
        }
    }

    private func specResourceURL(named name: String) -> URL? {
        bundle.url(forResource: name, withExtension: "json", subdirectory: "AutocompleteSpecs")
            ?? bundle.url(
                forResource: name,
                withExtension: "json",
                subdirectory: "Resources/AutocompleteSpecs"
            )
            ?? bundle.url(forResource: name, withExtension: "json")
    }

    private func rootCommandSuggestions(query: String) -> [CompletionItem] {
        var items: [CompletionItem] = []

        for spec in rootSpecList {
            if let base = CompletionTextMatcher.score(query: query, candidate: spec.name) {
                items.append(
                    CompletionItem(
                        title: spec.name,
                        subtitle: spec.description,
                        kind: .command,
                        insertText: spec.name,
                        appendSpaceOnAccept: true,
                        score: base + 120
                    )
                )
            }

            for alias in spec.aliases ?? [] {
                if let base = CompletionTextMatcher.score(query: query, candidate: alias) {
                    items.append(
                        CompletionItem(
                            title: alias,
                            subtitle: spec.description,
                            kind: .command,
                            insertText: alias,
                            appendSpaceOnAccept: true,
                            score: base + 110
                        )
                    )
                }
            }
        }

        return items
    }

    private func specSuggestions(
        for root: CommandSpec,
        context: CommandTokenContext
    ) -> ([CompletionItem], Set<ArgGeneratorKind>) {
        var currentSubcommands = root.subcommands ?? []
        var currentOptions = root.options ?? []
        var currentArgs = root.args ?? []

        let precedingTokens =
            context.tokenIndex > 1
            ? Array(context.tokens[1..<min(context.tokenIndex, context.tokens.count)])
            : []
        var usedFlags: Set<String> = []
        var pendingFlagArgs: [ArgGeneratorKind]?

        for token in precedingTokens {
            if token.hasPrefix("-") {
                usedFlags.insert(token)
                if let matchedFlag = currentOptions.first(where: { $0.names.contains(token) }) {
                    pendingFlagArgs = matchedFlag.args
                } else {
                    pendingFlagArgs = nil
                }
                continue
            }

            pendingFlagArgs = nil
            if let sub = currentSubcommands.first(where: {
                $0.name.caseInsensitiveCompare(token) == .orderedSame
            }) {
                currentSubcommands = sub.subcommands ?? []
                currentOptions = sub.options ?? []
                currentArgs = sub.args ?? []
            }
        }

        let query = context.activeToken
        let isTypingFlag = query.hasPrefix("-")
        var items: [CompletionItem] = []

        if !isTypingFlag {
            for sub in currentSubcommands {
                guard let base = CompletionTextMatcher.score(query: query, candidate: sub.name)
                else {
                    continue
                }
                items.append(
                    CompletionItem(
                        title: sub.name,
                        subtitle: sub.description,
                        kind: .subcommand,
                        insertText: sub.name,
                        appendSpaceOnAccept: true,
                        score: base + 180
                    )
                )
            }
        }

        for option in currentOptions {
            let alreadyUsed = option.names.contains(where: { usedFlags.contains($0) })
            guard !alreadyUsed else { continue }

            // Prefer the long flag when available, otherwise the first flag name.
            let primaryName =
                option.names.first(where: { $0.hasPrefix("--") }) ?? option.names.first ?? ""
            guard !primaryName.isEmpty else { continue }

            var bestFlagScore: Int?
            var matchedFlagName = primaryName
            for name in option.names {
                if let score = CompletionTextMatcher.score(query: query, candidate: name),
                    bestFlagScore.map({ score > $0 }) ?? true
                {
                    bestFlagScore = score
                    matchedFlagName = name
                }
            }

            guard let score = bestFlagScore else { continue }
            // Only show flags when user typed `-` or when no subcommands exist at this level.
            if !isTypingFlag && !currentSubcommands.isEmpty {
                continue
            }

            let displayTitle =
                option.names.count > 1 ? option.names.joined(separator: ", ") : matchedFlagName
            let flagBoost = isTypingFlag ? 220 : 60
            items.append(
                CompletionItem(
                    title: displayTitle,
                    subtitle: option.description,
                    kind: .flag,
                    insertText: matchedFlagName,
                    appendSpaceOnAccept: true,
                    score: score + flagBoost
                )
            )
        }

        let effectiveArgs = Set(pendingFlagArgs ?? currentArgs)
        return (items, effectiveArgs)
    }

    // MARK: - History Source

    private func historySuggestions(
        for rawInput: String,
        trimmedInput: String,
        strictPrefixOnly: Bool,
        sessionHistory: [String],
        workspaceCommandFrequencies: [CommandFrequency],
        shell: SupportedShell
    ) -> [CompletionItem] {
        let shellHistoryEntries = loadHistoryEntries(for: shell)

        var merged: [String: (frequency: Int, recencyOrder: Int, workspaceFrequency: Int)] = [:]
        merged.reserveCapacity(
            shellHistoryEntries.count + sessionHistory.count + workspaceCommandFrequencies.count
        )

        var maxOrder = 0
        for entry in shellHistoryEntries {
            guard !entry.command.contains("\n"), !entry.command.contains("\r") else { continue }
            merged[entry.command] = (entry.frequency, entry.recencyOrder, 0)
            if entry.recencyOrder > maxOrder { maxOrder = entry.recencyOrder }
        }

        for entry in workspaceCommandFrequencies {
            let cleaned = entry.command.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty, !cleaned.contains("\n"), !cleaned.contains("\r") else {
                continue
            }
            maxOrder += 1
            let prev = merged[cleaned]
            merged[cleaned] = (
                (prev?.frequency ?? 0) + entry.count,
                maxOrder,
                (prev?.workspaceFrequency ?? 0) + entry.count
            )
        }

        for command in sessionHistory {
            let cleaned = command.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty, !cleaned.contains("\n"), !cleaned.contains("\r") else {
                continue
            }
            maxOrder += 1
            let prev = merged[cleaned]
            merged[cleaned] = (
                (prev?.frequency ?? 0) + 1,
                maxOrder,
                prev?.workspaceFrequency ?? 0
            )
        }

        guard !merged.isEmpty else { return [] }

        let totalEntries = max(1, maxOrder)
        var items: [CompletionItem] = []

        for (command, stats) in merged {
            guard command != trimmedInput else { continue }
            guard
                let baseScore = CompletionTextMatcher.historyScore(
                    query: rawInput,
                    candidate: command,
                    strictPrefixOnly: strictPrefixOnly
                )
            else {
                continue
            }

            let recencyBonus = Int((Double(stats.recencyOrder) / Double(totalEntries)) * 120.0)
            let frequencyBonus = min(60, stats.frequency * 12)
            let workspaceBonus = min(140, stats.workspaceFrequency * 25)
            items.append(
                CompletionItem(
                    title: command,
                    subtitle: stats.workspaceFrequency > 0 ? "Workspace" : "History",
                    kind: .history,
                    insertText: command,
                    replacesEntireLine: true,
                    appendSpaceOnAccept: false,
                    score: baseScore + recencyBonus + frequencyBonus + workspaceBonus
                )
            )
        }

        return items
    }

    private func resolvedHistoryURL(for shell: SupportedShell) -> URL? {
        if let explicitHistoryFileURL {
            return explicitHistoryFileURL
        }
        switch shell {
        case .zsh:
            return homeDirectoryURL.appendingPathComponent(".zsh_history", isDirectory: false)
        case .bash:
            return homeDirectoryURL.appendingPathComponent(".bash_history", isDirectory: false)
        case .fish:
            let baseDataDir: URL
            if let xdgDataHomeURL {
                baseDataDir = xdgDataHomeURL
            } else if homeDirectoryURL.standardizedFileURL
                == FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL,
                let rawXDG = ProcessInfo.processInfo.environment["XDG_DATA_HOME"]?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                !rawXDG.isEmpty
            {
                baseDataDir = URL(fileURLWithPath: rawXDG, isDirectory: true)
            } else {
                baseDataDir = homeDirectoryURL
                    .appendingPathComponent(".local", isDirectory: true)
                    .appendingPathComponent("share", isDirectory: true)
            }
            return baseDataDir
                .appendingPathComponent("fish", isDirectory: true)
                .appendingPathComponent("fish_history", isDirectory: false)
        case .unsupported:
            return nil
        }
    }

    private func loadHistoryEntries(for shell: SupportedShell) -> [HistoryEntry] {
        guard let url = resolvedHistoryURL(for: shell) else {
            return []
        }

        let cacheKey = HistoryCacheKey(path: url.standardizedFileURL.path, shell: shell)
        let fingerprint = fileFingerprint(at: url)
        if let cached = historyCache[cacheKey], cached.fingerprint == fingerprint {
            return cached.entries
        }

        guard fingerprint != nil,
            let data = try? Data(contentsOf: url)
        else {
            historyCache[cacheKey] = CachedShellHistory(fingerprint: fingerprint, entries: [])
            return []
        }

        let commands: [String]
        switch shell {
        case .zsh:
            commands = CompletionTextMatcher.parseZshHistory(data: data)
        case .bash:
            commands = CompletionTextMatcher.parseBashHistory(data: data)
        case .fish:
            commands = CompletionTextMatcher.parseFishHistory(data: data)
        case .unsupported:
            commands = []
        }

        var counts: [String: (frequency: Int, lastOrder: Int)] = [:]
        counts.reserveCapacity(commands.count)

        for (index, command) in commands.enumerated() {
            let prev = counts[command]
            counts[command] = ((prev?.frequency ?? 0) + 1, index + 1)
        }

        let entries = counts.map { key, value in
            HistoryEntry(command: key, frequency: value.frequency, recencyOrder: value.lastOrder)
        }
        historyCache[cacheKey] = CachedShellHistory(fingerprint: fingerprint, entries: entries)
        return entries
    }

    // MARK: - Dynamic Generators (Zero Subprocess)

    private func packageScriptSuggestions(
        in workingDirectory: URL,
        query: String
    ) -> [CompletionItem] {
        let scripts = loadPackageScripts(in: workingDirectory)
        guard !scripts.isEmpty else { return [] }

        var items: [CompletionItem] = []
        for entry in scripts {
            guard let base = CompletionTextMatcher.score(query: query, candidate: entry.name)
            else {
                continue
            }
            items.append(
                CompletionItem(
                    title: entry.name,
                    subtitle: entry.command,
                    kind: .script,
                    insertText: entry.name,
                    appendSpaceOnAccept: true,
                    score: base + 200
                )
            )
        }
        return items
    }

    private func loadPackageScripts(in workingDirectory: URL) -> [(name: String, command: String)] {
        let packageURL = workingDirectory.appendingPathComponent("package.json", isDirectory: false)
        guard let fingerprint = fileFingerprint(at: packageURL) else {
            return []
        }

        if let cached = cachedPackageScripts,
            cached.path == packageURL.path,
            cached.fingerprint == fingerprint
        {
            return cached.scripts
        }

        guard let data = try? Data(contentsOf: packageURL),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let scriptsDict = json["scripts"] as? [String: String]
        else {
            return []
        }

        let parsed = scriptsDict
            .map { (name: $0.key, command: $0.value) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

        cachedPackageScripts = CachedPackageScripts(
            path: packageURL.path,
            fingerprint: fingerprint,
            scripts: parsed
        )
        return parsed
    }

    private func gitBranchSuggestions(
        in workingDirectory: URL,
        query: String
    ) -> [CompletionItem] {
        guard let gitDir = locateGitDirectory(startingAt: workingDirectory) else {
            return []
        }

        var branches: Set<String> = []

        // 1. Loose refs under .git/refs/heads/**
        let headsDir = gitDir.appendingPathComponent("refs/heads", isDirectory: true)
        if let enumerator = FileManager.default.enumerator(
            at: headsDir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) {
            let basePath = headsDir.standardizedFileURL.path + "/"
            for case let fileURL as URL in enumerator {
                let isRegular =
                    (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile)
                    ?? false
                guard isRegular else { continue }
                let fullPath = fileURL.standardizedFileURL.path
                if fullPath.hasPrefix(basePath) {
                    let branchName = String(fullPath.dropFirst(basePath.count))
                    if !branchName.isEmpty {
                        branches.insert(branchName)
                    }
                }
            }
        }

        // 2. Packed refs under .git/packed-refs
        let packedRefsURL = gitDir.appendingPathComponent("packed-refs", isDirectory: false)
        if let contents = try? String(contentsOf: packedRefsURL, encoding: .utf8) {
            for line in contents.split(whereSeparator: \.isNewline) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard !trimmed.isEmpty, !trimmed.hasPrefix("#"), !trimmed.hasPrefix("^") else {
                    continue
                }
                let parts = trimmed.split(maxSplits: 1, whereSeparator: \.isWhitespace)
                if parts.count == 2, parts[1].hasPrefix("refs/heads/") {
                    let branchName = String(parts[1].dropFirst("refs/heads/".count))
                    if !branchName.isEmpty {
                        branches.insert(branchName)
                    }
                }
            }
        }

        var items: [CompletionItem] = []
        for branch in branches {
            guard let base = CompletionTextMatcher.score(query: query, candidate: branch) else {
                continue
            }
            items.append(
                CompletionItem(
                    title: branch,
                    subtitle: "Local branch",
                    kind: .branch,
                    insertText: branch,
                    appendSpaceOnAccept: true,
                    score: base + 190
                )
            )
        }
        return items
    }

    private func locateGitDirectory(startingAt workingDirectory: URL) -> URL? {
        var current = workingDirectory.standardizedFileURL
        let fileManager = FileManager.default

        for _ in 0..<24 {
            let candidate = current.appendingPathComponent(".git", isDirectory: false)
            var isDir: ObjCBool = false
            if fileManager.fileExists(atPath: candidate.path, isDirectory: &isDir) {
                if isDir.boolValue {
                    return candidate
                }
                // Worktree / submodule `.git` file: `gitdir: <path>`
                if let contents = try? String(contentsOf: candidate, encoding: .utf8) {
                    for line in contents.split(whereSeparator: \.isNewline) {
                        let trimmed = line.trimmingCharacters(in: .whitespaces)
                        if trimmed.lowercased().hasPrefix("gitdir:") {
                            let rawPath = trimmed.dropFirst("gitdir:".count)
                                .trimmingCharacters(in: .whitespaces)
                            if rawPath.hasPrefix("/") {
                                return URL(fileURLWithPath: rawPath, isDirectory: true)
                            }
                            return current.appendingPathComponent(rawPath, isDirectory: true)
                                .standardizedFileURL
                        }
                    }
                }
            }

            let parent = current.deletingLastPathComponent()
            if parent.path == current.path {
                break
            }
            current = parent
        }
        return nil
    }

    // MARK: - Live Filesystem Source

    private func filesystemSuggestions(
        for activeToken: String,
        workingDirectory: URL,
        directoriesOnly: Bool,
        prioritizeExecutables: Bool
    ) -> [CompletionItem] {
        let directoryPrefix: String
        let basenameQuery: String

        if activeToken == "~" {
            directoryPrefix = "~/"
            basenameQuery = ""
        } else if let lastSlash = activeToken.lastIndex(of: "/") {
            let afterSlash = activeToken.index(after: lastSlash)
            directoryPrefix = String(activeToken[..<afterSlash])
            basenameQuery = String(activeToken[afterSlash...])
        } else {
            directoryPrefix = ""
            basenameQuery = activeToken
        }

        let searchDir: URL
        if directoryPrefix.hasPrefix("~/") {
            let relativeToHome = String(directoryPrefix.dropFirst(2))
            searchDir =
                relativeToHome.isEmpty
                ? homeDirectoryURL
                : homeDirectoryURL.appendingPathComponent(relativeToHome, isDirectory: true)
        } else if directoryPrefix.hasPrefix("/") {
            searchDir = URL(fileURLWithPath: directoryPrefix, isDirectory: true)
        } else if !directoryPrefix.isEmpty {
            searchDir = workingDirectory.appendingPathComponent(directoryPrefix, isDirectory: true)
        } else {
            searchDir = workingDirectory
        }

        let fileManager = FileManager.default
        guard
            let entries = try? fileManager.contentsOfDirectory(
                at: searchDir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: []
            )
        else {
            return []
        }

        let showDotfiles = basenameQuery.hasPrefix(".")
        var items: [CompletionItem] = []

        for entryURL in entries.prefix(400) {
            let name = entryURL.lastPathComponent
            if name == ".DS_Store" {
                continue
            }
            if name.hasPrefix(".") && !showDotfiles {
                continue
            }

            let isDirectory =
                (try? entryURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if directoriesOnly && !isDirectory {
                continue
            }

            guard let base = CompletionTextMatcher.score(query: basenameQuery, candidate: name)
            else {
                continue
            }

            let displayName = isDirectory ? "\(name)/" : name
            let insertText = "\(directoryPrefix)\(displayName)"
            let kind: CompletionKind = isDirectory ? .directory : .file
            let dirBonus = isDirectory ? 120 : 0
            let executableBonus: Int
            if !isDirectory && prioritizeExecutables {
                let ext = entryURL.pathExtension.lowercased()
                let isRunnable =
                    Self.scriptExtensions.contains(ext)
                    || fileManager.isExecutableFile(atPath: entryURL.path)
                executableBonus = isRunnable ? 40 : 0
            } else {
                executableBonus = 0
            }

            items.append(
                CompletionItem(
                    title: displayName,
                    subtitle: directoryPrefix.isEmpty ? nil : directoryPrefix,
                    kind: kind,
                    insertText: insertText,
                    appendSpaceOnAccept: !isDirectory,
                    score: base + 140 + dirBonus + executableBonus
                )
            )
        }

        return items
    }

    // MARK: - Helpers

    private func fileFingerprint(at url: URL) -> FileFingerprint? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else {
            return nil
        }
        let mtime = attrs[.modificationDate] as? Date
        let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        return FileFingerprint(modificationDate: mtime, size: size)
    }
}
