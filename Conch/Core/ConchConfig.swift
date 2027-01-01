import Foundation

// MARK: - Theme & Input Option Presets

nonisolated enum ConchThemePreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case conchAbyss = "conch-abyss"
    case ghosttyDark = "ghostty-dark"
    case tokyoNight = "tokyo-night"
    case catppuccinMocha = "catppuccin-mocha"
    case dracula = "dracula"
    case nightOwl = "night-owl"
    case gruvboxDark = "gruvbox-dark"
    case conchPearl = "conch-pearl"
    case tomorrowLight = "tomorrow-light"
    case tokyoNightDay = "tokyo-night-day"
    case catppuccinLatte = "catppuccin-latte"
    case alucard = "alucard"
    case lightOwl = "light-owl"
    case gruvboxLight = "gruvbox-light"

    var id: String { rawValue }

    var isLight: Bool {
        switch self {
        case .conchPearl, .tomorrowLight, .tokyoNightDay, .catppuccinLatte, .alucard, .lightOwl,
            .gruvboxLight:
            true
        case .conchAbyss, .ghosttyDark, .tokyoNight, .catppuccinMocha, .dracula, .nightOwl,
            .gruvboxDark:
            false
        }
    }

    static let darkPresets: [ConchThemePreset] = [
        .conchAbyss, .ghosttyDark, .tokyoNight, .catppuccinMocha, .dracula, .nightOwl,
        .gruvboxDark,
    ]

    static let lightPresets: [ConchThemePreset] = [
        .conchPearl, .tomorrowLight, .tokyoNightDay, .catppuccinLatte, .alucard, .lightOwl,
        .gruvboxLight,
    ]

    var darkVariant: ConchThemePreset {
        switch self {
        case .conchAbyss, .conchPearl: .conchAbyss
        case .ghosttyDark, .tomorrowLight: .ghosttyDark
        case .tokyoNight, .tokyoNightDay: .tokyoNight
        case .catppuccinMocha, .catppuccinLatte: .catppuccinMocha
        case .dracula, .alucard: .dracula
        case .nightOwl, .lightOwl: .nightOwl
        case .gruvboxDark, .gruvboxLight: .gruvboxDark
        }
    }

    var lightVariant: ConchThemePreset {
        switch self {
        case .conchAbyss, .conchPearl: .conchPearl
        case .ghosttyDark, .tomorrowLight: .tomorrowLight
        case .tokyoNight, .tokyoNightDay: .tokyoNightDay
        case .catppuccinMocha, .catppuccinLatte: .catppuccinLatte
        case .dracula, .alucard: .alucard
        case .nightOwl, .lightOwl: .lightOwl
        case .gruvboxDark, .gruvboxLight: .gruvboxLight
        }
    }

    var pairedVariant: ConchThemePreset {
        isLight ? darkVariant : lightVariant
    }

    func resolved(forSystemIsDark isDark: Bool) -> ConchThemePreset {
        isDark ? darkVariant : lightVariant
    }

    var pairDisplayName: String {
        switch darkVariant {
        case .conchAbyss: "Conch"
        case .ghosttyDark: "Ghostty / Tomorrow"
        case .tokyoNight: "Tokyo Night"
        case .catppuccinMocha: "Catppuccin"
        case .dracula: "Dracula / Alucard"
        case .nightOwl: "Night / Light Owl"
        case .gruvboxDark: "Gruvbox"
        default: displayName
        }
    }

    var displayName: String {
        switch self {
        case .conchAbyss: "Conch Abyss"
        case .ghosttyDark: "Ghostty Dark"
        case .tokyoNight: "Tokyo Night"
        case .catppuccinMocha: "Catppuccin Mocha"
        case .dracula: "Dracula"
        case .nightOwl: "Night Owl"
        case .gruvboxDark: "Gruvbox Dark"
        case .conchPearl: "Conch Pearl"
        case .tomorrowLight: "Tomorrow Light"
        case .tokyoNightDay: "Tokyo Night Day"
        case .catppuccinLatte: "Catppuccin Latte"
        case .alucard: "Alucard"
        case .lightOwl: "Light Owl"
        case .gruvboxLight: "Gruvbox Light"
        }
    }
}

nonisolated enum OptionAsAltMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case off = "false"
    case both = "true"
    case left = "left"
    case right = "right"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .off: "Off"
        case .both: "Both Option Keys"
        case .left: "Left Option"
        case .right: "Right Option"
        }
    }
}

nonisolated enum CursorStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case block = "block"
    case bar = "bar"
    case underline = "underline"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .block: "Block"
        case .bar: "Bar"
        case .underline: "Underline"
        }
    }
}

nonisolated enum QuickTerminalPosition: String, CaseIterable, Identifiable, Codable, Sendable {
    case top = "top"
    case bottom = "bottom"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .top: "Top"
        case .bottom: "Bottom"
        }
    }
}

// MARK: - Diagnostics & Config Model

nonisolated struct ConfigDiagnostic: Identifiable, Equatable, Sendable {
    let id: String
    let line: Int
    let message: String
    let diagnosticsSummary: String
    let rawLine: String

    init(line: Int, message: String, diagnosticsSummary: String? = nil, rawLine: String) {
        self.id = "\(line):\(message)"
        self.line = line
        self.message = message
        self.diagnosticsSummary = diagnosticsSummary ?? message
        self.rawLine = rawLine
    }
}

nonisolated struct ConchConfigLoadResult: Equatable, Sendable {
    let config: ConchConfig
    let warnings: [ConfigDiagnostic]
    let customThemes: [CustomTheme]

    init(
        config: ConchConfig,
        warnings: [ConfigDiagnostic],
        customThemes: [CustomTheme] = []
    ) {
        self.config = config
        self.warnings = warnings
        self.customThemes = customThemes
    }
}

/// Global Conch settings and named tab presets loaded from `~/.config/conch/config.toml`.
nonisolated struct ConchConfig: Equatable, Sendable {
    static let fontSizeRange: ClosedRange<Double> = 9.0...32.0
    static let fallbackFontFamily = "SF Mono"
    static let fallbackFontSize = 13.0
    static let lineHeightRange: ClosedRange<Double> = 0.8...2.0
    static let fallbackLineHeight = 1.0
    static let backgroundOpacityRange: ClosedRange<Double> = 0.5...1.0
    static let fallbackBackgroundOpacity = 1.0
    static let notificationThresholdRange: ClosedRange<Int> = 1...300
    static let fallbackNotificationThresholdSeconds = 5
    static let quickTerminalSizeRange: ClosedRange<Double> = 0.25...0.75
    static let fallbackQuickTerminalSize = 0.40
    static let `default` = ConchConfig()

    static let builtInDefaultPreset: [TabRecipe] = [
        TabRecipe(name: "Shell", kind: .shell, cmd: nil)
    ]

    var fontFamily: String = ConchConfig.fallbackFontFamily
    var fontSize: Double = ConchConfig.fallbackFontSize
    var fontLigatures: Bool = true
    var fontFeatures: String = ""
    var lineHeight: Double = ConchConfig.fallbackLineHeight
    var theme: ConchThemePreset = .conchAbyss
    var customThemeName: String? = nil
    var followSystemAppearance: Bool = false
    var cursorStyle: CursorStyle = .block
    var cursorBlink: Bool = true
    var backgroundOpacity: Double = ConchConfig.fallbackBackgroundOpacity
    var backgroundBlur: Bool = false
    var defaultShell: String = ""
    var externalEditor: String = ""
    var notificationsEnabled: Bool = true
    var notificationThresholdSeconds: Int = ConchConfig.fallbackNotificationThresholdSeconds
    var dockedInputBar: Bool = true
    var optionAsAlt: OptionAsAltMode = .off
    var copyOnSelect: Bool = false
    var quickTerminalHotkey: KeyCombo? = nil
    var quickTerminalPosition: QuickTerminalPosition = .top
    var quickTerminalSize: Double = ConchConfig.fallbackQuickTerminalSize
    var quickTerminalAutoHide: Bool = true
    var keybindings: KeybindingMap = .default
    var presets: [String: [TabRecipe]] = ["default": ConchConfig.builtInDefaultPreset]

    var activeThemeName: String {
        customThemeName ?? theme.rawValue
    }

    // MARK: Presets & Normalization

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

    /// Non-empty preset names with `default` first, then the rest alphabetically.
    var orderedPresetNames: [String] {
        var names: [String] = []
        if presets["default"]?.isEmpty == false {
            names.append("default")
        }
        for name in presets.keys.sorted() where name != "default" {
            if presets[name]?.isEmpty == false {
                names.append(name)
            }
        }
        return names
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

    static var defaultThemesDirectoryURL: URL {
        themesDirectoryURL(forConfigURL: defaultURL)
    }

    static func themesDirectoryURL(forConfigURL configURL: URL) -> URL {
        configURL.deletingLastPathComponent().appendingPathComponent("themes", isDirectory: true)
    }

    var normalizedDefaultShell: String? {
        let trimmed = defaultShell.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    var normalizedFontFamily: String {
        let trimmed = fontFamily.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? Self.fallbackFontFamily : trimmed
    }

    func resolvedTheme(systemIsDark: Bool) -> ConchThemePreset {
        followSystemAppearance ? theme.resolved(forSystemIsDark: systemIsDark) : theme
    }

    func resolvedTheme(
        systemIsDark: Bool,
        customThemes: [CustomTheme]
    ) -> ResolvedConchTheme {
        if let customThemeName,
            let matched = Self.matchCustomTheme(named: customThemeName, in: customThemes)
        {
            return .custom(matched)
        }
        return .builtIn(resolvedTheme(systemIsDark: systemIsDark))
    }

    static func matchCustomTheme(
        named rawName: String,
        in customThemes: [CustomTheme]
    ) -> CustomTheme? {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let exact = customThemes.first(where: { $0.id == trimmed }) {
            return exact
        }
        if let caseInsensitiveID = customThemes.first(where: {
            $0.id.caseInsensitiveCompare(trimmed) == .orderedSame
        }) {
            return caseInsensitiveID
        }
        return customThemes.first(where: {
            $0.displayName.caseInsensitiveCompare(trimmed) == .orderedSame
        })
    }

    static func clampedFontSize(_ value: Double) -> Double {
        guard value.isFinite else { return fallbackFontSize }
        return min(max(value, fontSizeRange.lowerBound), fontSizeRange.upperBound)
    }

    static func clampedLineHeight(_ value: Double) -> Double {
        guard value.isFinite else { return fallbackLineHeight }
        let clamped = min(max(value, lineHeightRange.lowerBound), lineHeightRange.upperBound)
        return (clamped * 100.0).rounded() / 100.0
    }

    static func clampedBackgroundOpacity(_ value: Double) -> Double {
        guard value.isFinite else { return fallbackBackgroundOpacity }
        let clamped = min(
            max(value, backgroundOpacityRange.lowerBound),
            backgroundOpacityRange.upperBound
        )
        return (clamped * 100.0).rounded() / 100.0
    }

    var normalizedFontFeatures: [String] {
        fontFeatures
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    var lineHeightAdjustmentPercent: Int {
        Int(((Self.clampedLineHeight(lineHeight) - 1.0) * 100.0).rounded())
    }

    var isOpaqueBackground: Bool {
        Self.clampedBackgroundOpacity(backgroundOpacity) >= 0.999
    }

    static func clampedNotificationThreshold(_ value: Int) -> Int {
        min(max(value, notificationThresholdRange.lowerBound), notificationThresholdRange.upperBound)
    }

    static func clampedQuickTerminalSize(_ value: Double) -> Double {
        guard value.isFinite else { return fallbackQuickTerminalSize }
        let clamped = min(
            max(value, quickTerminalSizeRange.lowerBound),
            quickTerminalSizeRange.upperBound
        )
        return (clamped * 100.0).rounded() / 100.0
    }

    // MARK: Parsing & Serialization

    static func parse(
        _ toml: String,
        availableCustomThemes: [CustomTheme] = []
    ) -> ConchConfig {
        parseWithDiagnostics(toml, availableCustomThemes: availableCustomThemes).config
    }

    static func parseWithDiagnostics(
        _ toml: String,
        availableCustomThemes: [CustomTheme] = []
    ) -> ConchConfigLoadResult {
        var config = ConchConfig()
        var warnings: [ConfigDiagnostic] = []
        var parsedPresets: [String: [TabRecipe]] = [:]
        var sawAnyPresetSection = false
        var currentPresetName: String?
        var inKeybindingsSection = false
        var inUnknownSection = false
        var currentTab: PartialPresetTab?

        struct ParsedKeybindingEntry {
            let action: KeybindingAction
            let combo: KeyCombo?
            let line: Int
            let rawLine: String
        }
        var parsedKeybindingEntries: [ParsedKeybindingEntry] = []

        func flushPresetTab() {
            if let presetName = currentPresetName, let tab = currentTab?.resolved() {
                parsedPresets[presetName, default: []].append(tab)
            }
            currentTab = nil
        }

        let normalized =
            toml
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false)

        for (index, rawSubstring) in lines.enumerated() {
            let lineNumber = index + 1
            let rawLine = String(rawSubstring)
            let trimmed = TOMLLite.stripComment(rawLine)
                .trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }

            if trimmed.hasPrefix("[") {
                flushPresetTab()
                if let presetName = parsePresetTabsHeader(trimmed) {
                    sawAnyPresetSection = true
                    currentPresetName = presetName
                    inKeybindingsSection = false
                    inUnknownSection = false
                    currentTab = PartialPresetTab()
                } else if isKeybindingsHeader(trimmed) {
                    currentPresetName = nil
                    inKeybindingsSection = true
                    inUnknownSection = false
                } else {
                    currentPresetName = nil
                    inKeybindingsSection = false
                    inUnknownSection = true
                    warnings.append(
                        ConfigDiagnostic(
                            line: lineNumber,
                            message: "Unknown section '\(trimmed)'",
                            diagnosticsSummary: "Unknown section",
                            rawLine: rawLine
                        )
                    )
                }
                continue
            }

            guard let (key, value) = TOMLLite.keyValue(from: trimmed) else {
                warnings.append(
                    ConfigDiagnostic(
                        line: lineNumber,
                        message: "Malformed line (expected 'key = value')",
                        diagnosticsSummary: "Malformed line (expected 'key = value')",
                        rawLine: rawLine
                    )
                )
                continue
            }

            if inUnknownSection {
                continue
            }

            if inKeybindingsSection {
                let normalizedActionKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased()
                guard let action = KeybindingAction(rawValue: normalizedActionKey) else {
                    warnings.append(
                        ConfigDiagnostic(
                            line: lineNumber,
                            message: "Unknown keybinding action '\(key)'",
                            diagnosticsSummary: "Unknown keybinding action",
                            rawLine: rawLine
                        )
                    )
                    continue
                }

                let normalizedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if normalizedValue.isEmpty || normalizedValue.lowercased() == "none" {
                    parsedKeybindingEntries.append(
                        ParsedKeybindingEntry(
                            action: action,
                            combo: nil,
                            line: lineNumber,
                            rawLine: rawLine
                        )
                    )
                    continue
                }

                guard let combo = KeyCombo.parse(normalizedValue) else {
                    warnings.append(
                        ConfigDiagnostic(
                            line: lineNumber,
                            message: "Invalid keybinding '\(value)' for '\(action.rawValue)'",
                            diagnosticsSummary: "Invalid keybinding",
                            rawLine: rawLine
                        )
                    )
                    continue
                }

                if KeybindingMap.isReservedSystemOrTerminalCombo(combo) {
                    warnings.append(
                        ConfigDiagnostic(
                            line: lineNumber,
                            message:
                                "Reserved keybinding '\(combo.configString)' cannot be assigned to '\(action.rawValue)'",
                            diagnosticsSummary: "Reserved keybinding",
                            rawLine: rawLine
                        )
                    )
                    continue
                }

                parsedKeybindingEntries.append(
                    ParsedKeybindingEntry(
                        action: action,
                        combo: combo,
                        line: lineNumber,
                        rawLine: rawLine
                    )
                )
                continue
            }

            if currentPresetName != nil {
                switch key {
                case "name": currentTab?.name = value
                case "kind": currentTab?.kind = value
                case "cmd": currentTab?.cmd = value
                case "icon": currentTab?.icon = value
                default:
                    warnings.append(
                        ConfigDiagnostic(
                            line: lineNumber,
                            message: "Unknown preset key '\(key)'",
                            diagnosticsSummary: "Unknown preset key",
                            rawLine: rawLine
                        )
                    )
                }
                continue
            }

            switch key {
            case "font_family", "font-family":
                config.fontFamily = value
            case "font_size", "font-size":
                if let size = Double(value), size.isFinite {
                    config.fontSize = clampedFontSize(size)
                } else {
                    warnings.append(
                        ConfigDiagnostic(
                            line: lineNumber,
                            message: "Invalid font_size '\(value)'",
                            diagnosticsSummary: "Invalid font_size",
                            rawLine: rawLine
                        )
                    )
                }
            case "font_ligatures", "font-ligatures":
                if let enabled = parseBool(value) {
                    config.fontLigatures = enabled
                } else {
                    warnings.append(
                        ConfigDiagnostic(
                            line: lineNumber,
                            message: "Invalid boolean for '\(key)': '\(value)'",
                            diagnosticsSummary: "Invalid boolean value",
                            rawLine: rawLine
                        )
                    )
                }
            case "font_features", "font-features":
                config.fontFeatures = value
            case "line_height", "line-height":
                if let height = Double(value), height.isFinite {
                    let clamped = clampedLineHeight(height)
                    config.lineHeight = clamped
                    if height < lineHeightRange.lowerBound || height > lineHeightRange.upperBound {
                        warnings.append(
                            ConfigDiagnostic(
                                line: lineNumber,
                                message:
                                    "Out-of-range line_height '\(value)' (expected 0.8–2.0; clamped to \(TOMLLite.format(clamped)))",
                                diagnosticsSummary: "Out-of-range line_height",
                                rawLine: rawLine
                            )
                        )
                    }
                } else {
                    warnings.append(
                        ConfigDiagnostic(
                            line: lineNumber,
                            message: "Invalid line_height '\(value)'",
                            diagnosticsSummary: "Invalid line_height",
                            rawLine: rawLine
                        )
                    )
                }
            case "cursor_style", "cursor-style":
                let normalizedStyle = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased()
                if let style = CursorStyle(rawValue: normalizedStyle) {
                    config.cursorStyle = style
                } else {
                    warnings.append(
                        ConfigDiagnostic(
                            line: lineNumber,
                            message: "Invalid cursor_style '\(value)'",
                            diagnosticsSummary: "Invalid cursor_style",
                            rawLine: rawLine
                        )
                    )
                }
            case "cursor_blink", "cursor-blink":
                if let enabled = parseBool(value) {
                    config.cursorBlink = enabled
                } else {
                    warnings.append(
                        ConfigDiagnostic(
                            line: lineNumber,
                            message: "Invalid boolean for '\(key)': '\(value)'",
                            diagnosticsSummary: "Invalid boolean value",
                            rawLine: rawLine
                        )
                    )
                }
            case "background_opacity", "background-opacity":
                if let opacity = Double(value), opacity.isFinite {
                    let clamped = clampedBackgroundOpacity(opacity)
                    config.backgroundOpacity = clamped
                    if opacity < backgroundOpacityRange.lowerBound
                        || opacity > backgroundOpacityRange.upperBound
                    {
                        warnings.append(
                            ConfigDiagnostic(
                                line: lineNumber,
                                message:
                                    "Out-of-range background_opacity '\(value)' (expected 0.5–1.0; clamped to \(TOMLLite.format(clamped)))",
                                diagnosticsSummary: "Out-of-range background_opacity",
                                rawLine: rawLine
                            )
                        )
                    }
                } else {
                    warnings.append(
                        ConfigDiagnostic(
                            line: lineNumber,
                            message: "Invalid background_opacity '\(value)'",
                            diagnosticsSummary: "Invalid background_opacity",
                            rawLine: rawLine
                        )
                    )
                }
            case "background_blur", "background-blur":
                if let enabled = parseBool(value) {
                    config.backgroundBlur = enabled
                } else {
                    warnings.append(
                        ConfigDiagnostic(
                            line: lineNumber,
                            message: "Invalid boolean for '\(key)': '\(value)'",
                            diagnosticsSummary: "Invalid boolean value",
                            rawLine: rawLine
                        )
                    )
                }
            case "theme":
                if let preset = ConchThemePreset(rawValue: value.lowercased()) {
                    config.theme = preset
                    config.customThemeName = nil
                } else if let matchedCustom = Self.matchCustomTheme(
                    named: value,
                    in: availableCustomThemes
                ) {
                    config.customThemeName = matchedCustom.id
                } else {
                    config.customThemeName = nil
                    warnings.append(
                        ConfigDiagnostic(
                            line: lineNumber,
                            message:
                                "Unknown theme '\(value)' (not found in built-in presets or ~/.config/conch/themes/)",
                            diagnosticsSummary: "Unknown theme",
                            rawLine: rawLine
                        )
                    )
                }
            case "follow_system_appearance", "follow-system-appearance":
                if let enabled = parseBool(value) {
                    config.followSystemAppearance = enabled
                } else {
                    warnings.append(
                        ConfigDiagnostic(
                            line: lineNumber,
                            message: "Invalid boolean for '\(key)': '\(value)'",
                            diagnosticsSummary: "Invalid boolean value",
                            rawLine: rawLine
                        )
                    )
                }
            case "default_shell", "default-shell":
                config.defaultShell = value
            case "external_editor", "external-editor":
                config.externalEditor = value
            case "notifications_enabled", "notifications-enabled":
                if let enabled = parseBool(value) {
                    config.notificationsEnabled = enabled
                } else {
                    warnings.append(
                        ConfigDiagnostic(
                            line: lineNumber,
                            message: "Invalid boolean for '\(key)': '\(value)'",
                            diagnosticsSummary: "Invalid boolean value",
                            rawLine: rawLine
                        )
                    )
                }
            case "docked_input_bar", "docked-input-bar":
                if let enabled = parseBool(value) {
                    config.dockedInputBar = enabled
                } else {
                    warnings.append(
                        ConfigDiagnostic(
                            line: lineNumber,
                            message: "Invalid boolean for '\(key)': '\(value)'",
                            diagnosticsSummary: "Invalid boolean value",
                            rawLine: rawLine
                        )
                    )
                }
            case "notification_threshold_seconds", "notification-threshold-seconds":
                if let seconds = Int(value) {
                    config.notificationThresholdSeconds = clampedNotificationThreshold(seconds)
                } else if let doubleVal = Double(value), doubleVal.isFinite {
                    config.notificationThresholdSeconds = clampedNotificationThreshold(
                        Int(doubleVal.rounded()))
                } else {
                    warnings.append(
                        ConfigDiagnostic(
                            line: lineNumber,
                            message: "Invalid notification_threshold_seconds '\(value)'",
                            diagnosticsSummary: "Invalid notification_threshold_seconds",
                            rawLine: rawLine
                        )
                    )
                }
            case "option_as_alt", "option-as-alt":
                let normalizedMode = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased()
                if let mode = OptionAsAltMode(rawValue: normalizedMode) {
                    config.optionAsAlt = mode
                } else {
                    warnings.append(
                        ConfigDiagnostic(
                            line: lineNumber,
                            message: "Invalid option_as_alt '\(value)'",
                            diagnosticsSummary: "Invalid option_as_alt",
                            rawLine: rawLine
                        )
                    )
                }
            case "copy_on_select", "copy-on-select":
                if let enabled = parseBool(value) {
                    config.copyOnSelect = enabled
                } else {
                    warnings.append(
                        ConfigDiagnostic(
                            line: lineNumber,
                            message: "Invalid boolean for '\(key)': '\(value)'",
                            diagnosticsSummary: "Invalid boolean value",
                            rawLine: rawLine
                        )
                    )
                }
            case "quick_terminal_hotkey", "quick-terminal-hotkey":
                let normalizedHotkey = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if normalizedHotkey.isEmpty || normalizedHotkey.lowercased() == "none" {
                    config.quickTerminalHotkey = nil
                } else if let combo = KeyCombo.parse(normalizedHotkey) {
                    if KeybindingMap.isReservedSystemOrTerminalCombo(combo) {
                        warnings.append(
                            ConfigDiagnostic(
                                line: lineNumber,
                                message:
                                    "Reserved keybinding '\(combo.configString)' cannot be assigned to 'quick_terminal_hotkey'",
                                diagnosticsSummary: "Reserved quick_terminal_hotkey",
                                rawLine: rawLine
                            )
                        )
                    } else {
                        config.quickTerminalHotkey = combo
                    }
                } else {
                    warnings.append(
                        ConfigDiagnostic(
                            line: lineNumber,
                            message: "Invalid quick_terminal_hotkey '\(value)'",
                            diagnosticsSummary: "Invalid quick_terminal_hotkey",
                            rawLine: rawLine
                        )
                    )
                }
            case "quick_terminal_position", "quick-terminal-position":
                let normalizedPosition = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased()
                if let position = QuickTerminalPosition(rawValue: normalizedPosition) {
                    config.quickTerminalPosition = position
                } else {
                    warnings.append(
                        ConfigDiagnostic(
                            line: lineNumber,
                            message: "Invalid quick_terminal_position '\(value)'",
                            diagnosticsSummary: "Invalid quick_terminal_position",
                            rawLine: rawLine
                        )
                    )
                }
            case "quick_terminal_size", "quick-terminal-size":
                if let size = Double(value), size.isFinite {
                    let clamped = clampedQuickTerminalSize(size)
                    config.quickTerminalSize = clamped
                    if size < quickTerminalSizeRange.lowerBound
                        || size > quickTerminalSizeRange.upperBound
                    {
                        warnings.append(
                            ConfigDiagnostic(
                                line: lineNumber,
                                message:
                                    "Out-of-range quick_terminal_size '\(value)' (expected 0.25–0.75; clamped to \(TOMLLite.format(clamped)))",
                                diagnosticsSummary: "Out-of-range quick_terminal_size",
                                rawLine: rawLine
                            )
                        )
                    }
                } else {
                    warnings.append(
                        ConfigDiagnostic(
                            line: lineNumber,
                            message: "Invalid quick_terminal_size '\(value)'",
                            diagnosticsSummary: "Invalid quick_terminal_size",
                            rawLine: rawLine
                        )
                    )
                }
            case "quick_terminal_autohide", "quick-terminal-autohide":
                if let enabled = parseBool(value) {
                    config.quickTerminalAutoHide = enabled
                } else {
                    warnings.append(
                        ConfigDiagnostic(
                            line: lineNumber,
                            message: "Invalid boolean for '\(key)': '\(value)'",
                            diagnosticsSummary: "Invalid boolean value",
                            rawLine: rawLine
                        )
                    )
                }
            default:
                warnings.append(
                    ConfigDiagnostic(
                        line: lineNumber,
                        message: "Unknown key '\(key)'",
                        diagnosticsSummary: "Unknown key",
                        rawLine: rawLine
                    )
                )
            }
        }

        flushPresetTab()
        if sawAnyPresetSection {
            config.presets = parsedPresets
        }

        if !parsedKeybindingEntries.isEmpty {
            // Resolve final effective entries per action (last explicit declaration wins for same action)
            // while validating against duplicate chords across distinct actions.
            var lastEntryByAction: [KeybindingAction: ParsedKeybindingEntry] = [:]
            var orderedActions: [KeybindingAction] = []
            for entry in parsedKeybindingEntries {
                if lastEntryByAction[entry.action] == nil {
                    orderedActions.append(entry.action)
                }
                lastEntryByAction[entry.action] = entry
            }

            // Seed combo ownership from actions that keep their defaults (not explicitly configured).
            var ownerByCombo: [KeyCombo: KeybindingAction] = [:]
            for action in KeybindingAction.allCases where lastEntryByAction[action] == nil {
                ownerByCombo[action.defaultCombo] = action
            }

            var resolvedKeybindings = KeybindingMap.default
            for action in orderedActions {
                guard let entry = lastEntryByAction[action] else { continue }
                guard let combo = entry.combo else {
                    resolvedKeybindings.set(nil, for: action)
                    continue
                }
                if let existingOwner = ownerByCombo[combo], existingOwner != action {
                    warnings.append(
                        ConfigDiagnostic(
                            line: entry.line,
                            message:
                                "Duplicate keybinding '\(combo.configString)' for '\(action.rawValue)' (already assigned to '\(existingOwner.rawValue)')",
                            diagnosticsSummary: "Duplicate keybinding",
                            rawLine: entry.rawLine
                        )
                    )
                    // Keep the action's default binding unless that default is already claimed.
                    if ownerByCombo[action.defaultCombo] == nil {
                        ownerByCombo[action.defaultCombo] = action
                    }
                    continue
                }
                ownerByCombo[combo] = action
                resolvedKeybindings.set(combo, for: action)
            }
            config.keybindings = resolvedKeybindings
            warnings.sort { $0.line < $1.line }
        }

        return ConchConfigLoadResult(
            config: config,
            warnings: warnings,
            customThemes: availableCustomThemes
        )
    }

    func serializedTOML() -> String {
        var output = """
            # Conch global configuration
            font_family = \(TOMLLite.quote(fontFamily))
            font_size = \(TOMLLite.format(Self.clampedFontSize(fontSize)))
            font_ligatures = \(fontLigatures ? "true" : "false")
            font_features = \(TOMLLite.quote(fontFeatures))
            line_height = \(TOMLLite.format(Self.clampedLineHeight(lineHeight)))
            theme = \(TOMLLite.quote(activeThemeName)) # \(ConchThemePreset.allCases.map(\.rawValue).joined(separator: " | "))
            follow_system_appearance = \(followSystemAppearance ? "true" : "false")
            cursor_style = \(TOMLLite.quote(cursorStyle.rawValue))
            cursor_blink = \(cursorBlink ? "true" : "false")
            background_opacity = \(TOMLLite.format(Self.clampedBackgroundOpacity(backgroundOpacity)))
            background_blur = \(backgroundBlur ? "true" : "false")
            default_shell = \(TOMLLite.quote(defaultShell))
            external_editor = \(TOMLLite.quote(externalEditor))
            notifications_enabled = \(notificationsEnabled ? "true" : "false")
            notification_threshold_seconds = \(Self.clampedNotificationThreshold(notificationThresholdSeconds))
            docked_input_bar = \(dockedInputBar ? "true" : "false")
            option_as_alt = \(TOMLLite.quote(optionAsAlt.rawValue))
            copy_on_select = \(copyOnSelect ? "true" : "false")
            quick_terminal_hotkey = \(TOMLLite.quote(quickTerminalHotkey?.configString ?? ""))
            quick_terminal_position = \(TOMLLite.quote(quickTerminalPosition.rawValue))
            quick_terminal_size = \(TOMLLite.format(Self.clampedQuickTerminalSize(quickTerminalSize)))
            quick_terminal_autohide = \(quickTerminalAutoHide ? "true" : "false")

            """

        if !keybindings.overrides.isEmpty {
            output += "\n[keybindings]\n"
            for action in keybindings.overrides.keys.sorted(by: { $0.rawValue < $1.rawValue }) {
                let value = keybindings.overrides[action]??.configString ?? "none"
                output += "\(action.rawValue) = \(TOMLLite.quote(value))\n"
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

    private static func parseBool(_ value: String) -> Bool? {
        switch value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "true", "1": true
        case "false", "0": false
        default: nil
        }
    }

    private static func isKeybindingsHeader(_ header: String) -> Bool {
        guard header.hasPrefix("["), header.hasSuffix("]"), !header.hasPrefix("[[") else {
            return false
        }
        let inner = header.dropFirst().dropLast().trimmingCharacters(in: .whitespaces).lowercased()
        return inner == "keybindings"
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

    // MARK: Disk Loading & Saving

    static func loadWithDiagnostics(
        from url: URL = defaultURL,
        themesDirectoryURL: URL? = nil
    ) -> ConchConfigLoadResult {
        let resolvedThemesDir = themesDirectoryURL ?? Self.themesDirectoryURL(forConfigURL: url)
        let customThemes = CustomThemeLoader.loadAll(from: resolvedThemesDir).themes
        guard let data = try? Data(contentsOf: url),
            let contents = String(data: data, encoding: .utf8)
        else {
            return ConchConfigLoadResult(
                config: .default,
                warnings: [],
                customThemes: customThemes
            )
        }
        return parseWithDiagnostics(contents, availableCustomThemes: customThemes)
    }

    static func load(
        from url: URL = defaultURL,
        themesDirectoryURL: URL? = nil
    ) -> ConchConfig {
        loadWithDiagnostics(from: url, themesDirectoryURL: themesDirectoryURL).config
    }

    static let firstRunPresetTemplate = """

        # Example: add an AI agent or dev server tab to `conch spawn`:
        # [[presets.default.tabs]]
        # name = "Agent"
        # kind = "agent"
        # cmd = "claude"
        #
        # [[presets.default.tabs]]
        # name = "Server"
        # kind = "server"
        # cmd = "npm run dev"

        """

    /// Loads `config.toml` with diagnostics. Environment probing (`detectFirstRun`) runs only when the file does not exist yet.
    static func loadOrMaterializeWithDiagnostics(
        from url: URL = defaultURL,
        themesDirectoryURL: URL? = nil,
        detectFirstRun: () -> FirstRunDefaults = { FirstRunDefaults.detect() }
    ) -> ConchConfigLoadResult {
        let resolvedThemesDir = themesDirectoryURL ?? Self.themesDirectoryURL(forConfigURL: url)
        CustomThemeLoader.ensureThemesDirectoryExists(at: resolvedThemesDir)
        let customThemes = CustomThemeLoader.loadAll(from: resolvedThemesDir).themes

        guard FileManager.default.fileExists(atPath: url.path) else {
            let detected = detectFirstRun()
            var config = ConchConfig.default
            config.externalEditor = detected.externalEditor

            var toml: String
            if let cli = detected.detectedAgentCLI {
                config.presets["default"] = [
                    TabRecipe(name: "Agent", kind: .agent, cmd: cli),
                    TabRecipe(name: "Shell", kind: .shell, cmd: nil),
                ]
                toml = config.serializedTOML()
            } else {
                config.presets["default"] = builtInDefaultPreset
                toml = config.serializedTOML() + firstRunPresetTemplate
            }
            try? FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data(toml.utf8).write(to: url, options: .atomic)
            return ConchConfigLoadResult(
                config: config,
                warnings: [],
                customThemes: customThemes
            )
        }
        guard let data = try? Data(contentsOf: url),
            let contents = String(data: data, encoding: .utf8)
        else {
            return ConchConfigLoadResult(
                config: .default,
                warnings: [],
                customThemes: customThemes
            )
        }
        let result = parseWithDiagnostics(contents, availableCustomThemes: customThemes)
        if !hasPresetSectionHeader(in: contents) && result.warnings.isEmpty {
            try? result.config.save(to: url)
        }
        return result
    }

    /// Loads `config.toml`. Environment probing (`detectFirstRun`) runs only when the file does not exist yet.
    static func loadOrMaterialize(
        from url: URL = defaultURL,
        themesDirectoryURL: URL? = nil,
        detectFirstRun: () -> FirstRunDefaults = { FirstRunDefaults.detect() }
    ) -> ConchConfig {
        loadOrMaterializeWithDiagnostics(
            from: url,
            themesDirectoryURL: themesDirectoryURL,
            detectFirstRun: detectFirstRun
        ).config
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

// MARK: - Tab Recipe & TOML Helpers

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
