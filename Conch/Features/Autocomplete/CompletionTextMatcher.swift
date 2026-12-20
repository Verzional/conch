import Foundation

// MARK: - Text & History Matching

/// Pure fuzzy/prefix ranking and zsh/bash/fish history decoding helpers (strictly `nonisolated`).
nonisolated enum CompletionTextMatcher {

    // MARK: Fuzzy & Prefix Scoring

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

    // MARK: Shell History Decoders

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
