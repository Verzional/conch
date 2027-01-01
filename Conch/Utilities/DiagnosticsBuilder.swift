import Foundation

/// Privacy-safe diagnostic warning summary (line number + diagnostic message only; no raw line values).
nonisolated struct DiagnosticsConfigWarning: Equatable, Sendable {
    let line: Int
    let message: String

    init(line: Int, message: String) {
        self.line = line
        self.message = message
    }

    init(_ diagnostic: ConfigDiagnostic) {
        self.line = diagnostic.line
        self.message = diagnostic.diagnosticsSummary
    }
}

/// Pure, privacy-respecting diagnostic snapshot for **Help → Copy Diagnostics**.
/// Contains zero environment variable dumps, zero command history, zero workspace paths,
/// and zero raw config values.
nonisolated struct DiagnosticsSnapshot: Equatable, Sendable {
    let appVersion: String
    let appBuild: String
    let macOSVersion: String
    let architecture: String
    let shell: SupportedShell
    let shellIntegrationStaged: Bool
    let theme: ConchThemePreset
    let themeName: String
    let followSystemAppearance: Bool
    let effectiveTheme: ConchThemePreset
    let effectiveThemeName: String
    let customThemesLoaded: Int
    let fontFamily: String
    let fontSize: Double
    let fontLigatures: Bool
    let lineHeight: Double
    let cursorStyle: CursorStyle
    let cursorBlink: Bool
    let backgroundOpacity: Double
    let backgroundBlur: Bool
    let dockedInputBar: Bool
    let optionAsAlt: OptionAsAltMode
    let copyOnSelect: Bool
    let customKeybindingCount: Int
    let quickTerminalConfigured: Bool
    let secureKeyboardEntryEnabled: Bool
    let notificationsEnabled: Bool
    let notificationThresholdSeconds: Int
    let presetCount: Int
    let configWarnings: [DiagnosticsConfigWarning]
    let primaryWindowCount: Int
    let secondaryWindowCount: Int
    let workspaceCount: Int
    let tabCount: Int
    let paneCount: Int
    let activeProcessCount: Int
    let fileDescriptorSoftLimit: UInt64
    let fileDescriptorHardLimit: UInt64

    init(
        appVersion: String,
        appBuild: String,
        macOSVersion: String,
        architecture: String,
        shell: SupportedShell,
        shellIntegrationStaged: Bool,
        theme: ConchThemePreset,
        themeName: String? = nil,
        followSystemAppearance: Bool = false,
        effectiveTheme: ConchThemePreset? = nil,
        effectiveThemeName: String? = nil,
        customThemesLoaded: Int = 0,
        fontFamily: String,
        fontSize: Double,
        fontLigatures: Bool = true,
        lineHeight: Double = ConchConfig.fallbackLineHeight,
        cursorStyle: CursorStyle = .block,
        cursorBlink: Bool = true,
        backgroundOpacity: Double = ConchConfig.fallbackBackgroundOpacity,
        backgroundBlur: Bool = false,
        dockedInputBar: Bool,
        optionAsAlt: OptionAsAltMode,
        copyOnSelect: Bool = false,
        customKeybindingCount: Int = 0,
        quickTerminalConfigured: Bool = false,
        secureKeyboardEntryEnabled: Bool = false,
        notificationsEnabled: Bool,
        notificationThresholdSeconds: Int,
        presetCount: Int,
        configWarnings: [DiagnosticsConfigWarning],
        primaryWindowCount: Int,
        secondaryWindowCount: Int,
        workspaceCount: Int,
        tabCount: Int,
        paneCount: Int,
        activeProcessCount: Int,
        fileDescriptorSoftLimit: UInt64,
        fileDescriptorHardLimit: UInt64
    ) {
        self.appVersion = appVersion
        self.appBuild = appBuild
        self.macOSVersion = macOSVersion
        self.architecture = architecture
        self.shell = shell
        self.shellIntegrationStaged = shellIntegrationStaged
        self.theme = theme
        self.themeName = themeName ?? theme.rawValue
        self.followSystemAppearance = followSystemAppearance
        self.effectiveTheme = effectiveTheme ?? theme
        self.effectiveThemeName = effectiveThemeName ?? (effectiveTheme ?? theme).rawValue
        self.customThemesLoaded = customThemesLoaded
        self.fontFamily = fontFamily
        self.fontSize = fontSize
        self.fontLigatures = fontLigatures
        self.lineHeight = lineHeight
        self.cursorStyle = cursorStyle
        self.cursorBlink = cursorBlink
        self.backgroundOpacity = backgroundOpacity
        self.backgroundBlur = backgroundBlur
        self.dockedInputBar = dockedInputBar
        self.optionAsAlt = optionAsAlt
        self.copyOnSelect = copyOnSelect
        self.customKeybindingCount = customKeybindingCount
        self.quickTerminalConfigured = quickTerminalConfigured
        self.secureKeyboardEntryEnabled = secureKeyboardEntryEnabled
        self.notificationsEnabled = notificationsEnabled
        self.notificationThresholdSeconds = notificationThresholdSeconds
        self.presetCount = presetCount
        self.configWarnings = configWarnings
        self.primaryWindowCount = primaryWindowCount
        self.secondaryWindowCount = secondaryWindowCount
        self.workspaceCount = workspaceCount
        self.tabCount = tabCount
        self.paneCount = paneCount
        self.activeProcessCount = activeProcessCount
        self.fileDescriptorSoftLimit = fileDescriptorSoftLimit
        self.fileDescriptorHardLimit = fileDescriptorHardLimit
    }

    var windowCount: Int {
        primaryWindowCount + secondaryWindowCount
    }
}

/// Formats `DiagnosticsSnapshot` into deterministic, copy-pasteable Markdown diagnostics.
nonisolated enum DiagnosticsBuilder {
    static var currentArchitecture: String {
        #if arch(arm64)
            return "arm64"
        #elseif arch(x86_64)
            return "x86_64"
        #else
            return "unknown"
        #endif
    }

    static func format(_ snapshot: DiagnosticsSnapshot) -> String {
        let fontSizeText: String
        if snapshot.fontSize.rounded() == snapshot.fontSize {
            fontSizeText = "\(Int(snapshot.fontSize))pt"
        } else {
            fontSizeText = String(format: "%.1fpt", snapshot.fontSize)
        }

        let fdHardText: String
        if snapshot.fileDescriptorHardLimit >= UInt64(Int64.max) {
            fdHardText = "unlimited"
        } else {
            fdHardText = "\(snapshot.fileDescriptorHardLimit)"
        }

        let sanitizedFontFamily = String(
            snapshot.fontFamily.unicodeScalars.filter {
                !CharacterSet.controlCharacters.contains($0)
                    && !CharacterSet.newlines.contains($0)
            }
        ).trimmingCharacters(in: .whitespaces)
        let displayFontFamily =
            sanitizedFontFamily.isEmpty ? ConchConfig.fallbackFontFamily : sanitizedFontFamily

        let sanitizedThemeName = Self.sanitizeSingleLine(
            snapshot.themeName,
            fallback: snapshot.theme.rawValue
        )
        let sanitizedEffectiveThemeName = Self.sanitizeSingleLine(
            snapshot.effectiveThemeName,
            fallback: snapshot.effectiveTheme.rawValue
        )

        let themeLine =
            (snapshot.followSystemAppearance && sanitizedThemeName != sanitizedEffectiveThemeName)
            ? "- theme: \(sanitizedThemeName) (following system → \(sanitizedEffectiveThemeName))"
            : "- theme: \(sanitizedThemeName)"

        var lines: [String] = [
            "Conch Diagnostics",
            "-----------------",
            "App: Conch \(snapshot.appVersion) (\(snapshot.appBuild))",
            "macOS: \(snapshot.macOSVersion)",
            "Architecture: \(snapshot.architecture)",
            "Shell: \(snapshot.shell.rawValue) (integration staged: \(snapshot.shellIntegrationStaged))",
            "File Descriptors (RLIMIT_NOFILE): soft=\(snapshot.fileDescriptorSoftLimit), hard=\(fdHardText)",
            "",
            "Config:",
            themeLine,
            "- custom_themes_loaded: \(snapshot.customThemesLoaded)",
            "- follow_system_appearance: \(snapshot.followSystemAppearance)",
            "- font: \(displayFontFamily) \(fontSizeText)",
            "- font_ligatures: \(snapshot.fontLigatures)",
            "- line_height: \(String(format: "%.2f", ConchConfig.clampedLineHeight(snapshot.lineHeight)))",
            "- cursor_style: \(snapshot.cursorStyle.rawValue)",
            "- cursor_blink: \(snapshot.cursorBlink)",
            "- background_opacity: \(String(format: "%.2f", ConchConfig.clampedBackgroundOpacity(snapshot.backgroundOpacity)))",
            "- background_blur: \(snapshot.backgroundBlur)",
            "- docked_input_bar: \(snapshot.dockedInputBar)",
            "- option_as_alt: \(snapshot.optionAsAlt.rawValue)",
            "- copy_on_select: \(snapshot.copyOnSelect)",
            "- custom_keybindings: \(snapshot.customKeybindingCount)",
            "- quick_terminal_configured: \(snapshot.quickTerminalConfigured)",
            "- secure_keyboard_entry: \(snapshot.secureKeyboardEntryEnabled)",
            "- notifications: \(snapshot.notificationsEnabled) (threshold: \(snapshot.notificationThresholdSeconds)s)",
            "- presets: \(snapshot.presetCount)",
            "- config_warnings: \(snapshot.configWarnings.count)",
        ]

        for warning in snapshot.configWarnings {
            lines.append("  - line \(warning.line): \(warning.message)")
        }

        lines.append(contentsOf: [
            "",
            "Session:",
            "- windows: \(snapshot.windowCount) (primary: \(snapshot.primaryWindowCount), secondary: \(snapshot.secondaryWindowCount))",
            "- workspaces: \(snapshot.workspaceCount)",
            "- tabs: \(snapshot.tabCount)",
            "- panes: \(snapshot.paneCount)",
            "- active_processes: \(snapshot.activeProcessCount)",
        ])

        return lines.joined(separator: "\n")
    }

    private static func sanitizeSingleLine(_ value: String, fallback: String) -> String {
        let cleaned = String(
            value.unicodeScalars.filter {
                !CharacterSet.controlCharacters.contains($0)
                    && !CharacterSet.newlines.contains($0)
            }
        ).trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? fallback : cleaned
    }
}
