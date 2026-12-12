import Foundation

nonisolated enum ConchThemePreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case ghosttyDark = "ghostty-dark"
    case catppuccinMocha = "catppuccin-mocha"
    case tokyoNight = "tokyo-night"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .ghosttyDark: "Ghostty Dark"
        case .catppuccinMocha: "Catppuccin Mocha"
        case .tokyoNight: "Tokyo Night"
        }
    }
}

nonisolated struct ConchConfig: Equatable, Sendable {
    static let fontSizeRange: ClosedRange<Double> = 9.0...32.0
    static let fallbackFontFamily = "SF Mono"
    static let fallbackFontSize = 13.0
    static let `default` = ConchConfig()

    static let builtInDefaultPreset: [TabRecipe] = [
        TabRecipe(name: "Agent", kind: .agent, cmd: "antigravity"),
        TabRecipe(name: "Server", kind: .server, cmd: "pnpm dev"),
        TabRecipe(name: "Shell", kind: .shell, cmd: nil),
    ]

    var fontFamily: String = ConchConfig.fallbackFontFamily
    var fontSize: Double = ConchConfig.fallbackFontSize
    var theme: ConchThemePreset = .ghosttyDark
    var defaultShell: String = ""
    var externalEditor: String = "code"
    var presets: [String: [TabRecipe]] = ["default": ConchConfig.builtInDefaultPreset]

    func resolvedPreset(named rawName: String?) -> [TabRecipe]? {
        let key: String
        if let normalized = rawName?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
            !normalized.isEmpty
        {
            key = normalized
        } else {
            key = "default"
        }

        if let configured = presets[key], !configured.isEmpty {
            return configured
        }
        if key == "default" {
            return Self.builtInDefaultPreset
        }
        return nil
    }

    func resolvedTabIconSymbol(forTabName name: String) -> String? {
        let target = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !target.isEmpty else { return nil }

        var orderedPresetNames: [String] = []
        if presets["default"] != nil {
            orderedPresetNames.append("default")
        }
        orderedPresetNames.append(contentsOf: presets.keys.filter { $0 != "default" }.sorted())

        for presetName in orderedPresetNames {
            guard let recipes = presets[presetName] else { continue }
            if let matched = recipes.first(where: {
                $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == target
            }) {
                return matched.icon ?? matched.kind.symbolName
            }
        }

        if let kind = TerminalTab.Kind(rawValue: target) {
            return kind.symbolName
        }
        return nil
    }

    static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/conch/config.toml")
    }

    var normalizedDefaultShell: String? {
        let trimmed = defaultShell.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    var normalizedFontFamily: String {
        let trimmed = fontFamily.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? Self.fallbackFontFamily : trimmed
    }

    static func clampedFontSize(_ value: Double) -> Double {
        guard value.isFinite else { return fallbackFontSize }
        return min(max(value, fontSizeRange.lowerBound), fontSizeRange.upperBound)
    }

    static func parse(_ toml: String) -> ConchConfig {
        var config = ConchConfig()
        var parsedPresets: [String: [TabRecipe]] = [:]
        var sawAnyPresetSection = false
        var currentPresetName: String?
        var currentTab: PartialPresetTab?

        func flushPresetTab() {
            if let presetName = currentPresetName, let tab = currentTab?.resolved() {
                parsedPresets[presetName, default: []].append(tab)
            }
            currentTab = nil
        }

        for rawLine in toml.split(whereSeparator: \.isNewline) {
            let trimmed = TOMLLite.stripComment(String(rawLine))
                .trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }

            if trimmed.hasPrefix("[") {
                flushPresetTab()
                if let presetName = parsePresetTabsHeader(trimmed) {
                    sawAnyPresetSection = true
                    currentPresetName = presetName
                    currentTab = PartialPresetTab()
                } else {
                    currentPresetName = nil
                }
                continue
            }

            guard let (key, value) = TOMLLite.keyValue(from: trimmed) else { continue }

            if currentPresetName != nil {
                switch key {
                case "name": currentTab?.name = value
                case "kind": currentTab?.kind = value
                case "cmd": currentTab?.cmd = value
                case "icon": currentTab?.icon = value
                default: continue
                }
                continue
            }

            switch key {
            case "font_family", "font-family":
                config.fontFamily = value
            case "font_size", "font-size":
                if let size = Double(value) {
                    config.fontSize = clampedFontSize(size)
                }
            case "theme":
                config.theme = ConchThemePreset(rawValue: value.lowercased()) ?? .ghosttyDark
            case "default_shell", "default-shell":
                config.defaultShell = value
            case "external_editor", "external-editor":
                config.externalEditor = value
            default:
                continue
            }
        }

        flushPresetTab()
        if sawAnyPresetSection {
            config.presets = parsedPresets
        }
        return config
    }

    func serializedTOML() -> String {
        var output = """
            # Conch global configuration
            font_family = \(TOMLLite.quote(fontFamily))
            font_size = \(TOMLLite.format(Self.clampedFontSize(fontSize)))
            theme = \(TOMLLite.quote(theme.rawValue))
            default_shell = \(TOMLLite.quote(defaultShell))
            external_editor = \(TOMLLite.quote(externalEditor))

            """

        var orderedPresetNames: [String] = []
        if presets["default"]?.isEmpty == false {
            orderedPresetNames.append("default")
        }
        for name in presets.keys.sorted() where name != "default" {
            if presets[name]?.isEmpty == false {
                orderedPresetNames.append(name)
            }
        }

        if !orderedPresetNames.isEmpty {
            output += "\n# Tab presets for `conch spawn` and `conch spawn <name>`\n"
            var isFirstBlock = true
            for presetName in orderedPresetNames {
                guard let tabs = presets[presetName], !tabs.isEmpty else { continue }
                for tab in tabs {
                    if !isFirstBlock {
                        output += "\n"
                    }
                    isFirstBlock = false
                    output += "[[presets.\(presetName).tabs]]\n"
                    output += "name = \(TOMLLite.quote(tab.name))\n"
                    output += "kind = \(TOMLLite.quote(tab.kind.rawValue))\n"
                    if let cmd = tab.cmd, !cmd.isEmpty {
                        output += "cmd = \(TOMLLite.quote(cmd))\n"
                    }
                    if let icon = tab.icon, !icon.isEmpty {
                        output += "icon = \(TOMLLite.quote(icon))\n"
                    }
                }
            }
        }

        return output
    }

    private static func parsePresetTabsHeader(_ header: String) -> String? {
        guard header.hasPrefix("[["), header.hasSuffix("]]") else { return nil }
        let inner = header.dropFirst(2).dropLast(2).trimmingCharacters(in: .whitespaces)
        let prefix = "presets."
        let suffix = ".tabs"
        guard inner.hasPrefix(prefix), inner.hasSuffix(suffix) else { return nil }
        let rawName = inner.dropFirst(prefix.count).dropLast(suffix.count)
            .trimmingCharacters(in: .whitespaces)
        let unquoted = TOMLLite.unquote(rawName)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !unquoted.isEmpty, !unquoted.contains(".") else { return nil }
        return unquoted
    }

    private struct PartialPresetTab {
        var name: String?
        var kind: String?
        var cmd: String?
        var icon: String?

        func resolved() -> TabRecipe? {
            let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let trimmedCmd = cmd?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let trimmedIcon = icon?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if name == nil && kind == nil && cmd == nil && icon == nil { return nil }

            let resolvedKind =
                kind.flatMap { TerminalTab.Kind(rawValue: $0.lowercased()) } ?? .shell
            let resolvedName =
                trimmedName.isEmpty ? Self.defaultName(for: resolvedKind) : trimmedName
            return TabRecipe(
                name: resolvedName,
                kind: resolvedKind,
                cmd: trimmedCmd.isEmpty ? nil : trimmedCmd,
                icon: trimmedIcon.isEmpty ? nil : trimmedIcon
            )
        }

        private static func defaultName(for kind: TerminalTab.Kind) -> String {
            switch kind {
            case .agent: "Agent"
            case .server: "Server"
            case .shell: "Shell"
            }
        }
    }

    static func load(from url: URL = defaultURL) -> ConchConfig {
        guard let data = try? Data(contentsOf: url),
            let contents = String(data: data, encoding: .utf8)
        else {
            return .default
        }
        return parse(contents)
    }

    static func loadOrMaterialize(from url: URL = defaultURL) -> ConchConfig {
        guard FileManager.default.fileExists(atPath: url.path) else {
            try? ConchConfig.default.save(to: url)
            return .default
        }
        guard let data = try? Data(contentsOf: url),
            let contents = String(data: data, encoding: .utf8)
        else {
            return .default
        }
        let parsed = parse(contents)
        if !hasPresetSectionHeader(in: contents) {
            try? parsed.save(to: url)
        }
        return parsed
    }

    private static func hasPresetSectionHeader(in toml: String) -> Bool {
        for rawLine in toml.split(whereSeparator: \.isNewline) {
            let trimmed = TOMLLite.stripComment(String(rawLine))
                .trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[presets.") || trimmed.hasPrefix("[[presets.") {
                return true
            }
        }
        return false
    }

    func save(to url: URL = ConchConfig.defaultURL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(serializedTOML().utf8).write(to: url, options: .atomic)
    }
}

nonisolated struct TabRecipe: Equatable, Sendable {
    let name: String
    let kind: TerminalTab.Kind
    let cmd: String?
    let icon: String?

    init(name: String, kind: TerminalTab.Kind, cmd: String?, icon: String? = nil) {
        self.name = name
        self.kind = kind
        self.cmd = cmd
        self.icon = icon
    }
}

nonisolated struct WorkspaceRecipe: Equatable, Sendable {
    static let fileName = ".conch.toml"

    let tabs: [TabRecipe]

    static func parse(_ toml: String) -> WorkspaceRecipe {
        var tabs: [TabRecipe] = []
        var current: PartialTab?

        func flush() {
            if let tab = current?.resolved() {
                tabs.append(tab)
            }
            current = nil
        }

        for rawLine in toml.split(whereSeparator: \.isNewline) {
            let line = TOMLLite.stripComment(String(rawLine))
                .trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }

            if line.hasPrefix("[") {
                flush()
                if line == "[[tabs]]" {
                    current = PartialTab()
                }
                continue
            }

            guard current != nil,
                let (key, value) = TOMLLite.keyValue(from: line)
            else { continue }

            switch key {
            case "name": current?.name = value
            case "kind": current?.kind = value
            case "cmd": current?.cmd = value
            default: continue
            }
        }
        flush()
        return WorkspaceRecipe(tabs: tabs)
    }

    static func load(forWorkspaceAt rootURL: URL) -> WorkspaceRecipe? {
        let url = rootURL.appendingPathComponent(fileName)
        guard let data = try? Data(contentsOf: url),
            let contents = String(data: data, encoding: .utf8)
        else {
            return nil
        }
        let recipe = parse(contents)
        return recipe.tabs.isEmpty ? nil : recipe
    }

    @MainActor
    func makeTabs() -> [TerminalTab] {
        tabs.map { TerminalTab(name: $0.name, kind: $0.kind, initialCommand: $0.cmd) }
    }

    private struct PartialTab {
        var name: String?
        var kind: String?
        var cmd: String?

        func resolved() -> TabRecipe? {
            let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let trimmedCmd = cmd?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if name == nil && kind == nil && cmd == nil { return nil }

            let resolvedKind =
                kind.flatMap { TerminalTab.Kind(rawValue: $0.lowercased()) } ?? .shell
            let resolvedName =
                trimmedName.isEmpty ? Self.defaultName(for: resolvedKind) : trimmedName
            return TabRecipe(
                name: resolvedName,
                kind: resolvedKind,
                cmd: trimmedCmd.isEmpty ? nil : trimmedCmd
            )
        }

        private static func defaultName(for kind: TerminalTab.Kind) -> String {
            switch kind {
            case .agent: "Agent"
            case .server: "Server"
            case .shell: "Shell"
            }
        }
    }
}

/// Minimal TOML subset: `key = value` lines with quoted/bare scalar values and `#` comments.
private nonisolated enum TOMLLite {
    static func keyValue(from line: String) -> (String, String)? {
        let stripped = stripComment(line).trimmingCharacters(in: .whitespaces)
        guard !stripped.isEmpty, !stripped.hasPrefix("["),
            let equalsIndex = stripped.firstIndex(of: "=")
        else { return nil }

        let key = stripped[..<equalsIndex].trimmingCharacters(in: .whitespaces)
        let raw = stripped[stripped.index(after: equalsIndex)...]
            .trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { return nil }
        return (key, unquote(raw))
    }

    static func stripComment(_ line: String) -> String {
        var result = ""
        var inDouble = false
        var inSingle = false
        var escaped = false
        for character in line {
            if escaped {
                result.append(character)
                escaped = false
                continue
            }
            if inDouble && character == "\\" {
                result.append(character)
                escaped = true
                continue
            }
            if character == "\"" && !inSingle { inDouble.toggle() }
            if character == "'" && !inDouble { inSingle.toggle() }
            if character == "#" && !inDouble && !inSingle { break }
            result.append(character)
        }
        return result
    }

    static func unquote(_ raw: String) -> String {
        if raw.count >= 2, raw.hasPrefix("\""), raw.hasSuffix("\"") {
            let inner = raw.dropFirst().dropLast()
            var result = ""
            var escaped = false
            for character in inner {
                if escaped {
                    switch character {
                    case "n": result.append("\n")
                    case "t": result.append("\t")
                    default: result.append(character)
                    }
                    escaped = false
                } else if character == "\\" {
                    escaped = true
                } else {
                    result.append(character)
                }
            }
            return result
        }
        if raw.count >= 2, raw.hasPrefix("'"), raw.hasSuffix("'") {
            return String(raw.dropFirst().dropLast())
        }
        return raw
    }

    static func quote(_ value: String) -> String {
        var result = "\""
        for character in value {
            switch character {
            case "\\": result.append("\\\\")
            case "\"": result.append("\\\"")
            case "\n": result.append("\\n")
            case "\t": result.append("\\t")
            default: result.append(character)
            }
        }
        result.append("\"")
        return result
    }

    static func format(_ value: Double) -> String {
        var text = String(format: "%.2f", value)
        while text.hasSuffix("0") && !text.hasSuffix(".0") {
            text.removeLast()
        }
        return text
    }
}
