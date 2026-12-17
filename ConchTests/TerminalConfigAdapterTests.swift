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

    @Test func dockedModeFileSyncWritesAtomicFlagAndEnvironmentExportsMode() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory
            .appendingPathComponent("conch-docked-mode-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let modeURL = root.appendingPathComponent("nested/docked-mode")

        ConchShellIntegration.syncDockedModeFile(enabled: true, url: modeURL)
        #expect(try String(contentsOf: modeURL, encoding: .utf8) == "1\n")
        ConchShellIntegration.syncDockedModeFile(enabled: false, url: modeURL)
        #expect(try String(contentsOf: modeURL, encoding: .utf8) == "0\n")

        let defaultURL = ConchShellIntegration.defaultDockedModeFileURL()
        #expect(defaultURL.lastPathComponent == "docked-mode")
        #expect(defaultURL.path.hasSuffix("com.Verzional.Conch/shell-integration/docked-mode"))

        let staged = URL(fileURLWithPath: "/tmp/conch-zsh", isDirectory: true)
        let classicEnv = ConchShellIntegration.environmentVariables(
            tabKind: .shell,
            initialCommand: nil,
            defaultShell: "/bin/zsh",
            dockedInputBar: false,
            dockedModeFilePath: modeURL.path,
            userEnvironment: ["SHELL": "/bin/zsh"],
            stagedDirectoryURL: staged
        )
        #expect(classicEnv["CONCH_DOCKED_INPUT"] == "0")
        #expect(classicEnv["CONCH_DOCKED_MODE_FILE"] == modeURL.path)

        let dockedEnv = ConchShellIntegration.environmentVariables(
            tabKind: .shell,
            initialCommand: nil,
            defaultShell: "/bin/zsh",
            userEnvironment: ["SHELL": "/bin/zsh"],
            stagedDirectoryURL: staged
        )
        #expect(dockedEnv["CONCH_DOCKED_INPUT"] == "1")
        #expect(dockedEnv["CONCH_DOCKED_MODE_FILE"] == nil)
    }

    @Test func bootstrapperStartsClassicTabsWithTerminalOwnedInput() {
        var config = ConchConfig.default
        config.defaultShell = "/bin/zsh"
        config.dockedInputBar = false

        let tab = TerminalTab(name: "Shell", kind: .shell, initialCommand: nil)
        TerminalSurfaceBootstrapper.configureIfNeeded(
            tab: tab,
            workingDirectory: URL(fileURLWithPath: "/tmp", isDirectory: true),
            config: config,
            isActive: true
        )
        let view = tab.terminalState.makePlatformView?() as? ConchTerminalView
        #expect(view?.isDockedInputActive == false)
        #expect(tab.terminalState.configuration.envVars["CONCH_DOCKED_INPUT"] == "0")
        #expect(tab.terminalState.configuration.envVars["CONCH_DOCKED_MODE_FILE"] != nil)
    }

    @Test func bootstrapperConfiguresBeforeMountAndIsIdempotent() {
        let tab = TerminalTab(name: "Server", kind: .server, initialCommand: "pnpm dev")
        let firstDir = URL(fileURLWithPath: "/tmp/first", isDirectory: true)
        let secondDir = URL(fileURLWithPath: "/tmp/second", isDirectory: true)

        var config = ConchConfig.default
        config.theme = .tokyoNight
        config.defaultShell = "/bin/zsh"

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
        let expectedCommand = ConchShellIntegration.launchCommand(
            tabKind: .server,
            initialCommand: "pnpm dev",
            defaultShell: config.normalizedDefaultShell
        )
        #expect(tab.terminalState.configuration.command == expectedCommand)
        #expect(tab.terminalState.configuration.command == "/bin/zsh -l")
        #expect(tab.terminalState.configuration.envVars["CONCH_INITIAL_COMMAND"] == "pnpm dev")
        #expect(tab.terminalState.configuration.envVars["ZDOTDIR"] != nil)
        #expect(tab.terminalState.configuration.waitAfterCommand == nil)
        #expect(tab.terminalState.configuration.resizeThrottleMilliseconds == 40)
        #expect(tab.terminalState.configuration.scrollBehavior == .settlesOnRow)
        #expect(tab.terminalState.controller.lastConfigurationIssue == nil)
        #expect(tab.terminalState.renderedConfig.contains("window-padding-y = 6,0"))

        let runningView = tab.terminalState.makePlatformView?() as? ConchTerminalView
        #expect(runningView?.isDockedInputActive == false)

        // Second call must be a no-op so an already-configured surface is never overwritten.
        TerminalSurfaceBootstrapper.configureIfNeeded(
            tab: tab,
            workingDirectory: secondDir,
            config: .default,
            isActive: false
        )

        #expect(tab.terminalState.configuration.workingDirectory == firstDir.path)
        #expect(tab.terminalState.isSurfaceVisible == true)

        // Idle restored Agent/Server tabs start in docked input mode with no initial command.
        let idleAgent = TerminalTab(name: "Agent", kind: .agent, initialCommand: nil)
        TerminalSurfaceBootstrapper.configureIfNeeded(
            tab: idleAgent,
            workingDirectory: firstDir,
            config: config,
            isActive: true
        )
        #expect(idleAgent.terminalState.configuration.command == "/bin/zsh -l")
        #expect(idleAgent.terminalState.configuration.envVars["CONCH_INITIAL_COMMAND"] == nil)
        #expect(idleAgent.terminalState.configuration.envVars["ZDOTDIR"] != nil)
        let dockedAgentView = idleAgent.terminalState.makePlatformView?() as? ConchTerminalView
        #expect(dockedAgentView?.isDockedInputActive == true)

        // Non-zsh shells keep the `-lic '...; exec <shell> -l'` fallback for initial commands.
        var bashConfig = config
        bashConfig.defaultShell = "/bin/bash"
        let bashServer = TerminalTab(name: "Server", kind: .server, initialCommand: "pnpm dev")
        TerminalSurfaceBootstrapper.configureIfNeeded(
            tab: bashServer,
            workingDirectory: firstDir,
            config: bashConfig,
            isActive: true
        )
        #expect(
            bashServer.terminalState.configuration.command
                == "/bin/bash -lic 'pnpm dev; exec '\\''/bin/bash'\\'' -l'"
        )
        #expect(bashServer.terminalState.configuration.envVars.isEmpty)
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
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: root.appendingPathComponent("conch.sqlite"),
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

    @Test func monospacedNSFontAlwaysResolvesFixedPitchFont() {
        let families = ["SF Mono", "sf mono", "JetBrains Mono", "Menlo", "", "DefinitelyNotAFont"]

        for family in families {
            var config = ConchConfig.default
            config.fontFamily = family
            config.fontSize = 14

            let resolved = TerminalConfigAdapter.monospacedNSFont(for: config)
            #expect(resolved.isFixedPitch, "Expected fixed-pitch font for family '\(family)'")
            #expect(abs(resolved.pointSize - 14) < 0.01)
            #expect(resolved.fontName != NSFont.systemFont(ofSize: 14).fontName)
        }

        // Menlo is bundled on every macOS machine and must resolve to Menlo directly.
        var menloConfig = ConchConfig.default
        menloConfig.fontFamily = "Menlo"
        menloConfig.fontSize = 15
        let menlo = TerminalConfigAdapter.monospacedNSFont(for: menloConfig)
        #expect(menlo.isFixedPitch)
        #expect(menlo.familyName?.localizedCaseInsensitiveContains("Menlo") == true)
        #expect(abs(menlo.pointSize - 15) < 0.01)
    }

    @Test func bootStateRevealsIntegratedTabAfterShellReadySignal() {
        var boot = TerminalSurfaceBootState(usesShellIntegration: true)
        #expect(!boot.isReady)

        // Non-zero layout alone does not schedule reveal for integrated zsh tabs.
        let layoutTrigger = boot.surfaceDidLayoutNonZero()
        #expect(layoutTrigger == .none)
        #expect(!boot.isReady)

        let trigger = boot.receivedShellReadySignal()
        #expect(
            trigger
                == .scheduleReveal(
                    delayMilliseconds: TerminalSurfaceBootState.integratedPostSignalDelayMilliseconds
                )
        )
        #expect(!boot.isReady)
        // Duplicate shell-ready signals while already scheduled are no-ops.
        let duplicateSignal = boot.receivedShellReadySignal()
        #expect(duplicateSignal == .none)

        let didReveal = boot.revealTimerFired()
        #expect(didReveal)
        #expect(boot.isReady)
        // Subsequent signals and timers are idempotent once uncovered.
        let secondReveal = boot.revealTimerFired()
        let lateSafety = boot.safetyTimeoutFired()
        let lateSignal = boot.receivedShellReadySignal()
        #expect(!secondReveal)
        #expect(!lateSafety)
        #expect(lateSignal == .none)
    }

    @Test func bootStateRevealsNonIntegratedTabOnLayoutAndUncoversImmediatelyOnCommand() {
        var serverBoot = TerminalSurfaceBootState(usesShellIntegration: false)
        #expect(!serverBoot.isReady)
        let ignoredShellSignal = serverBoot.receivedShellReadySignal()
        #expect(ignoredShellSignal == .none)
        let layoutTrigger = serverBoot.surfaceDidLayoutNonZero()
        #expect(
            layoutTrigger
                == .scheduleReveal(
                    delayMilliseconds: TerminalSurfaceBootState.nonIntegratedFirstFrameDelayMilliseconds
                )
        )
        let didReveal = serverBoot.revealTimerFired()
        #expect(didReveal)
        #expect(serverBoot.isReady)

        // Immediate escape hatch when user submits a command before boot finishes.
        var fastTypistBoot = TerminalSurfaceBootState(usesShellIntegration: true)
        let submitTrigger = fastTypistBoot.userSubmittedCommand()
        #expect(submitTrigger == .revealImmediately)
        #expect(fastTypistBoot.isReady)
        let secondSubmitTrigger = fastTypistBoot.userSubmittedCommand()
        #expect(secondSubmitTrigger == .none)
    }

    @Test func bootStateSafetyTimeoutAndPersistenceAcrossTabSwitches() {
        var slowBoot = TerminalSurfaceBootState(usesShellIntegration: true)
        #expect(TerminalSurfaceBootState.safetyTimeoutMilliseconds == 220)
        let didTimeoutReveal = slowBoot.safetyTimeoutFired()
        #expect(didTimeoutReveal)
        #expect(slowBoot.isReady)
        let secondTimeout = slowBoot.safetyTimeoutFired()
        #expect(!secondTimeout)

        // Re-initializing from an already-booted tab stays uncovered with zero veil.
        var switchedBack = TerminalSurfaceBootState(
            usesShellIntegration: true,
            initiallyReady: true
        )
        #expect(switchedBack.isReady)
        let signalTrigger = switchedBack.receivedShellReadySignal()
        let layoutTrigger = switchedBack.surfaceDidLayoutNonZero()
        let submitTrigger = switchedBack.userSubmittedCommand()
        #expect(signalTrigger == .none)
        #expect(layoutTrigger == .none)
        #expect(submitTrigger == .none)
    }
}
