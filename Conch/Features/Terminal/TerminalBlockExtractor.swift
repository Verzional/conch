import Foundation

nonisolated enum BlockCopyMode: Equatable, Sendable {
    case output
    case command
    case all
}

nonisolated struct CommandBlock: Equatable, Sendable {
    let command: String
    let output: String

    func formattedText(for mode: BlockCopyMode) -> String {
        TerminalBlockExtractor.format(command: command, output: output, mode: mode)
    }
}

nonisolated struct IndexedCommandBlock: Equatable, Sendable {
    let command: String
    let output: String
    let promptStartRow: Int
    let commandRow: Int
    let endRow: Int
    let isTruncatedAtTop: Bool

    func formattedText(for mode: BlockCopyMode) -> String {
        TerminalBlockExtractor.format(command: command, output: output, mode: mode)
    }
}

/// Extracts command blocks and clean outputs (without prompt chrome) from a terminal transcript.
nonisolated enum TerminalBlockExtractor {
    private static let promptSigils: [Character] = ["$", "%", "❯", "›", "➜", "#", "λ"]

    private struct PromptMatch {
        let promptStartRow: Int
        let commandRow: Int
        let command: String
    }

    static func format(command: String, output: String, mode: BlockCopyMode) -> String {
        switch mode {
        case .command:
            return command
        case .output:
            return output
        case .all:
            if command.isEmpty { return output }
            if output.isEmpty { return "$ \(command)" }
            return "$ \(command)\n\(output)"
        }
    }

    static func extractLatestBlock(from transcript: String) -> CommandBlock? {
        guard let latest = extractBlocks(from: transcript).last(where: { !$0.isTruncatedAtTop })
        else {
            return nil
        }
        return CommandBlock(command: latest.command, output: latest.output)
    }

    /// Normalizes viewport text (e.g., from `write_screen_file:open`) into an array of lines
    /// indexed 1:1 with top-down Ghostty viewport rows `0..<expectedRowCount`.
    ///
    /// - When `rawText` has a trailing newline producing `expectedRowCount + 1` split components,
    ///   drops that single trailing empty component.
    /// - When `rawText` has fewer than `expectedRowCount` lines:
    ///   - If `alignToBottomIfTrimmed` is `true` and leading blank rows were stripped (first line
    ///     is non-empty), pads blank rows at the top (leaving `trailingBlankRows` below if space
    ///     permits) so bottom-anchored lines stay aligned with their live viewport rows.
    ///   - Otherwise pads blank rows at the bottom.
    static func normalizeViewportLines(
        _ rawText: String,
        expectedRowCount: Int,
        alignToBottomIfTrimmed: Bool = false,
        trailingBlankRows: Int = 0
    ) -> [String] {
        let normalized =
            rawText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        var lines = normalized.components(separatedBy: "\n").map(trimTrailingWhitespace)
        guard expectedRowCount > 0 else { return lines }

        if lines.count == expectedRowCount + 1, lines.last?.isEmpty == true {
            lines.removeLast()
        } else if lines.count > expectedRowCount {
            // Drop excess trailing empty lines produced by terminal dump terminators first.
            while lines.count > expectedRowCount, lines.last?.isEmpty == true {
                lines.removeLast()
            }
            if lines.count > expectedRowCount {
                lines = Array(lines.prefix(expectedRowCount))
            }
        }

        guard lines.count < expectedRowCount else { return lines }

        let missing = expectedRowCount - lines.count
        if alignToBottomIfTrimmed, let first = lines.first, !first.isEmpty {
            let bottomPad = min(max(0, trailingBlankRows), missing)
            let topPad = missing - bottomPad
            return Array(repeating: "", count: topPad)
                + lines
                + Array(repeating: "", count: bottomPad)
        }

        return lines + Array(repeating: "", count: missing)
    }

    static func extractBlocks(from transcript: String) -> [IndexedCommandBlock] {
        let normalized =
            transcript
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let lines = normalized.components(separatedBy: "\n").map(trimTrailingWhitespace)
        return extractBlocks(fromViewportLines: lines)
    }

    static func extractBlocks(fromViewportLines rawLines: [String]) -> [IndexedCommandBlock] {
        let lines = rawLines.map(trimTrailingWhitespace)
        guard let lastNonEmptyIndex = lines.lastIndex(where: { !$0.isEmpty }) else {
            return []
        }

        // Determine if the final non-empty line is an active (empty) prompt waiting for input.
        var activePromptStartRow: Int?
        var expectedSigil: Character?

        if let bottomSigil = activePromptSigil(in: lines[lastNonEmptyIndex]) {
            expectedSigil = bottomSigil
            var startRow = lastNonEmptyIndex

            let bottomTrimmed = lines[lastNonEmptyIndex].trimmingCharacters(in: .whitespaces)
            if bottomTrimmed.count <= 2 && startRow > 0 {
                let headerIndex = startRow - 1
                if looksLikeMultilinePromptHeader(lines[headerIndex]) {
                    startRow = headerIndex
                }
            }
            activePromptStartRow = startRow
        }

        let scanLimit = activePromptStartRow ?? (lastNonEmptyIndex + 1)

        // Conch's bundled zsh integration suppresses the idle bottom prompt and prints
        // single-line `❯ <command>` headers before each command. When no active bottom
        // prompt is present, infer `❯` as the expected sigil so `#`/`$` lines inside
        // command output never false-split blocks and preceding path outputs (like `pwd`)
        // are never misclassified as multiline prompt headers.
        let isConchHeaderMode: Bool
        if expectedSigil == nil,
            lines[0..<scanLimit].contains(where: isConchCommandHeader)
        {
            expectedSigil = "❯"
            isConchHeaderMode = true
        } else {
            isConchHeaderMode = false
        }

        var matches: [PromptMatch] = []

        for row in 0..<scanLimit {
            guard
                let command = parseCommandPrompt(
                    lines[row],
                    requiredSigil: expectedSigil
                )
            else {
                continue
            }

            let previousBoundary = matches.last?.commandRow ?? -1
            var promptStartRow = row
            let trimmed = lines[row].trimmingCharacters(in: .whitespaces)
            if !isConchHeaderMode,
                row - 1 > previousBoundary,
                let first = trimmed.first,
                promptSigils.contains(first),
                looksLikeMultilinePromptHeader(lines[row - 1])
            {
                promptStartRow = row - 1
            }

            matches.append(
                PromptMatch(
                    promptStartRow: promptStartRow,
                    commandRow: row,
                    command: command
                )
            )
        }

        // Require at least one detected prompt (command or active bottom prompt) so TUI screens
        // without shell prompts never produce false blocks.
        guard !matches.isEmpty || activePromptStartRow != nil else {
            return []
        }

        var blocks: [IndexedCommandBlock] = []

        // Leading truncated block (output whose command prompt scrolled off the top of the viewport).
        let firstBoundaryRow = matches.first?.promptStartRow ?? activePromptStartRow ?? 0
        if firstBoundaryRow > 0 {
            let leadingSlice = lines[0..<firstBoundaryRow]
            if let firstNonEmpty = leadingSlice.firstIndex(where: { !$0.isEmpty }),
                let lastNonEmpty = leadingSlice.lastIndex(where: { !$0.isEmpty })
            {
                let output = Array(lines[firstNonEmpty...lastNonEmpty]).joined(separator: "\n")
                blocks.append(
                    IndexedCommandBlock(
                        command: "",
                        output: output,
                        promptStartRow: firstNonEmpty,
                        commandRow: firstNonEmpty,
                        endRow: lastNonEmpty,
                        isTruncatedAtTop: true
                    )
                )
            }
        }

        for index in matches.indices {
            let match = matches[index]
            let blockEndExclusive =
                (index + 1 < matches.count) ? matches[index + 1].promptStartRow : scanLimit

            var outputLines: [String] = []
            let outputStart = match.commandRow + 1
            if outputStart < blockEndExclusive {
                outputLines = Array(lines[outputStart..<blockEndExclusive])
                while let first = outputLines.first, first.isEmpty {
                    outputLines.removeFirst()
                }
                while let last = outputLines.last, last.isEmpty {
                    outputLines.removeLast()
                }
            }

            let endRow =
                lines[match.commandRow..<blockEndExclusive].lastIndex(where: { !$0.isEmpty })
                ?? match.commandRow

            blocks.append(
                IndexedCommandBlock(
                    command: match.command,
                    output: outputLines.joined(separator: "\n"),
                    promptStartRow: match.promptStartRow,
                    commandRow: match.commandRow,
                    endRow: endRow,
                    isTruncatedAtTop: false
                )
            )
        }

        return blocks
    }

    static func block(
        atViewportRow row: Int,
        in blocks: [IndexedCommandBlock]
    ) -> IndexedCommandBlock? {
        blocks.first { row >= $0.promptStartRow && row <= $0.endRow }
    }

    /// Matches a viewport-scoped block (possibly clipped at top or bottom) against full-scrollback blocks.
    static func matchFullBlock(
        for target: IndexedCommandBlock,
        in fullBlocks: [IndexedCommandBlock]
    ) -> IndexedCommandBlock? {
        let candidates = Array(fullBlocks.reversed())

        if !target.isTruncatedAtTop && !target.command.isEmpty {
            if let exact = candidates.first(where: {
                $0.command == target.command && $0.output == target.output
            }) {
                return exact
            }
            if !target.output.isEmpty,
                let overlap = candidates.first(where: {
                    $0.command == target.command
                        && ($0.output.hasPrefix(target.output)
                            || $0.output.hasSuffix(target.output)
                            || $0.output.contains(target.output))
                })
            {
                return overlap
            }
            return candidates.first(where: { $0.command == target.command })
        }

        if target.isTruncatedAtTop && !target.output.isEmpty {
            if let exact = candidates.first(where: { $0.output == target.output }) {
                return exact
            }
            if let suffix = candidates.first(where: { $0.output.hasSuffix(target.output) }) {
                return suffix
            }
            if let contains = candidates.first(where: { $0.output.contains(target.output) }) {
                return contains
            }
        }

        return nil
    }

    // MARK: - Prompt Detection

    /// Returns true if `line` matches Conch's bundled `❯ <command>` header printed at column 0.
    private static func isConchCommandHeader(_ line: String) -> Bool {
        guard line.hasPrefix("❯ ") else { return false }
        return !line.dropFirst(2).trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Returns the prompt sigil if `line` is an empty/active prompt with no command typed after it.
    private static func activePromptSigil(in line: String) -> Character? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard let last = trimmed.last, promptSigils.contains(last) else { return nil }
        return last
    }

    /// Parses a prompt line containing a command (e.g., `~/project [main] $ git status` -> `"git status"`).
    private static func parseCommandPrompt(_ line: String, requiredSigil: Character?) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }

        let sigilsToCheck: [Character] =
            if let requiredSigil {
                [requiredSigil]
            } else {
                promptSigils
            }

        for sigil in sigilsToCheck {
            if trimmed.first == sigil {
                let after = trimmed.dropFirst()
                if after.first == " " {
                    let cmd = after.trimmingCharacters(in: .whitespaces)
                    if !cmd.isEmpty { return cmd }
                }
            }

            let marker = " \(sigil) "
            if let range = trimmed.range(of: marker) {
                let prefix = trimmed[..<range.lowerBound]
                let command = trimmed[range.upperBound...].trimmingCharacters(in: .whitespaces)
                if !command.isEmpty && looksLikePromptPrefix(String(prefix)) {
                    return command
                }
            }
        }
        return nil
    }

    private static func looksLikePromptPrefix(_ prefix: String) -> Bool {
        guard prefix.count <= 90 else { return false }
        if prefix.contains("~") || prefix.contains("/") || prefix.contains("@")
            || prefix.contains("[") || prefix.contains("(") || prefix.contains("➜")
        {
            return true
        }
        return !prefix.contains(" ")
    }

    private static func looksLikeMultilinePromptHeader(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed.count <= 120 else { return false }
        return trimmed.hasPrefix("~") || trimmed.hasPrefix("/")
            || trimmed.contains(" on ") || trimmed.contains(" via ")
    }

    private static func trimTrailingWhitespace(_ line: String) -> String {
        var slice = Substring(line)
        while let last = slice.last, last == " " || last == "\t" {
            slice = slice.dropLast()
        }
        return String(slice)
    }
}
