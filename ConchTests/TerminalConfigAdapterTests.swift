import AppKit
import Foundation
import GhosttyTerminal
import Testing

@testable import Conch

@MainActor
struct TerminalConfigAdapterTests {
    @Test func backgroundHexMatchesAllThemePresets() {
        #expect(TerminalConfigAdapter.backgroundHex(for: .ghosttyDark) == "111216")
        #expect(TerminalConfigAdapter.backgroundHex(for: .catppuccinMocha) == "1E1E2E")
        #expect(TerminalConfigAdapter.backgroundHex(for: .tokyoNight) == "1A1B26")
    }

    @Test func backgroundRGBAndNSColorMatchThemeSpecs() {
        for preset in ConchThemePreset.allCases {
            var config = ConchConfig.default
            config.theme = preset

            let rgb = TerminalConfigAdapter.backgroundRGB(for: preset)
            let nsColor = TerminalConfigAdapter.backgroundNSColor(for: config)
            let srgb = nsColor.usingColorSpace(.sRGB)

            #expect(srgb != nil)
            if let srgb {
                #expect(abs(Double(srgb.redComponent) - rgb.red) < 0.001)
                #expect(abs(Double(srgb.greenComponent) - rgb.green) < 0.001)
                #expect(abs(Double(srgb.blueComponent) - rgb.blue) < 0.001)
                #expect(abs(Double(srgb.alphaComponent) - 1.0) < 0.001)
            }
        }

        let ghostty = TerminalConfigAdapter.backgroundRGB(for: .ghosttyDark)
        #expect(abs(ghostty.red - 17.0 / 255.0) < 0.0001)
        #expect(abs(ghostty.green - 18.0 / 255.0) < 0.0001)
        #expect(abs(ghostty.blue - 22.0 / 255.0) < 0.0001)
    }

    @Test func bootstrapperConfiguresBeforeMountAndIsIdempotent() {
        let tab = TerminalTab(name: "Server", kind: .server, initialCommand: "pnpm dev")
        let firstDir = URL(fileURLWithPath: "/tmp/first", isDirectory: true)
        let secondDir = URL(fileURLWithPath: "/tmp/second", isDirectory: true)

        var config = ConchConfig.default
        config.theme = .tokyoNight

        #expect(!tab.hasConfiguredSurface)
        TerminalSurfaceBootstrapper.configureIfNeeded(
            tab: tab,
            workingDirectory: firstDir,
            config: config,
            isActive: true
        )

        #expect(tab.hasConfiguredSurface)
        #expect(tab.terminalState.makePlatformView != nil)
        #expect(tab.terminalState.isSurfaceVisible == true)
        #expect(tab.terminalState.configuration.workingDirectory == firstDir.path)
        #expect(tab.terminalState.configuration.command == "pnpm dev")
        #expect(tab.terminalState.configuration.waitAfterCommand == true)
        #expect(tab.terminalState.configuration.resizeThrottleMilliseconds == 40)

        // Second call must be a no-op so an already-configured surface is never overwritten.
        TerminalSurfaceBootstrapper.configureIfNeeded(
            tab: tab,
            workingDirectory: secondDir,
            config: .default,
            isActive: false
        )

        #expect(tab.terminalState.configuration.workingDirectory == firstDir.path)
        #expect(tab.terminalState.isSurfaceVisible == true)
    }

    @Test func appStatePreConfiguresTabsBeforeMount() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("conch-bootstrap-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let suiteName = "conch.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let state = AppState(
            userDefaults: defaults,
            configURL: root.appendingPathComponent("config.toml"),
            loadPersistedWorkspaces: false
        )

        let workspace = state.addWorkspace(url: root)
        #expect(workspace.tabs.count == 1)
        #expect(workspace.tabs[0].hasConfiguredSurface)
        #expect(workspace.tabs[0].terminalState.makePlatformView != nil)

        let added = state.addTab(to: workspace)
        #expect(added.hasConfiguredSurface)
        #expect(added.terminalState.configuration.workingDirectory == root.standardizedFileURL.path)
        #expect(added.terminalState.makePlatformView != nil)
    }
}
