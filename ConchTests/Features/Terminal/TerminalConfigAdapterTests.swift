import AppKit
import Foundation
import GhosttyTerminal
import Testing

@testable import Conch

@MainActor
struct TerminalConfigAdapterTests {
    @Test func backgroundHexMatchesAllThemePresets() {
        #expect(TerminalConfigAdapter.backgroundHex(for: .conchAbyss) == "161520")
        #expect(TerminalConfigAdapter.backgroundHex(for: .ghosttyDark) == "282C34")
        #expect(TerminalConfigAdapter.backgroundHex(for: .tokyoNight) == "1A1B26")
        #expect(TerminalConfigAdapter.backgroundHex(for: .catppuccinMocha) == "1E1E2E")
        #expect(TerminalConfigAdapter.backgroundHex(for: .dracula) == "282A36")
        #expect(TerminalConfigAdapter.backgroundHex(for: .nightOwl) == "011627")
        #expect(TerminalConfigAdapter.backgroundHex(for: .gruvboxDark) == "282828")
        #expect(TerminalConfigAdapter.backgroundHex(for: .conchPearl) == "FAF8F6")
        #expect(TerminalConfigAdapter.backgroundHex(for: .tomorrowLight) == "FFFFFF")
        #expect(TerminalConfigAdapter.backgroundHex(for: .tokyoNightDay) == "E1E2E7")
        #expect(TerminalConfigAdapter.backgroundHex(for: .catppuccinLatte) == "EFF1F5")
        #expect(TerminalConfigAdapter.backgroundHex(for: .alucard) == "FFFBEB")
        #expect(TerminalConfigAdapter.backgroundHex(for: .lightOwl) == "FBFBFB")
        #expect(TerminalConfigAdapter.backgroundHex(for: .gruvboxLight) == "FBF1C7")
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

        let conch = TerminalConfigAdapter.backgroundRGB(for: .conchAbyss)
        #expect(abs(conch.red - 22.0 / 255.0) < 0.0001)
        #expect(abs(conch.green - 21.0 / 255.0) < 0.0001)
        #expect(abs(conch.blue - 32.0 / 255.0) < 0.0001)

        let ghostty = TerminalConfigAdapter.backgroundRGB(for: .ghosttyDark)
        #expect(abs(ghostty.red - 40.0 / 255.0) < 0.0001)
        #expect(abs(ghostty.green - 44.0 / 255.0) < 0.0001)
        #expect(abs(ghostty.blue - 52.0 / 255.0) < 0.0001)
    }

    @Test func dockedModeFileSyncWritesAtomicFlagAndEnvironmentExportsMode() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory
            .appendingPathComponent("conch-docked-mode-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let modeURL = root.appendingPathComponent("nested/docked-mode")

        ConchShellIntegration.syncDockedModeFile(enabled: true, url: modeURL)
        #expect(try String(contentsOf: modeURL, encoding: .utf8) == "1\n")
        let dirMode =
            (try fm.attributesOfItem(atPath: modeURL.deletingLastPathComponent().path)[.posixPermissions]
            as? NSNumber)?.intValue
        let fileMode = (try fm.attributesOfItem(atPath: modeURL.path)[.posixPermissions] as? NSNumber)?.intValue
        #expect(dirMode == 0o700)
        #expect(fileMode == 0o600)

        ConchShellIntegration.syncDockedModeFile(enabled: false, url: modeURL)
        #expect(try String(contentsOf: modeURL, encoding: .utf8) == "0\n")

        let defaultURL = ConchShellIntegration.defaultDockedModeFileURL()
        #expect(defaultURL.lastPathComponent == "docked-mode")
        #expect(defaultURL.path.hasSuffix("Library/Caches/com.Verzional.Conch/shell-integration/docked-mode"))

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
        #expect(classicEnv["CONCH_INITIAL_COMMAND"] == "")
        #expect(classicEnv["CONCH_RESTORE_SCROLLBACK_FILE"] == "")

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
        let view = tab.focusedPane.terminalState.makePlatformView?() as? ConchTerminalView
        #expect(view?.isDockedInputActive == false)
        #expect(tab.focusedPane.terminalState.configuration.envVars["CONCH_DOCKED_INPUT"] == "0")
        #expect(tab.focusedPane.terminalState.configuration.envVars["CONCH_DOCKED_MODE_FILE"] != nil)
    }

    @Test func bootstrapperConfiguresBeforeMountAndIsIdempotent() throws {
        let tab = TerminalTab(name: "Server", kind: .server, initialCommand: "pnpm dev")
        let firstDir = URL(fileURLWithPath: "/tmp/first", isDirectory: true)
        let secondDir = URL(fileURLWithPath: "/tmp/second", isDirectory: true)

        var config = ConchConfig.default
        config.theme = .tokyoNight
        config.defaultShell = "/bin/zsh"

        #expect(!tab.focusedPane.hasConfiguredSurface)
        TerminalSurfaceBootstrapper.configureIfNeeded(
            tab: tab,
            workingDirectory: firstDir,
            config: config,
            isActive: true
        )

        #expect(tab.focusedPane.hasConfiguredSurface)
        #expect(tab.focusedPane.terminalState.makePlatformView != nil)
        #expect(tab.focusedPane.terminalState.isSurfaceVisible == true)
        #expect(tab.focusedPane.terminalState.configuration.workingDirectory == firstDir.path)
        let expectedCommand = ConchShellIntegration.launchCommand(
            tabKind: .server,
            initialCommand: "pnpm dev",
            defaultShell: config.normalizedDefaultShell
        )
        #expect(tab.focusedPane.terminalState.configuration.command == expectedCommand)
        #expect(tab.focusedPane.terminalState.configuration.command == "/bin/zsh -l")
        #expect(
            tab.focusedPane.terminalState.configuration.envVars["CONCH_INITIAL_COMMAND"]
                == "pnpm dev"
        )
        #expect(tab.focusedPane.terminalState.configuration.envVars["ZDOTDIR"] != nil)
        #expect(tab.focusedPane.terminalState.configuration.waitAfterCommand == nil)
        #expect(tab.focusedPane.terminalState.configuration.resizeThrottleMilliseconds == 40)
        #expect(tab.focusedPane.terminalState.configuration.scrollBehavior == .settlesOnRow)
        #expect(tab.focusedPane.terminalState.controller.lastConfigurationIssue == nil)
        #expect(tab.focusedPane.terminalState.renderedConfig.contains("window-padding-y = 6,0"))

        let runningView = tab.focusedPane.terminalState.makePlatformView?() as? ConchTerminalView
        #expect(runningView?.isDockedInputActive == false)

        // Second call must be a no-op so an already-configured surface is never overwritten.
        TerminalSurfaceBootstrapper.configureIfNeeded(
            tab: tab,
            workingDirectory: secondDir,
            config: .default,
            isActive: false
        )

        #expect(tab.focusedPane.terminalState.configuration.workingDirectory == firstDir.path)
        #expect(tab.focusedPane.terminalState.isSurfaceVisible == true)

        // Idle restored Agent/Server tabs start in docked input mode with no initial command.
        let idleAgent = TerminalTab(name: "Agent", kind: .agent, initialCommand: nil)
        TerminalSurfaceBootstrapper.configureIfNeeded(
            tab: idleAgent,
            workingDirectory: firstDir,
            config: config,
            isActive: true
        )
        #expect(idleAgent.focusedPane.terminalState.configuration.command == "/bin/zsh -l")
        #expect(
            idleAgent.focusedPane.terminalState.configuration.envVars["CONCH_INITIAL_COMMAND"]
                == ""
        )
        #expect(
            idleAgent.focusedPane.terminalState.configuration.envVars[
                "CONCH_RESTORE_SCROLLBACK_FILE"] == ""
        )
        #expect(idleAgent.focusedPane.terminalState.configuration.envVars["ZDOTDIR"] != nil)
        let dockedAgentView =
            idleAgent.focusedPane.terminalState.makePlatformView?() as? ConchTerminalView
        #expect(dockedAgentView?.isDockedInputActive == true)

        // Bash receives first-class `--rcfile ... -i` integration and env vars.
        let stagedBashDir = try #require(
            ConchShellIntegration.preparedStagingDirectory(defaultShell: "/bin/bash", bundle: .main)
        )
        #expect(
            FileManager.default.fileExists(
                atPath: stagedBashDir.appendingPathComponent(".bashrc").path
            )
        )
        #expect(
            FileManager.default.fileExists(
                atPath: stagedBashDir.appendingPathComponent("conch-integration").path
            )
        )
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
            bashServer.focusedPane.terminalState.configuration.command?.contains(
                "/bin/bash --rcfile ") == true
        )
        #expect(bashServer.focusedPane.terminalState.configuration.command?.contains(" -i") == true)
        #expect(
            bashServer.focusedPane.terminalState.configuration.envVars[
                "CONCH_SHELL_INTEGRATION_DIR"] != nil
        )
        #expect(
            bashServer.focusedPane.terminalState.configuration.envVars[
                "BASH_SILENCE_DEPRECATION_WARNING"] == "1"
        )
        #expect(
            bashServer.focusedPane.terminalState.configuration.envVars["CONCH_INITIAL_COMMAND"]
                == "pnpm dev"
        )

        // Fish receives first-class `-l` launch and XDG_DATA_DIRS injection from Bundle.main.
        let stagedFishDir = try #require(
            ConchShellIntegration.preparedStagingDirectory(
                defaultShell: "/opt/homebrew/bin/fish",
                bundle: .main
            )
        )
        #expect(
            FileManager.default.fileExists(
                atPath:
                    stagedFishDir
                    .appendingPathComponent("fish/vendor_conf.d/conch-integration.fish").path
            )
        )
        var fishConfig = config
        fishConfig.defaultShell = "/opt/homebrew/bin/fish"
        let fishTab = TerminalTab(name: "Shell", kind: .shell, initialCommand: nil)
        TerminalSurfaceBootstrapper.configureIfNeeded(
            tab: fishTab,
            workingDirectory: firstDir,
            config: fishConfig,
            isActive: true
        )
        #expect(fishTab.focusedPane.terminalState.configuration.command == "/opt/homebrew/bin/fish -l")
        #expect(
            fishTab.focusedPane.terminalState.configuration.envVars["CONCH_FISH_XDG_DIR"] != nil
        )
        #expect(fishTab.focusedPane.terminalState.configuration.envVars["XDG_DATA_DIRS"] != nil)
        let fishView = fishTab.focusedPane.terminalState.makePlatformView?() as? ConchTerminalView
        #expect(fishView?.isDockedInputActive == true)

        // Unsupported shells gracefully fall back with empty env, raw PTY ownership, and `-lic` wrapper.
        var nuConfig = config
        nuConfig.defaultShell = "/opt/homebrew/bin/nu"
        let nuServer = TerminalTab(name: "Server", kind: .server, initialCommand: "pnpm dev")
        TerminalSurfaceBootstrapper.configureIfNeeded(
            tab: nuServer,
            workingDirectory: firstDir,
            config: nuConfig,
            isActive: true
        )
        #expect(
            nuServer.focusedPane.terminalState.configuration.command
                == "/opt/homebrew/bin/nu -lic 'pnpm dev\nexec /opt/homebrew/bin/nu -l'"
        )
        #expect(nuServer.focusedPane.terminalState.configuration.envVars.isEmpty)

        let nuIdle = TerminalTab(name: "Shell", kind: .shell, initialCommand: nil)
        TerminalSurfaceBootstrapper.configureIfNeeded(
            tab: nuIdle,
            workingDirectory: firstDir,
            config: nuConfig,
            isActive: true
        )
        #expect(nuIdle.focusedPane.terminalState.configuration.command == "/opt/homebrew/bin/nu")
        #expect(nuIdle.focusedPane.terminalState.configuration.envVars.isEmpty)
        let nuView = nuIdle.focusedPane.terminalState.makePlatformView?() as? ConchTerminalView
        #expect(nuView?.isDockedInputActive == false)
    }

    @Test func appStatePreConfiguresTabsBeforeMount() throws {
        let root = try TestFixtures.makeTempDirectory(prefix: "conch-bootstrap")
        defer { try? FileManager.default.removeItem(at: root) }

        let (defaults, suiteName) = TestFixtures.makeIsolatedUserDefaults()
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
        #expect(workspace.tabs[0].focusedPane.hasConfiguredSurface)
        #expect(workspace.tabs[0].focusedPane.terminalState.makePlatformView != nil)

        let added = state.addTab(to: workspace)
        #expect(added.focusedPane.hasConfiguredSurface)
        #expect(
            added.focusedPane.terminalState.configuration.workingDirectory
                == root.standardizedFileURL.path
        )
        #expect(added.focusedPane.terminalState.makePlatformView != nil)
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

        // Menlo and Courier New are bundled on every macOS machine and must resolve to their families.
        for builtInFamily in ["Menlo", "Courier New"] {
            var builtInConfig = ConchConfig.default
            builtInConfig.fontFamily = builtInFamily
            builtInConfig.fontSize = 15
            let font = TerminalConfigAdapter.monospacedNSFont(for: builtInConfig)
            #expect(font.isFixedPitch)
            #expect(font.familyName?.localizedCaseInsensitiveContains(builtInFamily) == true)
            #expect(abs(font.pointSize - 15) < 0.01)
        }

        // SF Mono must resolve via `NSFont.monospacedSystemFont`, never `NSFont(name:)`.
        var sfMonoConfig = ConchConfig.default
        sfMonoConfig.fontFamily = "SF Mono"
        sfMonoConfig.fontSize = 14
        let sfMono = TerminalConfigAdapter.monospacedNSFont(for: sfMonoConfig)
        let expectedSystemMono = NSFont.monospacedSystemFont(ofSize: 14, weight: .regular)
        #expect(sfMono.fontName == expectedSystemMono.fontName)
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

    @Test func liveBashSurfaceLoadsStagedRcfileWithoutLoginBanner() async throws {
        var config = ConchConfig.default
        config.defaultShell = "/bin/bash"
        config.dockedInputBar = true

        let tab = TerminalTab(name: "Bash", kind: .shell, initialCommand: nil)
        TerminalSurfaceBootstrapper.configureIfNeeded(
            tab: tab,
            workingDirectory: URL(fileURLWithPath: "/tmp", isDirectory: true),
            config: config,
            isActive: true
        )

        let state = tab.focusedPane.terminalState
        #expect(state.configuration.command?.contains("--rcfile ") == true)
        #expect(state.configuration.envVars["BASH_SILENCE_DEPRECATION_WARNING"] == "1")

        let view = try #require(state.makePlatformView?() as? ConchTerminalView)
        #expect(view.isDockedInputActive == true)
        view.frame = NSRect(x: 0, y: 0, width: 640, height: 320)
        view.delegate = state
        view.controller = state.controller
        view.configuration = state.configuration
        view.setSurfaceVisible(true)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 320),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = view
        window.layoutIfNeeded()

        func readScreenDump() -> String {
            var screenLines: [String] = []
            if let surface = state.surface,
                let metrics = state.surfaceSize,
                metrics.rows > 0, metrics.columns > 0
            {
                for row in 0..<Int(metrics.rows) {
                    let start = row * Int(metrics.columns)
                    let end = start + Int(metrics.columns) - 1
                    if let text = surface.readCells(
                        start...end, columns: Int(metrics.columns), viewport: true
                    )?.text {
                        screenLines.append(text)
                    }
                }
            }
            return screenLines.joined(separator: "\n")
        }

        let bashReady = try await TestFixtures.waitUntil(
            timeout: .seconds(3),
            pollInterval: .milliseconds(15)
        ) {
            state.controller.tick()
            guard state.workingDirectory != nil,
                let metrics = state.surfaceSize,
                metrics.rows > 0, metrics.columns > 0
            else {
                return false
            }
            let dump = readScreenDump()
            return !dump.contains("Last login:")
                && !dump.contains("The default interactive shell is now zsh")
        }
        #expect(bashReady)

        let screenDump = readScreenDump()
        #expect(state.workingDirectory == "/tmp" || state.workingDirectory == "/private/tmp")
        #expect(!screenDump.contains("Last login:"))
        #expect(!screenDump.contains("The default interactive shell is now zsh"))
    }

    @Test func terminalConfigurationEmitsMacOSOptionAsAlt() {
        for mode in OptionAsAltMode.allCases {
            var config = ConchConfig.default
            config.optionAsAlt = mode
            let terminalConfig = TerminalConfigAdapter.terminalConfiguration(for: config)
            #expect(terminalConfig.rendered.contains("macos-option-as-alt = \(mode.rawValue)"))
        }
    }

    @Test func terminalConfigurationEmitsMinimumContrastByThemeAppearance() {
        for preset in ConchThemePreset.allCases {
            var config = ConchConfig.default
            config.theme = preset
            let terminalConfig = TerminalConfigAdapter.terminalConfiguration(for: config)
            let expected = preset.isLight ? "3" : "1"
            #expect(terminalConfig.rendered.contains("minimum-contrast = \(expected)"))
        }

        // Explicit resolved theme override (Follow System) updates minimum-contrast and background.
        var darkConfig = ConchConfig.default
        darkConfig.theme = .conchAbyss
        darkConfig.followSystemAppearance = true
        let lightOverrideConfig = TerminalConfigAdapter.terminalConfiguration(
            for: darkConfig,
            theme: .conchPearl
        )
        #expect(lightOverrideConfig.rendered.contains("minimum-contrast = 3"))
        let lightBG = TerminalConfigAdapter.backgroundNSColor(for: darkConfig, theme: .conchPearl)
        let pearlRGB = TerminalConfigAdapter.backgroundRGB(for: .conchPearl)
        if let srgb = lightBG.usingColorSpace(.sRGB) {
            #expect(abs(Double(srgb.redComponent) - pearlRGB.red) < 0.001)
            #expect(abs(Double(srgb.greenComponent) - pearlRGB.green) < 0.001)
            #expect(abs(Double(srgb.blueComponent) - pearlRGB.blue) < 0.001)
        } else {
            Issue.record("Expected sRGB backgroundNSColor for conchPearl override")
        }
    }

    @Test func customThemeMapsColorsAndContrastIntoTerminalConfiguration() throws {
        let custom = try #require(
            CustomThemeLoader.parse(
                """
                background = #191724
                foreground = #e0def4
                cursor-color = #524f67
                selection-background = #403d52
                selection-foreground = #e0def4
                palette = 0=#26233a
                palette = 1=#eb6f92
                palette = 15=#f4f3fa
                """,
                name: "rose-pine"
            )
        )
        let resolved = ResolvedConchTheme.custom(custom)
        let config = ConchConfig.default

        #expect(TerminalConfigAdapter.backgroundHex(for: resolved) == "191724")
        let bg = TerminalConfigAdapter.backgroundNSColor(for: config, theme: resolved)
        let srgb = try #require(bg.usingColorSpace(.sRGB))
        #expect(abs(Double(srgb.redComponent) - 25.0 / 255.0) < 0.001)
        #expect(abs(Double(srgb.greenComponent) - 23.0 / 255.0) < 0.001)
        #expect(abs(Double(srgb.blueComponent) - 36.0 / 255.0) < 0.001)

        let terminalTheme = TerminalConfigAdapter.terminalTheme(for: config, theme: resolved)
        let renderedPalette = terminalTheme.dark.rendered
        #expect(renderedPalette.contains("background = 191724"))
        #expect(renderedPalette.contains("foreground = E0DEF4"))
        #expect(renderedPalette.contains("cursor-color = 524F67"))
        #expect(renderedPalette.contains("selection-background = 403D52"))
        #expect(renderedPalette.contains("selection-foreground = #E0DEF4"))
        #expect(renderedPalette.contains("palette = 0=#26233A"))
        #expect(renderedPalette.contains("palette = 1=#EB6F92"))
        #expect(renderedPalette.contains("palette = 15=#F4F3FA"))

        let darkConfig = TerminalConfigAdapter.terminalConfiguration(for: config, theme: resolved)
        #expect(darkConfig.rendered.contains("minimum-contrast = 1"))

        let lightCustom = try #require(
            CustomThemeLoader.parse(
                "background #faf4ed\nforeground #575279\n",
                name: "rose-pine-dawn"
            )
        )
        let lightConfig = TerminalConfigAdapter.terminalConfiguration(
            for: config,
            theme: .custom(lightCustom)
        )
        #expect(lightConfig.rendered.contains("minimum-contrast = 3"))
    }

    @Test func restoredScrollbackStaysBottomAnchoredAcrossVerticalGrowAndShrink() async throws {
        func readNonEmptyRows(from state: TerminalViewState) -> (rows: Int, lines: [(row: Int, text: String)]) {
            guard let surface = state.surface, let metrics = state.surfaceSize else {
                return (0, [])
            }
            let rows = Int(metrics.rows)
            let cols = Int(metrics.columns)
            var result: [(Int, String)] = []
            for row in 0..<rows {
                let start = row * cols
                let end = start + cols - 1
                let text = surface.readCells(start...end, columns: cols, viewport: true)?.text ?? ""
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    result.append((row, trimmed))
                }
            }
            return (rows, result)
        }

        func verify(shell: String, lineCount: Int, shrinkThenGrowAgain: Bool) async throws {
            let transcript =
                (1...lineCount)
                .map { String(format: "\u{1B}[32mRESTORE_LINE_%02d\u{1B}[0m", $0) }
                .joined(separator: "\n") + "\u{1B}[0m"

            var config = ConchConfig.default
            config.defaultShell = shell
            config.dockedInputBar = true

            let tab = TerminalTab(
                name: "RestoreAnchor",
                kind: .shell,
                initialCommand: nil,
                restoredScrollback: transcript
            )
            TerminalSurfaceBootstrapper.configureIfNeeded(
                tab: tab,
                workingDirectory: URL(fileURLWithPath: "/tmp", isDirectory: true),
                config: config,
                isActive: true
            )

            let state = tab.focusedPane.terminalState
            let view = try #require(state.makePlatformView?() as? ConchTerminalView)
            let initialSize = NSSize(width: 640, height: 390)
            view.frame = NSRect(origin: .zero, size: initialSize)
            view.delegate = state
            view.controller = state.controller
            view.configuration = state.configuration
            view.setSurfaceVisible(true)

            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: initialSize),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            window.contentView = view
            window.layoutIfNeeded()

            let lastMarker = String(format: "RESTORE_LINE_%02d", lineCount)

            let booted = try await TestFixtures.waitUntil(
                timeout: .seconds(3),
                pollInterval: .milliseconds(15)
            ) {
                state.controller.tick()
                let snap = readNonEmptyRows(from: state)
                return state.workingDirectory != nil && snap.rows >= 20
                    && snap.lines.last?.text == lastMarker
                    && snap.lines.last?.row == snap.rows - 2
            }
            #expect(booted, "shell=\(shell) timed out waiting for initial restored scrollback")

            let before = readNonEmptyRows(from: state)
            #expect(before.rows >= 20, "shell=\(shell) before=\(before)")
            #expect(before.lines.last?.text == lastMarker, "shell=\(shell) before=\(before)")
            #expect(before.lines.last?.row == before.rows - 2, "shell=\(shell) before=\(before)")

            // Grow vertically (simulating launch frame restore, zoom, or Full Screen).
            let grownSize = NSSize(width: 640, height: 590)
            window.setContentSize(grownSize)
            view.frame = NSRect(origin: .zero, size: grownSize)
            window.layoutIfNeeded()
            let grownSettled = try await TestFixtures.waitUntil(
                timeout: .seconds(2),
                pollInterval: .milliseconds(15)
            ) {
                state.controller.tick()
                let snap = readNonEmptyRows(from: state)
                return snap.rows > before.rows
                    && snap.lines.last?.text == lastMarker
                    && snap.lines.last?.row == snap.rows - 2
                    && snap.lines.count == min(lineCount, snap.rows - 1)
            }
            #expect(grownSettled, "shell=\(shell) timed out waiting for grow reflow")

            let afterGrow = readNonEmptyRows(from: state)
            #expect(afterGrow.rows > before.rows)
            #expect(afterGrow.lines.last?.text == lastMarker)
            #expect(afterGrow.lines.last?.row == afterGrow.rows - 2)
            let expectedVisibleAfterGrow = min(lineCount, afterGrow.rows - 1)
            #expect(afterGrow.lines.count == expectedVisibleAfterGrow)

            if shrinkThenGrowAgain {
                let shrunkSize = NSSize(width: 640, height: 450)
                window.setContentSize(shrunkSize)
                view.frame = NSRect(origin: .zero, size: shrunkSize)
                window.layoutIfNeeded()
                let shrunkSettled = try await TestFixtures.waitUntil(
                    timeout: .seconds(2),
                    pollInterval: .milliseconds(15)
                ) {
                    state.controller.tick()
                    let snap = readNonEmptyRows(from: state)
                    return snap.rows < afterGrow.rows
                        && snap.lines.last?.text == lastMarker
                        && snap.lines.last?.row == snap.rows - 2
                }
                #expect(shrunkSettled, "shell=\(shell) timed out waiting for shrink reflow")

                let tallerSize = NSSize(width: 640, height: 670)
                window.setContentSize(tallerSize)
                view.frame = NSRect(origin: .zero, size: tallerSize)
                window.layoutIfNeeded()
                let secondGrowSettled = try await TestFixtures.waitUntil(
                    timeout: .seconds(2),
                    pollInterval: .milliseconds(15)
                ) {
                    state.controller.tick()
                    let snap = readNonEmptyRows(from: state)
                    return snap.rows > afterGrow.rows
                        && snap.lines.last?.text == lastMarker
                        && snap.lines.last?.row == snap.rows - 2
                        && snap.lines.count == min(lineCount, snap.rows - 1)
                }
                #expect(secondGrowSettled, "shell=\(shell) timed out waiting for second grow reflow")

                let afterSecondGrow = readNonEmptyRows(from: state)
                #expect(afterSecondGrow.rows > afterGrow.rows)
                #expect(afterSecondGrow.lines.last?.text == lastMarker)
                #expect(afterSecondGrow.lines.last?.row == afterSecondGrow.rows - 2)
                #expect(afterSecondGrow.lines.count == min(lineCount, afterSecondGrow.rows - 1))
            }
        }

        try await verify(shell: "/bin/zsh", lineCount: 10, shrinkThenGrowAgain: true)
        try await verify(shell: "/bin/zsh", lineCount: 40, shrinkThenGrowAgain: false)
        try await verify(shell: "/bin/bash", lineCount: 10, shrinkThenGrowAgain: false)
    }

    @Test func restoredScrollback15And17LinesShareIdenticalBottomBaselineAcrossGrowAndShrink() async throws {
        func readViewport(_ state: TerminalViewState) -> (rows: Int, lines: [(row: Int, text: String)]) {
            guard let surface = state.surface, let metrics = state.surfaceSize else {
                return (0, [])
            }
            let rows = Int(metrics.rows)
            let cols = Int(metrics.columns)
            var lines: [(Int, String)] = []
            for row in 0..<rows {
                let start = row * cols
                let end = start + cols - 1
                let text = surface.readCells(start...end, columns: cols, viewport: true)?.text ?? ""
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    lines.append((row, trimmed))
                }
            }
            return (rows, lines)
        }

        func runCase(shell: String, lineCount: Int, trailingNewline: Bool) async throws -> (
            growRow: Int, growRows: Int, shrinkRow: Int, shrinkRows: Int
        ) {
            let lines = (1...lineCount).map { idx -> String in
                if idx == 2 {
                    // 48-char line that soft-wraps at 39 cols and unwraps at 57 cols
                    return
                        "\u{1B}[33mf523131\u{1B}[0m (\u{1B}[1;36mHEAD\u{1B}[0m -> \u{1B}[1;32mmain\u{1B}[0m) docs: add launch policies"
                }
                return String(format: "\u{1B}[32mLINE_%02d\u{1B}[0m", idx)
            }
            var transcript = lines.joined(separator: "\n") + "\u{1B}[0m"
            if trailingNewline {
                transcript += "\n"
            }

            var config = ConchConfig.default
            config.defaultShell = shell
            config.dockedInputBar = true
            config.fontSize = 13

            let tab = TerminalTab(
                name: "Baseline",
                kind: .shell,
                initialCommand: nil,
                restoredScrollback: transcript
            )
            TerminalSurfaceBootstrapper.configureIfNeeded(
                tab: tab,
                workingDirectory: URL(fileURLWithPath: "/tmp", isDirectory: true),
                config: config,
                isActive: true
            )

            let state = tab.focusedPane.terminalState
            let view = try #require(state.makePlatformView?() as? ConchTerminalView)
            // Start narrow & short (~26x39) so the 48-char line wraps, then grow in 2D to ~50x57 and shrink to ~36x57.
            let sizeNarrow = NSSize(width: 335, height: 415)
            let size50 = NSSize(width: 480, height: 820)
            let size36 = NSSize(width: 480, height: 590)

            view.frame = NSRect(origin: .zero, size: sizeNarrow)
            view.delegate = state
            view.controller = state.controller
            view.configuration = state.configuration
            view.setSurfaceVisible(true)

            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: sizeNarrow),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            window.contentView = view
            window.layoutIfNeeded()

            let firstMarker = "LINE_01"
            let lastMarker = String(format: "LINE_%02d", lineCount)

            let booted = try await TestFixtures.waitUntil(
                timeout: .seconds(3),
                pollInterval: .milliseconds(15)
            ) {
                state.controller.tick()
                let snap = readViewport(state)
                return state.workingDirectory != nil && snap.lines.last?.text == lastMarker
            }
            #expect(booted, "shell=\(shell) L=\(lineCount) timed out waiting for boot")

            // Path A: 26x39 -> 50x57 2D grow (unwraps the 48-char line while growing vertically)
            window.setContentSize(size50)
            view.frame = NSRect(origin: .zero, size: size50)
            window.layoutIfNeeded()
            let growSettled = try await TestFixtures.waitUntil(
                timeout: .seconds(2),
                pollInterval: .milliseconds(15)
            ) {
                state.controller.tick()
                let snap = readViewport(state)
                return snap.rows >= 45
                    && snap.lines.count == lineCount
                    && snap.lines.first?.text == firstMarker
                    && snap.lines.last?.text == lastMarker
                    && snap.lines.last?.row == snap.rows - 2
            }
            #expect(growSettled, "shell=\(shell) L=\(lineCount) timed out waiting for 2D grow")

            let afterGrow = readViewport(state)
            #expect(afterGrow.rows >= 45, "shell=\(shell) L=\(lineCount) afterGrow=\(afterGrow)")
            #expect(
                afterGrow.lines.count == lineCount,
                "shell=\(shell) L=\(lineCount) afterGrow=\(afterGrow)"
            )
            #expect(afterGrow.lines.first?.text == firstMarker, "shell=\(shell) L=\(lineCount)")
            #expect(afterGrow.lines.last?.text == lastMarker, "shell=\(shell) L=\(lineCount)")
            #expect(
                afterGrow.lines.last?.row == afterGrow.rows - 2,
                "shell=\(shell) L=\(lineCount) afterGrow=\(afterGrow)"
            )

            // Path B: 50x57 -> 36x57 shrink after grow
            window.setContentSize(size36)
            view.frame = NSRect(origin: .zero, size: size36)
            window.layoutIfNeeded()
            let shrinkSettled = try await TestFixtures.waitUntil(
                timeout: .seconds(2),
                pollInterval: .milliseconds(15)
            ) {
                state.controller.tick()
                let snap = readViewport(state)
                return snap.rows >= 32 && snap.rows < afterGrow.rows
                    && snap.lines.count == lineCount
                    && snap.lines.first?.text == firstMarker
                    && snap.lines.last?.text == lastMarker
                    && snap.lines.last?.row == snap.rows - 2
            }
            #expect(shrinkSettled, "shell=\(shell) L=\(lineCount) timed out waiting for shrink")

            let afterShrink = readViewport(state)
            #expect(afterShrink.rows >= 32 && afterShrink.rows < afterGrow.rows)
            #expect(afterShrink.lines.count == lineCount, "shell=\(shell) L=\(lineCount)")
            #expect(afterShrink.lines.first?.text == firstMarker, "shell=\(shell) L=\(lineCount)")
            #expect(afterShrink.lines.last?.text == lastMarker, "shell=\(shell) L=\(lineCount)")
            #expect(afterShrink.lines.last?.row == afterShrink.rows - 2, "shell=\(shell) L=\(lineCount)")

            return (
                growRow: afterGrow.lines.last?.row ?? -1,
                growRows: afterGrow.rows,
                shrinkRow: afterShrink.lines.last?.row ?? -1,
                shrinkRows: afterShrink.rows
            )
        }

        for shell in ["/bin/zsh", "/bin/bash"] {
            let res15 = try await runCase(shell: shell, lineCount: 15, trailingNewline: true)
            let res17 = try await runCase(shell: shell, lineCount: 17, trailingNewline: false)
            #expect(res15.growRows == res17.growRows)
            #expect(res15.growRow == res17.growRow)
            #expect(res15.shrinkRows == res17.shrinkRows)
            #expect(res15.shrinkRow == res17.shrinkRow)
        }
    }

    @Test func zshIntegrationSucceedsUnderNounsetWithUnsetRpromptAndInitialCommand() throws {
        let stagedZshDir = try #require(
            ConchShellIntegration.preparedStagingDirectory(defaultShell: "/bin/zsh", bundle: .main)
        )
        let scriptURL = stagedZshDir.appendingPathComponent("conch-integration")
        #expect(FileManager.default.fileExists(atPath: scriptURL.path))

        let command = """
            setopt nounset
            unset RPROMPT CONCH_INITIAL_COMMAND CONCH_RESTORE_SCROLLBACK_FILE CONCH_DOCKED_MODE_FILE
            export CONCH_DOCKED_INPUT=1
            source "$CONCH_TEST_SCRIPT"
            _conch_precmd
            print -r -- "PROMPT_SUPPRESSED=$([[ "${PROMPT-}" == "$_conch_sentinel_prompt" ]] && echo yes || echo no)"
            CONCH_DOCKED_INPUT=0
            _conch_precmd
            print -r -- "CLASSIC_OK=yes"
            """

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/script")
        process.arguments = ["-q", "/dev/null", "/bin/zsh", "-f", "-i", "-c", command]
        var env = ProcessInfo.processInfo.environment
        env["CONCH_TEST_SCRIPT"] = scriptURL.path
        env.removeValue(forKey: "CONCH_INITIAL_COMMAND")
        env.removeValue(forKey: "CONCH_RESTORE_SCROLLBACK_FILE")
        env.removeValue(forKey: "CONCH_DOCKED_MODE_FILE")
        process.environment = env

        let outputPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = outputPipe
        try process.run()
        try? outputPipe.fileHandleForWriting.close()
        let data = outputPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        let output = String(decoding: data, as: UTF8.self)
        #expect(process.terminationStatus == 0, "zsh exited \(process.terminationStatus): \(output)")
        #expect(!output.contains("parameter not set"), "Unexpected nounset error: \(output)")
        #expect(output.contains("\u{1B}]7;file://"), "Expected OSC 7 emission in output: \(output)")
        #expect(output.contains("PROMPT_SUPPRESSED=yes"), "Expected prompt suppression under nounset: \(output)")
        #expect(output.contains("CLASSIC_OK=yes"), "Expected classic toggle under nounset: \(output)")
    }

    @Test func initialCommandBottomAnchorsOnlyWhenDockedAcrossAllShells() throws {
        struct ShellCase {
            let label: String
            let defaultShell: String
            let relativePath: String
            let initMarker: String
            let usesBuiltinPrintf: Bool
            let forbidsEvalDoubleDash: Bool
        }

        let cases = [
            ShellCase(
                label: "zsh",
                defaultShell: "/bin/zsh",
                relativePath: "conch-integration",
                initMarker: "_conch_init_cmd=\"$CONCH_INITIAL_COMMAND\"",
                usesBuiltinPrintf: true,
                forbidsEvalDoubleDash: false
            ),
            ShellCase(
                label: "bash",
                defaultShell: "/bin/bash",
                relativePath: "conch-integration",
                initMarker: "_conch_init_cmd=\"$CONCH_INITIAL_COMMAND\"",
                usesBuiltinPrintf: true,
                forbidsEvalDoubleDash: false
            ),
            ShellCase(
                label: "fish",
                defaultShell: "/opt/homebrew/bin/fish",
                relativePath: "fish/vendor_conf.d/conch-integration.fish",
                initMarker: "set -l _conch_init_cmd \"$CONCH_INITIAL_COMMAND\"",
                usesBuiltinPrintf: false,
                forbidsEvalDoubleDash: true
            ),
        ]

        for shellCase in cases {
            let stagedDir = try #require(
                ConchShellIntegration.preparedStagingDirectory(
                    defaultShell: shellCase.defaultShell,
                    bundle: .main
                ),
                "Missing staged directory for \(shellCase.label)"
            )
            let scriptURL = stagedDir.appendingPathComponent(shellCase.relativePath)
            let content = try String(contentsOf: scriptURL, encoding: .utf8)

            let initAssignRange = try #require(
                content.range(of: shellCase.initMarker),
                "Missing CONCH_INITIAL_COMMAND assignment in \(shellCase.label)"
            )
            let evalRange = try #require(
                content.range(of: "eval ", range: initAssignRange.upperBound..<content.endIndex),
                "Missing eval in CONCH_INITIAL_COMMAND block for \(shellCase.label)"
            )
            let block = String(content[initAssignRange.lowerBound..<evalRange.upperBound])

            let dockedRange = try #require(
                block.range(of: "if _conch_is_docked"),
                "Missing docked mode guard before CONCH_INITIAL_COMMAND eval in \(shellCase.label)"
            )
            let elseRange = try #require(
                block.range(of: "else", range: dockedRange.upperBound..<block.endIndex),
                "Missing classic mode branch in CONCH_INITIAL_COMMAND block for \(shellCase.label)"
            )
            let oscCRange = try #require(
                block.range(of: "\\e]133;C\\a", range: elseRange.upperBound..<block.endIndex),
                "Missing OSC 133;C after anchor guard in \(shellCase.label)"
            )

            let dockedBranch = String(block[dockedRange.upperBound..<elseRange.lowerBound])
            let classicBranch = String(block[elseRange.upperBound..<oscCRange.lowerBound])

            let expectedPrintf = shellCase.usesBuiltinPrintf ? "builtin printf" : "printf"
            #expect(
                dockedBranch.contains("\(expectedPrintf) '\\e[2J\\e[3J\\e[999;1H\\e[?25h'"),
                "Docked branch must clear and bottom-anchor before initial command in \(shellCase.label)"
            )
            #expect(
                classicBranch.contains("\(expectedPrintf) '\\e[?25h'"),
                "Classic branch must restore cursor visibility in \(shellCase.label)"
            )
            #expect(
                !classicBranch.contains("\\e[2J") && !classicBranch.contains("\\e[3J")
                    && !classicBranch.contains("\\e[999;1H"),
                "Classic branch must not clear or bottom-jump in \(shellCase.label)"
            )
            #expect(
                block.contains("_CONCH_RAN_INITIAL_COMMAND"),
                "Initial command flag must stay set in \(shellCase.label)"
            )
            if shellCase.forbidsEvalDoubleDash {
                let evalLineEnd =
                    content[evalRange.lowerBound...].firstIndex(of: "\n") ?? content.endIndex
                let evalLine = String(content[evalRange.lowerBound..<evalLineEnd])
                #expect(
                    !evalLine.contains("eval --"),
                    "Fish script must avoid `eval --`: \(evalLine)"
                )
            }
        }
    }

    @Test func terminalConfigurationMapsVisualKnobsAndValidatesWithGhostty() {
        // Default config preserves opaque, default cursor/ligature/line-height behavior.
        let defaultRendered = TerminalConfigAdapter.terminalConfiguration(for: .default).rendered
        #expect(defaultRendered.contains("cursor-style = block"))
        #expect(defaultRendered.contains("cursor-style-blink = true"))
        #expect(defaultRendered.contains("background-opacity = 1"))
        #expect(!defaultRendered.contains("font-feature ="))
        #expect(!defaultRendered.contains("adjust-cell-height ="))
        #expect(!defaultRendered.contains("background-blur ="))

        // Cursor style mapping across all cases.
        for style in CursorStyle.allCases {
            var config = ConchConfig.default
            config.cursorStyle = style
            let rendered = TerminalConfigAdapter.terminalConfiguration(for: config).rendered
            #expect(rendered.contains("cursor-style = \(style.rawValue)"))
        }

        // Ligatures off without custom features disables standard programming ligatures.
        var noLigatures = ConchConfig.default
        noLigatures.fontLigatures = false
        #expect(
            TerminalConfigAdapter.resolvedFontFeatures(for: noLigatures) == [
                "-calt", "-liga", "-dlig",
            ]
        )

        // Ligatures off with explicit override avoids contradicting the user's override.
        var overriddenLigatures = ConchConfig.default
        overriddenLigatures.fontLigatures = false
        overriddenLigatures.fontFeatures = "ss01, calt=1, +zero"
        #expect(
            TerminalConfigAdapter.resolvedFontFeatures(for: overriddenLigatures) == [
                "-liga", "-dlig", "ss01", "calt=1", "+zero",
            ]
        )

        // Ligatures on preserves custom features verbatim.
        var customFeatures = ConchConfig.default
        customFeatures.fontLigatures = true
        customFeatures.fontFeatures = "ss01, -calt"
        #expect(
            TerminalConfigAdapter.resolvedFontFeatures(for: customFeatures) == ["ss01", "-calt"]
        )

        // Opaque background ignores backgroundBlur so default opaque path has zero blur.
        var opaqueWithBlur = ConchConfig.default
        opaqueWithBlur.backgroundOpacity = 1.0
        opaqueWithBlur.backgroundBlur = true
        #expect(TerminalConfigAdapter.resolvedBackgroundBlurRadius(for: opaqueWithBlur) == 0)
        #expect(
            !TerminalConfigAdapter.terminalConfiguration(for: opaqueWithBlur).rendered.contains(
                "background-blur ="
            )
        )

        // Full non-default combination renders cleanly and passes live Ghostty config validation.
        var powerUser = ConchConfig.default
        powerUser.cursorStyle = .underline
        powerUser.cursorBlink = false
        powerUser.fontLigatures = false
        powerUser.fontFeatures = "ss01, +zero"
        powerUser.lineHeight = 1.2
        powerUser.backgroundOpacity = 0.85
        powerUser.backgroundBlur = true

        let terminalConfig = TerminalConfigAdapter.terminalConfiguration(for: powerUser)
        let rendered = terminalConfig.rendered
        #expect(rendered.contains("cursor-style = underline"))
        #expect(rendered.contains("cursor-style-blink = false"))
        #expect(rendered.contains("font-feature = -calt"))
        #expect(rendered.contains("font-feature = -liga"))
        #expect(rendered.contains("font-feature = -dlig"))
        #expect(rendered.contains("font-feature = ss01"))
        #expect(rendered.contains("font-feature = +zero"))
        #expect(rendered.contains("adjust-cell-height = 20%"))
        #expect(rendered.contains("background-opacity = 0.85"))
        #expect(rendered.contains("background-blur = 20"))

        var negativeLineHeight = ConchConfig.default
        negativeLineHeight.lineHeight = 0.9
        #expect(
            TerminalConfigAdapter.terminalConfiguration(for: negativeLineHeight).rendered.contains(
                "adjust-cell-height = -10%"
            )
        )

        let controller = TerminalController()
        controller.setTerminalConfiguration(terminalConfig)
        #expect(controller.lastConfigurationIssue == nil)
    }

    @Test func conchTerminalViewAndWindowBackgroundSyncRespectOpacityAndBlur() {
        let baseColor = TerminalConfigAdapter.backgroundNSColor(for: .default)
        let terminalView = ConchTerminalView(
            frame: NSRect(x: 0, y: 0, width: 320, height: 200),
            backgroundColor: baseColor.cgColor,
            backgroundOpacity: 1.0
        )
        #expect(terminalView.layer?.isOpaque == true)

        terminalView.setThemeBackgroundColor(baseColor.cgColor, opacity: 0.85)
        #expect(terminalView.layer?.isOpaque == false)
        #expect(abs((terminalView.layer?.backgroundColor?.alpha ?? 1.0) - 0.85) < 0.01)

        terminalView.setThemeBackgroundColor(baseColor.cgColor, opacity: 1.0)
        #expect(terminalView.layer?.isOpaque == true)
        #expect(abs((terminalView.layer?.backgroundColor?.alpha ?? 0.0) - 1.0) < 0.01)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let syncView = WindowBackgroundSync.SyncView(
            backgroundColor: baseColor,
            appearanceName: .darkAqua,
            backgroundOpacity: 1.0,
            backgroundBlur: true
        )
        window.contentView = syncView

        // Opaque default keeps NSWindow opaque and installs zero blur views.
        #expect(window.isOpaque == true)
        #expect(abs(window.backgroundColor.alphaComponent - 1.0) < 0.01)
        #expect(syncView.isBlurEffectActive == false)

        // Translucent without blur makes window non-opaque with matching alpha and no blur view.
        syncView.update(
            backgroundColor: baseColor,
            appearanceName: .darkAqua,
            backgroundOpacity: 0.85,
            backgroundBlur: false
        )
        #expect(window.isOpaque == false)
        #expect(abs(window.backgroundColor.alphaComponent - 0.85) < 0.01)
        #expect(syncView.isBlurEffectActive == false)

        // Translucent with blur installs behind-window NSVisualEffectView.
        syncView.update(
            backgroundColor: baseColor,
            appearanceName: .darkAqua,
            backgroundOpacity: 0.85,
            backgroundBlur: true
        )
        #expect(window.isOpaque == false)
        #expect(syncView.isBlurEffectActive == true)

        // Returning to 1.0 restores opaque window and removes blur view completely.
        syncView.update(
            backgroundColor: baseColor,
            appearanceName: .darkAqua,
            backgroundOpacity: 1.0,
            backgroundBlur: true
        )
        #expect(window.isOpaque == true)
        #expect(abs(window.backgroundColor.alphaComponent - 1.0) < 0.01)
        #expect(syncView.isBlurEffectActive == false)
    }

    @Test func copyOnSelectAndKeybindingsPropagateThroughAdapterAndBootstrapper() throws {
        var disabled = ConchConfig.default
        disabled.copyOnSelect = false
        let disabledConfig = TerminalConfigAdapter.terminalConfiguration(for: disabled)
        #expect(disabledConfig.rendered.contains("copy-on-select = false"))

        var enabled = ConchConfig.default
        enabled.copyOnSelect = true
        let cmdJ = try #require(KeyCombo.parse("cmd+j"))
        enabled.keybindings.set(cmdJ, for: .newTab)
        let enabledConfig = TerminalConfigAdapter.terminalConfiguration(for: enabled)
        #expect(enabledConfig.rendered.contains("copy-on-select = clipboard"))

        // Verify Ghostty runtime accepts `copy-on-select = clipboard` with zero config issues
        // and bootstrapper threads live keybindings onto `ConchTerminalView`.
        let tab = TerminalTab(name: "CopyTest", kind: .shell)
        TerminalSurfaceBootstrapper.configureIfNeeded(
            tab: tab,
            workingDirectory: URL(fileURLWithPath: "/tmp", isDirectory: true),
            config: enabled,
            isActive: true
        )
        #expect(tab.focusedPane.terminalState.controller.lastConfigurationIssue == nil)
        #expect(tab.focusedPane.terminalState.renderedConfig.contains("copy-on-select = clipboard"))

        let view = try #require(
            tab.focusedPane.terminalState.makePlatformView?() as? ConchTerminalView
        )
        #expect(view.keybindings == enabled.keybindings)

        // Updating appearance live propagates updated `copyOnSelect` and `keybindings`.
        TerminalSurfaceBootstrapper.applyAppearance(config: disabled, to: tab)
        #expect(tab.focusedPane.terminalState.controller.lastConfigurationIssue == nil)
        #expect(tab.focusedPane.terminalState.renderedConfig.contains("copy-on-select = false"))
    }

    @Test func dockedBottomAnchorPolicyComputesExactVerticalGrowthGap() {
        // 1. Sparse 2-line output (`ls`) growing from 18 -> 32 rows:
        //    output at rows 15 & 16, 15 blank rows below (1 sentinel + 14 excess) => gap == 14.
        var sparse = Array(repeating: "", count: 32)
        sparse[15] = "❯ ls"
        sparse[16] = "README.md  Conch"
        #expect(
            DockedBottomAnchorPolicy.scrollDownRows(
                viewportLines: sparse,
                previousRows: 18,
                currentRows: 32
            ) == 14
        )

        // 2. Full scrollback output growing from 18 -> 32 rows where Ghostty pulls lines down
        //    to fill rows 0..30 leaving 1 bottom sentinel row => gap == 0.
        var fullScrollback = Array(repeating: "log line", count: 32)
        fullScrollback[31] = ""
        #expect(
            DockedBottomAnchorPolicy.scrollDownRows(
                viewportLines: fullScrollback,
                previousRows: 18,
                currentRows: 32
            ) == 0
        )

        // 3. Partial scrollback growing from 18 -> 32 rows: 4 lines pulled from scrollback
        //    (rows 0..20 populated), 11 blank rows below (1 sentinel + 10 excess) => gap == 10.
        var partialScrollback = Array(repeating: "", count: 32)
        for row in 0...20 {
            partialScrollback[row] = "line \(row)"
        }
        #expect(
            DockedBottomAnchorPolicy.scrollDownRows(
                viewportLines: partialScrollback,
                previousRows: 18,
                currentRows: 32
            ) == 10
        )

        // 4. Intentional trailing blank lines preserved by `min(deltaRows, excessBlankRows)`:
        //    before grow (18 rows): last non-empty row at 13 (3 intentional blanks + 1 sentinel).
        //    after grow to 22 rows (+4): 8 trailing blanks (7 excess), clamped to delta == 4.
        var intentionalBlanks = Array(repeating: "", count: 22)
        intentionalBlanks[13] = "output with trailing blanks"
        #expect(
            DockedBottomAnchorPolicy.scrollDownRows(
                viewportLines: intentionalBlanks,
                previousRows: 18,
                currentRows: 22
            ) == 4
        )

        // 5. Empty viewport and vertical shrink both return 0.
        let emptyViewport = Array(repeating: "   ", count: 32)
        #expect(
            DockedBottomAnchorPolicy.scrollDownRows(
                viewportLines: emptyViewport,
                previousRows: 18,
                currentRows: 32
            ) == 0
        )
        #expect(
            DockedBottomAnchorPolicy.scrollDownRows(
                viewportLines: sparse,
                previousRows: 32,
                currentRows: 18
            ) == 0
        )
        #expect(
            DockedBottomAnchorPolicy.scrollDownRows(
                viewportLines: sparse,
                previousRows: 18,
                currentRows: 18
            ) == 0
        )
    }
}
