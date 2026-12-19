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
    let fontFamily: String
    let fontSize: Double
    let dockedInputBar: Bool
    let optionAsAlt: OptionAsAltMode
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
            "- theme: \(snapshot.theme.rawValue)",
            "- font: \(displayFontFamily) \(fontSizeText)",
            "- docked_input_bar: \(snapshot.dockedInputBar)",
            "- option_as_alt: \(snapshot.optionAsAlt.rawValue)",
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
}
