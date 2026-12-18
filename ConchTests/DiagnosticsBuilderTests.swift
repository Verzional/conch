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
            dockedInputBar: true,
            optionAsAlt: .left,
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
        #expect(report.contains("- font: JetBrains Mono 13pt"))
        #expect(report.contains("- docked_input_bar: true"))
        #expect(report.contains("- option_as_alt: left"))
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
        theme = "catppuccin-mocha"
        unknown_secret_key = "TOP_SECRET_TOKEN_VALUE_999"
        """.write(to: configURL, atomically: true, encoding: .utf8)

        let suiteName = "com.conch.tests.diag.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)

        let coordinator = AppWindowCoordinator(
            userDefaults: defaults,
            configURL: configURL,
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: root.appendingPathComponent("conch.sqlite"),
            startWatchingWorkspaces: false
        )

        let primary = coordinator.makeWindowState(windowID: UUID())
        let ws = primary.addWorkspace(url: secretWorkspaceURL)
        ws.activeTab?.focusedPane.isCommandRunning = true

        let report = coordinator.buildDiagnosticsReport()

        #expect(report.contains("- theme: catppuccin-mocha"))
        #expect(report.contains("- config_warnings: 1"))
        #expect(report.contains("line 2:"))
        #expect(report.contains("- active_processes: 1"))

        // Privacy assertions: never leak workspace filesystem paths or raw config values.
        #expect(!report.contains(secretWorkspaceName))
        #expect(!report.contains(secretWorkspaceURL.path))
        #expect(!report.contains("TOP_SECRET_TOKEN_VALUE_999"))
    }
}
