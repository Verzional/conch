import Foundation

extension CompletionEngine {

    // MARK: - Specs Loading & Traversal

    func ensureSpecsLoaded() {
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

    func rootCommandSuggestions(query: String) -> [CompletionItem] {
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

    func specSuggestions(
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

    func historySuggestions(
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
                baseDataDir =
                    homeDirectoryURL
                    .appendingPathComponent(".local", isDirectory: true)
                    .appendingPathComponent("share", isDirectory: true)
            }
            return
                baseDataDir
                .appendingPathComponent("fish", isDirectory: true)
                .appendingPathComponent("fish_history", isDirectory: false)
        case .unsupported:
            return nil
        }
    }

    func loadHistoryEntries(for shell: SupportedShell) -> [HistoryEntry] {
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

    func packageScriptSuggestions(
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

        let parsed =
            scriptsDict
            .map { (name: $0.key, command: $0.value) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

        cachedPackageScripts = CachedPackageScripts(
            path: packageURL.path,
            fingerprint: fingerprint,
            scripts: parsed
        )
        return parsed
    }

    func gitBranchSuggestions(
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

    func filesystemSuggestions(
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
