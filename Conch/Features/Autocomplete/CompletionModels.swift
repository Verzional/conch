import Foundation

/// Scope filter for `⌃R` reverse fuzzy command history search.
nonisolated enum HistorySearchScope: String, Equatable, Sendable {
    case all
    case workspace
}

/// Ranked command history candidate returned by `CompletionEngine.searchHistory`.
nonisolated struct HistorySearchResult: Identifiable, Equatable, Sendable {
    var id: String { command }
    let command: String
    let isCurrentWorkspace: Bool
    let score: Int
}

nonisolated enum CompletionKind: String, Codable, Equatable, Sendable {
    case command
    case subcommand
    case flag
    case directory
    case file
    case history
    case script
    case branch

    var symbolName: String {
        switch self {
        case .command: "terminal"
        case .subcommand: "arrow.turn.down.right"
        case .flag: "flag"
        case .directory: "folder"
        case .file: "doc"
        case .history: "clock.arrow.circlepath"
        case .script: "play"
        case .branch: "arrow.triangle.branch"
        }
    }

    var categoryTag: String {
        switch self {
        case .command: "cmd"
        case .subcommand: "sub"
        case .flag: "flag"
        case .directory: "dir"
        case .file: "file"
        case .history: "hist"
        case .script: "script"
        case .branch: "branch"
        }
    }
}

nonisolated struct CompletionReplacement: Equatable, Sendable {
    let range: Range<String.Index>
    let insertionText: String
    let appendTrailingSpace: Bool
}

nonisolated struct CompletionItem: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let subtitle: String?
    let kind: CompletionKind
    let insertText: String
    let replacesEntireLine: Bool
    let appendSpaceOnAccept: Bool
    let score: Int

    init(
        id: String? = nil,
        title: String,
        subtitle: String? = nil,
        kind: CompletionKind,
        insertText: String,
        replacesEntireLine: Bool = false,
        appendSpaceOnAccept: Bool = true,
        score: Int
    ) {
        self.id = id ?? "\(kind.rawValue):\(insertText)"
        self.title = title
        self.subtitle = subtitle
        self.kind = kind
        self.insertText = insertText
        self.replacesEntireLine = replacesEntireLine
        self.appendSpaceOnAccept = appendSpaceOnAccept
        self.score = score
    }
}

nonisolated struct CommandTokenContext: Equatable, Sendable {
    let tokens: [String]
    let activeToken: String
    let activeTokenRange: Range<String.Index>
    let tokenIndex: Int
    let isEmpty: Bool
}

/// Shell-aware tokenizer and completion-application helper (cursor assumed at end of line).
nonisolated enum CommandTokenizer {
    static func parse(_ input: String) -> CommandTokenContext {
        if input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return CommandTokenContext(
                tokens: [],
                activeToken: "",
                activeTokenRange: input.endIndex..<input.endIndex,
                tokenIndex: 0,
                isEmpty: true
            )
        }

        var tokens: [String] = []
        var ranges: [Range<String.Index>] = []

        var current = ""
        var currentStart: String.Index?
        var inSingleQuote = false
        var inDoubleQuote = false
        var escaped = false

        var index = input.startIndex
        while index < input.endIndex {
            let ch = input[index]

            if escaped {
                if currentStart == nil { currentStart = index }
                current.append(ch)
                escaped = false
                index = input.index(after: index)
                continue
            }

            if ch == "\\" && !inSingleQuote {
                if currentStart == nil { currentStart = index }
                escaped = true
                index = input.index(after: index)
                continue
            }

            if ch == "'" && !inDoubleQuote {
                if currentStart == nil { currentStart = index }
                inSingleQuote.toggle()
                index = input.index(after: index)
                continue
            }

            if ch == "\"" && !inSingleQuote {
                if currentStart == nil { currentStart = index }
                inDoubleQuote.toggle()
                index = input.index(after: index)
                continue
            }

            if ch.isWhitespace && !inSingleQuote && !inDoubleQuote {
                if let start = currentStart {
                    tokens.append(current)
                    ranges.append(start..<index)
                    current = ""
                    currentStart = nil
                }
                index = input.index(after: index)
                continue
            }

            if currentStart == nil { currentStart = index }
            current.append(ch)
            index = input.index(after: index)
        }

        if escaped {
            // Trailing solitary backslash stays part of the active token.
            current.append("\\")
        }

        if let start = currentStart {
            tokens.append(current)
            ranges.append(start..<input.endIndex)
            let tokenIndex = max(0, tokens.count - 1)
            return CommandTokenContext(
                tokens: tokens,
                activeToken: tokens[tokenIndex],
                activeTokenRange: ranges[tokenIndex],
                tokenIndex: tokenIndex,
                isEmpty: false
            )
        }

        // Input ended with unescaped whitespace -> starting a fresh token at the end.
        return CommandTokenContext(
            tokens: tokens,
            activeToken: "",
            activeTokenRange: input.endIndex..<input.endIndex,
            tokenIndex: tokens.count,
            isEmpty: false
        )
    }

    static func replacement(
        for item: CompletionItem,
        in input: String
    ) -> CompletionReplacement {
        if item.replacesEntireLine {
            return CompletionReplacement(
                range: input.startIndex..<input.endIndex,
                insertionText: item.insertText,
                appendTrailingSpace: false
            )
        }

        let context = parse(input)
        let rawTokenSlice = String(input[context.activeTokenRange])
        let isQuoted = rawTokenSlice.hasPrefix("\"") || rawTokenSlice.hasPrefix("'")
        let insertionText: String
        if (item.kind == .file || item.kind == .directory) && !isQuoted {
            insertionText = escapePathIfNeeded(item.insertText)
        } else {
            insertionText = item.insertText
        }

        let shouldAppendSpace = item.appendSpaceOnAccept && !insertionText.hasSuffix("/")
        return CompletionReplacement(
            range: context.activeTokenRange,
            insertionText: insertionText,
            appendTrailingSpace: shouldAppendSpace
        )
    }

    static func applying(_ item: CompletionItem, to input: String) -> String {
        let rep = replacement(for: item, in: input)
        var result = input
        let suffix = rep.appendTrailingSpace ? " " : ""
        result.replaceSubrange(rep.range, with: rep.insertionText + suffix)
        return result
    }

    static func escapePathIfNeeded(_ rawPath: String) -> String {
        guard !rawPath.isEmpty else { return rawPath }
        var escaped = ""
        escaped.reserveCapacity(rawPath.count)
        for ch in rawPath {
            if ch == " " || ch == "\t" || ch == "(" || ch == ")" || ch == "'" || ch == "\"" {
                escaped.append("\\")
            }
            escaped.append(ch)
        }
        return escaped
    }
}

// MARK: - Bundled Command Spec Schema

nonisolated enum ArgGeneratorKind: String, Codable, Equatable, Sendable {
    case path
    case directory
    case gitBranch
    case packageScript
}

nonisolated struct FlagSpec: Codable, Equatable, Sendable {
    let names: [String]
    let description: String
    let args: [ArgGeneratorKind]?
}

nonisolated struct SubcommandSpec: Codable, Equatable, Sendable {
    let name: String
    let description: String
    let subcommands: [SubcommandSpec]?
    let options: [FlagSpec]?
    let args: [ArgGeneratorKind]?
}

nonisolated struct CommandSpec: Codable, Equatable, Sendable {
    let name: String
    let aliases: [String]?
    let description: String
    let subcommands: [SubcommandSpec]?
    let options: [FlagSpec]?
    let args: [ArgGeneratorKind]?
}
