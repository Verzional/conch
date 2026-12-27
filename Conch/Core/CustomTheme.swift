import Foundation

// MARK: - Custom Theme Model

/// User-provided Ghostty- or Kitty-compatible terminal color theme loaded from
/// `~/.config/conch/themes/`.
nonisolated struct CustomTheme: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let displayName: String
    let background: String
    let foreground: String
    let cursor: String
    let selectionBackground: String
    let selectionForeground: String?
    let ansi: [String]
    let isLight: Bool

    init(
        id: String,
        displayName: String? = nil,
        background: String,
        foreground: String,
        cursor: String,
        selectionBackground: String,
        selectionForeground: String? = nil,
        ansi: [String],
        isLight: Bool? = nil
    ) {
        let normalizedBG = Self.normalizeHex(background) ?? "#161520"
        let normalizedFG = Self.normalizeHex(foreground) ?? "#E6E4F0"
        let resolvedIsLight = isLight ?? Self.isLightColor(hex: normalizedBG)
        let fallbackANSI = resolvedIsLight ? Self.conchPearlANSI : Self.conchAbyssANSI

        var resolvedANSI: [String] = []
        resolvedANSI.reserveCapacity(16)
        for index in 0..<16 {
            if ansi.indices.contains(index), let normalized = Self.normalizeHex(ansi[index]) {
                resolvedANSI.append(normalized)
            } else {
                resolvedANSI.append(fallbackANSI[index])
            }
        }

        self.id = id
        self.displayName = displayName ?? id
        self.background = normalizedBG
        self.foreground = normalizedFG
        self.cursor = Self.normalizeHex(cursor) ?? normalizedFG
        self.selectionBackground =
            Self.normalizeHex(selectionBackground)
            ?? Self.blendedHex(
                from: normalizedBG,
                to: normalizedFG,
                fraction: resolvedIsLight ? 0.15 : 0.18
            )
        self.selectionForeground = selectionForeground.flatMap(Self.normalizeHex)
        self.ansi = resolvedANSI
        self.isLight = resolvedIsLight
    }

    // MARK: - Color Utilities

    static let conchAbyssANSI: [String] = [
        "#111019", "#F46A9B", "#7CE0B8", "#F2C98A", "#84A9FF", "#D79BFF", "#78D8F0", "#D0CEE0",
        "#63607A", "#FF85B3", "#98F0CD", "#FBE0AE", "#A3C0FF", "#E8B5FF", "#9AE6FA", "#F4F3FA",
    ]

    static let conchPearlANSI: [String] = [
        "#231F30", "#C43D67", "#1F7C5A", "#9E6816", "#3960B8", "#7E49B3", "#18798E", "#6A6478",
        "#7E778F", "#DB4C78", "#28916A", "#B57A1E", "#4A73CF", "#935CC9", "#208FA6", "#161520",
    ]

    static func normalizeHex(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        guard stripped.count == 6 else { return nil }
        for scalar in stripped.unicodeScalars {
            let value = scalar.value
            let isHex =
                (value >= 48 && value <= 57)
                || (value >= 65 && value <= 70)
                || (value >= 97 && value <= 102)
            if !isHex { return nil }
        }
        return "#\(stripped.uppercased())"
    }

    static func rgbComponents(fromHex hex: String) -> (red: Double, green: Double, blue: Double)? {
        guard let normalized = normalizeHex(hex) else { return nil }
        let digits = String(normalized.dropFirst())
        guard let value = UInt32(digits, radix: 16) else { return nil }
        let red = Double((value >> 16) & 0xFF) / 255.0
        let green = Double((value >> 8) & 0xFF) / 255.0
        let blue = Double(value & 0xFF) / 255.0
        return (red, green, blue)
    }

    /// WCAG 2.1 relative luminance for an sRGB hex color.
    static func relativeLuminance(hex: String) -> Double {
        guard let rgb = rgbComponents(fromHex: hex) else { return 0 }
        let r = linearizeSRGB(rgb.red)
        let g = linearizeSRGB(rgb.green)
        let b = linearizeSRGB(rgb.blue)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    static func isLightColor(hex: String) -> Bool {
        relativeLuminance(hex: hex) > 0.35
    }

    static func blendedHex(from baseHex: String, to targetHex: String, fraction: Double) -> String {
        guard let base = rgbComponents(fromHex: baseHex),
            let target = rgbComponents(fromHex: targetHex)
        else {
            return baseHex
        }
        let clamped = min(max(fraction, 0), 1)
        let r = Int(((base.red + (target.red - base.red) * clamped) * 255).rounded())
        let g = Int(((base.green + (target.green - base.green) * clamped) * 255).rounded())
        let b = Int(((base.blue + (target.blue - base.blue) * clamped) * 255).rounded())
        return String(format: "#%02X%02X%02X", min(max(r, 0), 255), min(max(g, 0), 255), min(max(b, 0), 255))
    }

    private static func linearizeSRGB(_ channel: Double) -> Double {
        channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
    }
}

// MARK: - Resolved Theme

/// Unified active theme across built-in presets and user-supplied custom themes.
nonisolated enum ResolvedConchTheme: Equatable, Hashable, Sendable {
    case builtIn(ConchThemePreset)
    case custom(CustomTheme)

    var id: String {
        switch self {
        case .builtIn(let preset): preset.rawValue
        case .custom(let theme): theme.id
        }
    }

    var displayName: String {
        switch self {
        case .builtIn(let preset): preset.displayName
        case .custom(let theme): theme.displayName
        }
    }

    var isLight: Bool {
        switch self {
        case .builtIn(let preset): preset.isLight
        case .custom(let theme): theme.isLight
        }
    }
}

// MARK: - Custom Theme Loader

nonisolated struct CustomThemeLoadResult: Equatable, Sendable {
    let themes: [CustomTheme]
    let warnings: [String]
}

/// Scans `~/.config/conch/themes/` and parses Ghostty (`key = value`, `palette = N=#hex`)
/// and Kitty (`key value`, `colorN #hex`) theme files.
nonisolated enum CustomThemeLoader {
    static let maxFileSizeBytes = 64 * 1024
    private static let strippableExtensions: Set<String> = ["theme", "conf", "toml"]

    /// Creates an empty themes directory if nothing (including a valid or dangling symlink)
    /// already exists at `directoryURL.path`. Preserves Stow / Nix / Chezmoi dotfile symlinks
    /// and never writes theme files into the directory.
    static func ensureThemesDirectoryExists(
        at directoryURL: URL,
        fileManager: FileManager = .default
    ) {
        let path = directoryURL.path
        guard !path.isEmpty else { return }
        var statBuf = stat()
        if lstat(path, &statBuf) == 0 {
            return
        }
        guard errno == ENOENT else { return }
        try? fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
    }

    static func loadAll(
        from directoryURL: URL = ConchConfig.defaultThemesDirectoryURL
    ) -> CustomThemeLoadResult {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: directoryURL.path, isDirectory: &isDir), isDir.boolValue else {
            return CustomThemeLoadResult(themes: [], warnings: [])
        }

        guard
            let entries = try? fm.contentsOfDirectory(
                at: directoryURL,
                includingPropertiesForKeys: nil,
                options: []
            )
        else {
            return CustomThemeLoadResult(themes: [], warnings: [])
        }

        let sortedEntries = entries.sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }

        var themesByID: [String: CustomTheme] = [:]
        var warnings: [String] = []

        for entryURL in sortedEntries {
            let filename = entryURL.lastPathComponent
            if filename.hasPrefix(".") {
                continue
            }

            let resolvedURL = entryURL.resolvingSymlinksInPath()
            guard
                let resourceValues = try? resolvedURL.resourceValues(
                    forKeys: [.isRegularFileKey, .isDirectoryKey, .fileSizeKey]
                )
            else {
                continue
            }

            if resourceValues.isDirectory == true || resourceValues.isRegularFile != true {
                continue
            }

            if let fileSize = resourceValues.fileSize, fileSize > maxFileSizeBytes {
                warnings.append("Skipped oversized theme file '\(filename)' (>64 KB)")
                continue
            }

            guard let data = try? Data(contentsOf: resolvedURL) else {
                warnings.append("Skipped unreadable theme file '\(filename)'")
                continue
            }

            if data.count > maxFileSizeBytes {
                warnings.append("Skipped oversized theme file '\(filename)' (>64 KB)")
                continue
            }

            guard let contents = String(data: data, encoding: .utf8) else {
                warnings.append("Skipped non-UTF-8 theme file '\(filename)'")
                continue
            }

            let themeID = canonicalThemeID(forFilename: filename)
            guard !themeID.isEmpty else { continue }

            guard let parsed = parse(contents, name: themeID) else {
                warnings.append(
                    "Skipped malformed theme file '\(filename)' (requires valid background and foreground hex colors)"
                )
                continue
            }

            if themesByID[parsed.id.lowercased()] == nil {
                themesByID[parsed.id.lowercased()] = parsed
            }
        }

        let sortedThemes = themesByID.values.sorted { lhs, rhs in
            let cmp = lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName)
            if cmp != .orderedSame {
                return cmp == .orderedAscending
            }
            return lhs.id < rhs.id
        }

        return CustomThemeLoadResult(themes: sortedThemes, warnings: warnings)
    }

    static func canonicalThemeID(forFilename filename: String) -> String {
        let nsFilename = filename as NSString
        let ext = nsFilename.pathExtension.lowercased()
        if !ext.isEmpty && strippableExtensions.contains(ext) {
            let stem = nsFilename.deletingPathExtension
            if !stem.isEmpty {
                return stem
            }
        }
        return filename
    }

    static func parse(_ contents: String, name: String) -> CustomTheme? {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return nil }

        var background: String?
        var foreground: String?
        var cursor: String?
        var selectionBackground: String?
        var selectionForeground: String?
        var ansiSlots: [Int: String] = [:]

        let normalized =
            contents
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        for rawSubstring in normalized.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawSubstring.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") {
                continue
            }

            guard let (rawKey, rawValue) = parseKeyValue(from: line) else {
                continue
            }

            let key = rawKey.lowercased()
            switch key {
            case "background":
                if let hex = parseColorToken(rawValue) {
                    background = hex
                }
            case "foreground":
                if let hex = parseColorToken(rawValue) {
                    foreground = hex
                }
            case "cursor-color", "cursor_color", "cursor":
                if let hex = parseColorToken(rawValue) {
                    cursor = hex
                }
            case "selection-background", "selection_background":
                if let hex = parseColorToken(rawValue) {
                    selectionBackground = hex
                }
            case "selection-foreground", "selection_foreground":
                if let hex = parseColorToken(rawValue) {
                    selectionForeground = hex
                }
            case "palette":
                if let (slot, hex) = parseGhosttyPaletteEntry(rawValue) {
                    ansiSlots[slot] = hex
                }
            default:
                if key.hasPrefix("color"),
                    let slot = Int(key.dropFirst("color".count)),
                    (0...15).contains(slot),
                    let hex = parseColorToken(rawValue)
                {
                    ansiSlots[slot] = hex
                }
            }
        }

        guard let background, let foreground else {
            return nil
        }

        let isLight = CustomTheme.isLightColor(hex: background)
        let fallbackANSI = isLight ? CustomTheme.conchPearlANSI : CustomTheme.conchAbyssANSI
        let resolvedANSI = (0..<16).map { ansiSlots[$0] ?? fallbackANSI[$0] }
        let resolvedSelectionBG =
            selectionBackground
            ?? CustomTheme.blendedHex(
                from: background,
                to: foreground,
                fraction: isLight ? 0.15 : 0.18
            )

        return CustomTheme(
            id: trimmedName,
            displayName: trimmedName,
            background: background,
            foreground: foreground,
            cursor: cursor ?? foreground,
            selectionBackground: resolvedSelectionBG,
            selectionForeground: selectionForeground,
            ansi: resolvedANSI,
            isLight: isLight
        )
    }

    // MARK: - Line Parsing Helpers

    private static func parseKeyValue(from line: String) -> (String, String)? {
        guard let firstDelimiter = line.firstIndex(where: { $0 == "=" || $0.isWhitespace }) else {
            return nil
        }
        let key = String(line[..<firstDelimiter]).trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { return nil }

        let remainder = line[firstDelimiter...].trimmingCharacters(in: .whitespaces)
        if remainder.hasPrefix("=") {
            let value = remainder.dropFirst().trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty else { return nil }
            return (key, value)
        } else {
            guard !remainder.isEmpty else { return nil }
            return (key, remainder)
        }
    }

    private static func parseGhosttyPaletteEntry(_ raw: String) -> (Int, String)? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        let entry: String
        if let first = trimmed.first, first == "\"" || first == "'" {
            entry = unquoteAndStripComment(trimmed)
        } else {
            entry = trimmed
        }
        guard let equalsIndex = entry.firstIndex(of: "=") else { return nil }
        let slotText = entry[..<equalsIndex].trimmingCharacters(in: .whitespaces)
        let colorPart = String(entry[entry.index(after: equalsIndex)...])
            .trimmingCharacters(in: .whitespaces)
        guard let slot = Int(slotText), (0...15).contains(slot),
            let hex = parseColorToken(colorPart)
        else {
            return nil
        }
        return (slot, hex)
    }

    private static func parseColorToken(_ raw: String) -> String? {
        let cleaned = unquoteAndStripComment(raw)
        return CustomTheme.normalizeHex(cleaned)
    }

    private static func unquoteAndStripComment(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if let first = trimmed.first, first == "\"" || first == "'" {
            var result = ""
            var index = trimmed.index(after: trimmed.startIndex)
            while index < trimmed.endIndex {
                let ch = trimmed[index]
                if ch == first {
                    break
                }
                result.append(ch)
                index = trimmed.index(after: index)
            }
            return result.trimmingCharacters(in: .whitespaces)
        }

        // Unquoted value: a `#` preceded by whitespace (and not at index 0) begins an inline comment.
        var result = ""
        var previousWasWhitespace = false
        for (offset, ch) in trimmed.enumerated() {
            if ch == "#" && offset > 0 && previousWasWhitespace {
                break
            }
            result.append(ch)
            previousWasWhitespace = ch.isWhitespace
        }
        return result.trimmingCharacters(in: .whitespaces)
    }
}
