import Foundation
import Testing

@testable import Conch

@MainActor
struct DiagnosticsBuilderTests {
    @Test func formatIncludesExpectedFieldsAndConfigWarningLineNumbers() {
        let snapshot = DiagnosticsSnapshot(
            appVersion: "1.2.0",
            appBuild: "42",
            macOSVersion: "Version 15.4 (Build 24E248)",
            architecture: "arm64",
            shell: .zsh,
            shellIntegrationStaged: true,
            theme: .tokyoNight,
            fontFamily: "JetBrains Mono",
            fontSize: 13.0,
            fontLigatures: false,
            lineHeight: 1.15,
            cursorStyle: .bar,
            cursorBlink: false,
            backgroundOpacity: 0.9,
            backgroundBlur: true,
            dockedInputBar: true,
            optionAsAlt: .left,
            copyOnSelect: true,
            customKeybindingCount: 2,
            quickTerminalConfigured: true,
            notificationsEnabled: true,
            notificationThresholdSeconds: 5,
            presetCount: 3,
            configWarnings: [
                DiagnosticsConfigWarning(line: 7, message: "Unknown key 'bogus_key'"),
                DiagnosticsConfigWarning(line: 14, message: "Malformed line (expected 'key = value')"),
            ],
            primaryWindowCount: 1,
            secondaryWindowCount: 2,
            workspaceCount: 4,
            tabCount: 9,
            paneCount: 12,
            activeProcessCount: 2,
            fileDescriptorSoftLimit: 10_240,
            fileDescriptorHardLimit: UInt64(Int64.max)
        )

        let report = DiagnosticsBuilder.format(snapshot)

        #expect(report.contains("App: Conch 1.2.0 (42)"))
        #expect(report.contains("macOS: Version 15.4 (Build 24E248)"))
        #expect(report.contains("Architecture: arm64"))
        #expect(report.contains("Shell: zsh (integration staged: true)"))
        #expect(report.contains("File Descriptors (RLIMIT_NOFILE): soft=10240, hard=unlimited"))
        #expect(report.contains("- theme: tokyo-night"))
        #expect(report.contains("- custom_themes_loaded: 0"))
        #expect(report.contains("- follow_system_appearance: false"))
        #expect(report.contains("- font: JetBrains Mono 13pt"))
        #expect(report.contains("- font_ligatures: false"))
        #expect(report.contains("- line_height: 1.15"))
        #expect(report.contains("- cursor_style: bar"))
        #expect(report.contains("- cursor_blink: false"))
        #expect(report.contains("- background_opacity: 0.90"))
        #expect(report.contains("- background_blur: true"))
        #expect(report.contains("- docked_input_bar: true"))
        #expect(report.contains("- option_as_alt: left"))
        #expect(report.contains("- copy_on_select: true"))
        #expect(report.contains("- custom_keybindings: 2"))
        #expect(report.contains("- quick_terminal_configured: true"))
        #expect(report.contains("- secure_keyboard_entry: false"))
        #expect(report.contains("- notifications: true (threshold: 5s)"))
        #expect(report.contains("- presets: 3"))
        #expect(report.contains("- config_warnings: 2"))
        #expect(report.contains("  - line 7: Unknown key 'bogus_key'"))
        #expect(report.contains("  - line 14: Malformed line (expected 'key = value')"))
        #expect(report.contains("- windows: 3 (primary: 1, secondary: 2)"))
        #expect(report.contains("- workspaces: 4"))
        #expect(report.contains("- tabs: 9"))
        #expect(report.contains("- panes: 12"))
        #expect(report.contains("- active_processes: 2"))

        let followingSnapshot = DiagnosticsSnapshot(
            appVersion: "1.2.0",
            appBuild: "42",
            macOSVersion: "Version 15.4 (Build 24E248)",
            architecture: "arm64",
            shell: .zsh,
            shellIntegrationStaged: true,
            theme: .tokyoNight,
            followSystemAppearance: true,
            effectiveTheme: .tokyoNightDay,
            fontFamily: "SF Mono",
            fontSize: 13.0,
            dockedInputBar: true,
            optionAsAlt: .off,
            secureKeyboardEntryEnabled: true,
            notificationsEnabled: true,
            notificationThresholdSeconds: 5,
            presetCount: 1,
            configWarnings: [],
            primaryWindowCount: 1,
            secondaryWindowCount: 0,
            workspaceCount: 1,
            tabCount: 1,
            paneCount: 1,
            activeProcessCount: 0,
            fileDescriptorSoftLimit: 10_240,
            fileDescriptorHardLimit: UInt64(Int64.max)
        )
        let followingReport = DiagnosticsBuilder.format(followingSnapshot)
        #expect(followingReport.contains("- theme: tokyo-night (following system → tokyo-night-day)"))
        #expect(followingReport.contains("- follow_system_appearance: true"))
        #expect(followingReport.contains("- cursor_style: block"))
        #expect(followingReport.contains("- cursor_blink: true"))
        #expect(followingReport.contains("- font_ligatures: true"))
        #expect(followingReport.contains("- line_height: 1.00"))
        #expect(followingReport.contains("- background_opacity: 1.00"))
        #expect(followingReport.contains("- background_blur: false"))
        #expect(followingReport.contains("- copy_on_select: false"))
        #expect(followingReport.contains("- custom_keybindings: 0"))
        #expect(followingReport.contains("- quick_terminal_configured: false"))
        #expect(followingReport.contains("- secure_keyboard_entry: true"))
    }

    @Test func coordinatorDiagnosticsReportExcludesWorkspacePathsAndSecrets() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("conch-diag-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let secretWorkspaceName = "super-secret-client-repo-\(UUID().uuidString)"
        let secretWorkspaceURL = root.appendingPathComponent(secretWorkspaceName, isDirectory: true)
        try FileManager.default.createDirectory(at: secretWorkspaceURL, withIntermediateDirectories: true)

        let configURL = root.appendingPathComponent("config.toml")
        try """
        font_family = "JetBrains\\nMono\u{0007}"
        font_size = "SECRET_FONT_SIZE_VALUE"
        theme = "SECRET_THEME_VALUE"
        notifications_enabled = "SECRET_BOOL_VALUE"
        notification_threshold_seconds = "SECRET_THRESHOLD_VALUE"
        option_as_alt = "SECRET_ALT_VALUE"
        unknown_secret_key = "TOP_SECRET_TOKEN_VALUE_999"
        [secret_section_TOKEN_123]
        nested = "SECRET_NESTED"
        """.write(to: configURL, atomically: true, encoding: .utf8)

        let (defaults, suiteName) = TestFixtures.makeIsolatedUserDefaults(
            prefix: "com.conch.tests.diag"
        )
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let coordinator = AppWindowCoordinator(
            userDefaults: defaults,
            configURL: configURL,
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: root.appendingPathComponent("conch.sqlite"),
            startWatchingWorkspaces: false,
            secureKeyboardEntry: SecureKeyboardEntryController(
                userDefaults: defaults,
                isAppActive: false,
                enableHook: { noErr },
                disableHook: { noErr },
                isSystemEnabledHook: { false }
            )
        )
        coordinator.secureKeyboardEntry.setEnabled(true)

        let primary = coordinator.makeWindowState(windowID: UUID())
        let ws = primary.addWorkspace(url: secretWorkspaceURL)
        ws.activeTab?.focusedPane.isCommandRunning = true

        let report = coordinator.buildDiagnosticsReport()

        #expect(report.contains("- font: JetBrainsMono 13pt"))
        #expect(report.contains("- copy_on_select: false"))
        #expect(report.contains("- custom_keybindings: 0"))
        #expect(report.contains("- secure_keyboard_entry: true"))
        #expect(report.contains("- config_warnings: 7"))
        #expect(report.contains("Invalid font_size"))
        #expect(report.contains("Unknown theme"))
        #expect(report.contains("Invalid boolean value"))
        #expect(report.contains("Invalid notification_threshold_seconds"))
        #expect(report.contains("Invalid option_as_alt"))
        #expect(report.contains("Unknown key"))
        #expect(report.contains("Unknown section"))
        #expect(report.contains("- active_processes: 1"))

        // Privacy assertions: never leak workspace filesystem paths or raw config values/sections.
        #expect(!report.contains(secretWorkspaceName))
        #expect(!report.contains(secretWorkspaceURL.path))
        #expect(!report.contains("SECRET_FONT_SIZE_VALUE"))
        #expect(!report.contains("SECRET_THEME_VALUE"))
        #expect(!report.contains("SECRET_BOOL_VALUE"))
        #expect(!report.contains("SECRET_THRESHOLD_VALUE"))
        #expect(!report.contains("SECRET_ALT_VALUE"))
        #expect(!report.contains("TOP_SECRET_TOKEN_VALUE_999"))
        #expect(!report.contains("unknown_secret_key"))
        #expect(!report.contains("secret_section_TOKEN_123"))
        #expect(!report.contains("SECRET_NESTED"))
        #expect(!report.contains("\u{0007}"))
    }
}
