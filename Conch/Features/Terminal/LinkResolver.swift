import Foundation

nonisolated enum ResolvedLink: Equatable, Sendable {
    case webURL(URL)
    case fileLocation(FileLocation)

    var previewText: String {
        switch self {
        case .webURL(let url):
            url.absoluteString
        case .fileLocation(let location):
            location.displayPath
        }
    }
}

nonisolated struct LinkTokenMatch: Equatable, Sendable {
    let token: String
    let columnRange: Range<Int>
}

nonisolated enum LinkResolver {
    private static let tokenBoundaryCharacters = CharacterSet.whitespacesAndNewlines
        .union(CharacterSet(charactersIn: "\"'`<>|{}"))

    private static let blockedURLSchemes: Set<String> = [
        "mailto",
        "tel",
        "javascript",
        "data",
        "vbscript",
    ]

    /// Resolves a raw URL, `file://` URI, or relative/absolute file path (with optional `:line[:col]`
    /// or `(line[,col])`) against the terminal's live working directory.
    static func resolve(
        raw: String,
        workingDirectory: URL,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> ResolvedLink? {
        let cleaned = cleanToken(raw)
        guard !cleaned.isEmpty else { return nil }

        let lower = cleaned.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            let trimmedURL = trimURLTrailingPunctuation(cleaned)
            if let url = URL(string: trimmedURL), let host = url.host, !host.isEmpty {
                return .webURL(url)
            }
            return nil
        }

        if lower.hasPrefix("file://") {
            return resolveFileSchemeURL(cleaned, fileExists: fileExists)
        }

        if lower.contains("://") {
            return nil
        }

        if let scheme = explicitURLScheme(in: cleaned),
            blockedURLSchemes.contains(scheme)
        {
            return nil
        }

        return resolveLocalFilePath(
            cleaned,
            workingDirectory: workingDirectory,
            homeDirectory: homeDirectory,
            fileExists: fileExists
        )
    }

    /// Extracts the URL or path-like token surrounding `column` (0-based character index) in `line`.
    static func extractToken(in line: String, at column: Int) -> LinkTokenMatch? {
        let chars = Array(line)
        guard column >= 0, column < chars.count else { return nil }
        guard !isBoundary(chars[column]) else { return nil }

        var start = column
        while start > 0 && !isBoundary(chars[start - 1]) {
            start -= 1
        }
        var end = column + 1
        while end < chars.count && !isBoundary(chars[end]) {
            end += 1
        }

        while start < end && isLeadingWrapper(chars[start]) {
            start += 1
        }
        while end > start && isTrailingDelimiter(chars[end - 1], in: chars[start..<end]) {
            end -= 1
        }
        guard start < end else { return nil }

        let token = String(chars[start..<end])
        return LinkTokenMatch(token: token, columnRange: start..<end)
    }

    /// Combines token extraction at a cell column with full link resolution.
    static func resolveToken(
        in line: String,
        at column: Int,
        workingDirectory: URL,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> (link: ResolvedLink, match: LinkTokenMatch)? {
        guard let match = extractToken(in: line, at: column) else { return nil }
        if let resolved = resolve(
            raw: match.token,
            workingDirectory: workingDirectory,
            homeDirectory: homeDirectory,
            fileExists: fileExists
        ) {
            return (resolved, match)
        }
        if let colonIndex = match.token.firstIndex(of: ":"),
            colonIndex > match.token.startIndex
        {
            let suffixStart = match.token.index(after: colonIndex)
            let suffix = String(match.token[suffixStart...])
            if !suffix.isEmpty,
                let resolved = resolve(
                    raw: suffix,
                    workingDirectory: workingDirectory,
                    homeDirectory: homeDirectory,
                    fileExists: fileExists
                )
            {
                let offset = match.token.distance(from: match.token.startIndex, to: suffixStart)
                let adjustedRange =
                    (match.columnRange.lowerBound + offset)..<match.columnRange.upperBound
                return (resolved, LinkTokenMatch(token: suffix, columnRange: adjustedRange))
            }
        }
        return nil
    }

    /// Splits `path:line:col`, `path:line`, `path(line,col)`, or `path(line)`.
    static func splitPathAndLocation(_ raw: String) -> (path: String, line: Int?, column: Int?) {
        var working = raw
        while working.hasSuffix(":") {
            working.removeLast()
        }

        if working.hasSuffix(")"), let openParen = working.lastIndex(of: "(") {
            let inside = working[
                working.index(after: openParen)..<working.index(before: working.endIndex)
            ]
            let parts = inside.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 1, let line = Int(parts[0]), line > 0 {
                return (String(working[..<openParen]), line, nil)
            }
            if parts.count == 2,
                let line = Int(parts[0]), line > 0,
                let column = Int(parts[1]), column > 0
            {
                return (String(working[..<openParen]), line, column)
            }
        }

        if let lastColon = working.lastIndex(of: ":") {
            let tail = String(working[working.index(after: lastColon)...])
            if let lastNumber = Int(tail), lastNumber > 0 {
                let prefix = String(working[..<lastColon])
                if let secondColon = prefix.lastIndex(of: ":") {
                    let mid = String(prefix[prefix.index(after: secondColon)...])
                    if let firstNumber = Int(mid), firstNumber > 0 {
                        let basePath = String(prefix[..<secondColon])
                        if !basePath.isEmpty {
                            return (basePath, firstNumber, lastNumber)
                        }
                    }
                }
                if !prefix.isEmpty {
                    return (prefix, lastNumber, nil)
                }
            }
        }

        return (working, nil, nil)
    }

    // MARK: - Private Parsing Helpers

    private static func resolveFileSchemeURL(
        _ raw: String,
        fileExists: (String) -> Bool
    ) -> ResolvedLink? {
        let (withoutLocation, line, column) = splitPathAndLocation(raw)
        guard let url = URL(string: withoutLocation), url.isFileURL else {
            return nil
        }
        let standardized = url.standardizedFileURL
        guard fileExists(standardized.path) else { return nil }
        return .fileLocation(FileLocation(url: standardized, line: line, column: column))
    }

    private static func resolveLocalFilePath(
        _ raw: String,
        workingDirectory: URL,
        homeDirectory: URL,
        fileExists: (String) -> Bool
    ) -> ResolvedLink? {
        let (pathPart, line, column) = splitPathAndLocation(raw)
        guard !pathPart.isEmpty else { return nil }

        let looksPathLike = pathPart.contains("/") || pathPart.contains(".") || line != nil
        guard looksPathLike else { return nil }

        var candidatePaths: [String] = [pathPart]
        if pathPart.hasPrefix("a/") || pathPart.hasPrefix("b/") {
            candidatePaths.append(String(pathPart.dropFirst(2)))
        }

        for candidate in candidatePaths {
            let resolvedURL = makeFileURL(
                from: candidate,
                workingDirectory: workingDirectory,
                homeDirectory: homeDirectory
            )
            if fileExists(resolvedURL.path) {
                return .fileLocation(FileLocation(url: resolvedURL, line: line, column: column))
            }
        }
        return nil
    }

    private static func makeFileURL(
        from path: String,
        workingDirectory: URL,
        homeDirectory: URL
    ) -> URL {
        if path == "~" {
            return homeDirectory.standardizedFileURL
        }
        if path.hasPrefix("~/") {
            let relative = String(path.dropFirst(2))
            return homeDirectory.appendingPathComponent(relative).standardizedFileURL
        }
        if path.hasPrefix("/") {
            return URL(fileURLWithPath: path).standardizedFileURL
        }
        return workingDirectory.appendingPathComponent(path).standardizedFileURL
    }

    private static func cleanToken(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while let first = text.first, isLeadingWrapper(first) {
            text.removeFirst()
        }
        while let last = text.last, isTrailingDelimiter(last, in: Array(text)[...]) {
            text.removeLast()
        }
        return text
    }

    private static func trimURLTrailingPunctuation(_ url: String) -> String {
        var result = url
        while let last = result.last {
            switch last {
            case ".", ",", ";", ":", "!", "?", "'", "\"", ">", "]":
                result.removeLast()
            case ")":
                let opens = result.filter { $0 == "(" }.count
                let closes = result.filter { $0 == ")" }.count
                if closes > opens {
                    result.removeLast()
                } else {
                    return result
                }
            default:
                return result
            }
        }
        return result
    }

    private static func explicitURLScheme(in text: String) -> String? {
        guard let colon = text.firstIndex(of: ":"), colon > text.startIndex else { return nil }
        let prefix = text[..<colon]
        guard
            prefix.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "+" || $0 == "-" || $0 == "." }
            ),
            prefix.first?.isLetter == true
        else { return nil }
        return prefix.lowercased()
    }

    private static func isBoundary(_ char: Character) -> Bool {
        char.unicodeScalars.allSatisfy { tokenBoundaryCharacters.contains($0) }
    }

    private static func isLeadingWrapper(_ char: Character) -> Bool {
        char == "(" || char == "[" || char == "\"" || char == "'" || char == "`" || char == "<"
    }

    private static func isTrailingDelimiter(_ char: Character, in slice: ArraySlice<Character>)
        -> Bool
    {
        switch char {
        case ",", ";", "\"", "'", "`", ">":
            return true
        case "]":
            let opens = slice.filter { $0 == "[" }.count
            let closes = slice.filter { $0 == "]" }.count
            return closes > opens
        case ")":
            let opens = slice.filter { $0 == "(" }.count
            let closes = slice.filter { $0 == ")" }.count
            return closes > opens
        case ".":
            return slice.count > 2
        default:
            return false
        }
    }
}
