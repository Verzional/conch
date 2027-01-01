import AppKit
import CoreGraphics
import Foundation
import GhosttyTerminal

/// Pure per-pane boot-veil readiness state machine.
///
/// Newly spawned panes start veiled (`isReady == false`) so Metal first-frame setup and
/// initial shell wipe/anchor never flash on screen. Once uncovered, `isReady` stays `true`
/// permanently across tab and workspace switches.
nonisolated struct TerminalSurfaceBootState: Equatable, Sendable {
    static let integratedPostSignalDelayMilliseconds: Int = 24
    static let nonIntegratedFirstFrameDelayMilliseconds: Int = 40
    static let safetyTimeoutMilliseconds: Int = 220

    enum Trigger: Equatable, Sendable {
        case none
        case scheduleReveal(delayMilliseconds: Int)
        case revealImmediately
    }

    let usesShellIntegration: Bool
    private(set) var isReady: Bool
    private(set) var hasScheduledReveal: Bool = false

    init(usesShellIntegration: Bool, initiallyReady: Bool = false) {
        self.usesShellIntegration = usesShellIntegration
        self.isReady = initiallyReady
        self.hasScheduledReveal = initiallyReady
    }

    mutating func receivedShellReadySignal() -> Trigger {
        guard !isReady, usesShellIntegration, !hasScheduledReveal else { return .none }
        hasScheduledReveal = true
        return .scheduleReveal(delayMilliseconds: Self.integratedPostSignalDelayMilliseconds)
    }

    mutating func surfaceDidLayoutNonZero() -> Trigger {
        guard !isReady, !usesShellIntegration, !hasScheduledReveal else { return .none }
        hasScheduledReveal = true
        return .scheduleReveal(delayMilliseconds: Self.nonIntegratedFirstFrameDelayMilliseconds)
    }

    mutating func userSubmittedCommand() -> Trigger {
        guard !isReady else { return .none }
        isReady = true
        hasScheduledReveal = true
        return .revealImmediately
    }

    @discardableResult
    mutating func revealTimerFired() -> Bool {
        guard !isReady else { return false }
        isReady = true
        hasScheduledReveal = true
        return true
    }

    @discardableResult
    mutating func safetyTimeoutFired() -> Bool {
        guard !isReady else { return false }
        isReady = true
        hasScheduledReveal = true
        return true
    }
}

/// Configures `TerminalViewState` synchronously before SwiftUI mounts `TerminalSurfaceView`,
/// preventing a default-theme / double-surface initialization flash on new tabs and panes.
@MainActor
enum TerminalSurfaceBootstrapper {
    static func configureIfNeeded(
        tab: TerminalTab,
        workingDirectory: URL,
        config: ConchConfig,
        theme: ResolvedConchTheme? = nil,
        isActive: Bool
    ) {
        for pane in tab.allPanes {
            configureIfNeeded(
                pane: pane,
                tab: tab,
                workingDirectory: workingDirectory,
                config: config,
                theme: theme,
                isActive: isActive
            )
        }
    }

    static func configureIfNeeded(
        pane: TerminalPane,
        tab: TerminalTab,
        workingDirectory: URL,
        config: ConchConfig,
        theme: ResolvedConchTheme? = nil,
        isActive: Bool
    ) {
        guard !pane.hasConfiguredSurface else { return }
        pane.hasConfiguredSurface = true

        let state = pane.terminalState
        let resolvedTheme = theme ?? .builtIn(config.theme)
        let backgroundColor = TerminalConfigAdapter.backgroundCGColor(
            for: config,
            theme: resolvedTheme
        )
        let linkUnderlineColor =
            ConchTheme.palette(for: resolvedTheme).nsLinkUnderlineColor.cgColor

        let stagedDirectory = ConchShellIntegration.preparedStagingDirectory(
            defaultShell: config.normalizedDefaultShell
        )
        let hasShellIntegration = stagedDirectory != nil
        let hasInitialCommand =
            TerminalInputBarPolicy.sanitizedSubmission(pane.initialCommand ?? "") != nil
        let initiallyDocked = TerminalInputBarPolicy.shouldShowBar(
            tabKind: pane.kind,
            isCommandHidden: hasInitialCommand,
            isMouseCaptured: false,
            isDockedInputEnabled: config.dockedInputBar,
            supportsShellIntegration: hasShellIntegration
        )
        pane.wantsDockedInputBar = initiallyDocked

        let backgroundOpacity = TerminalConfigAdapter.resolvedBackgroundOpacity(for: config)
        let activeKeybindings = config.keybindings
        if state.makePlatformView == nil {
            state.makePlatformView = {
                ConchTerminalView(
                    frame: .zero,
                    backgroundColor: backgroundColor,
                    backgroundOpacity: backgroundOpacity,
                    linkUnderlineColor: linkUnderlineColor,
                    isDockedInputActive: initiallyDocked,
                    keybindings: activeKeybindings
                )
            }
        }

        state.controller.setTheme(
            TerminalConfigAdapter.terminalTheme(for: config, theme: resolvedTheme)
        )
        state.controller.setTerminalConfiguration(
            TerminalConfigAdapter.terminalConfiguration(for: config, theme: resolvedTheme)
        )
        var restoredScrollbackPath: String?
        if hasShellIntegration,
            pane.initialCommand == nil,
            let restored = pane.restoredScrollback,
            !restored.isEmpty,
            let stagedURL = ConchShellIntegration.stageRestoredScrollback(restored, for: pane.id)
        {
            restoredScrollbackPath = stagedURL.path
            pane.restoredScrollback = nil
        }

        let shellIntegrationEnv: [String: String]
        if let stagedDirectory {
            shellIntegrationEnv = ConchShellIntegration.environmentVariables(
                tabKind: pane.kind,
                initialCommand: pane.initialCommand,
                defaultShell: config.normalizedDefaultShell,
                ghosttyResourcesPath: GhosttyRuntimeResources.directoryURL?.path,
                restoredScrollbackFilePath: restoredScrollbackPath,
                dockedInputBar: config.dockedInputBar,
                dockedModeFilePath: ConchShellIntegration.defaultDockedModeFileURL().path,
                userEnvironment: ProcessInfo.processInfo.environment,
                stagedDirectoryURL: stagedDirectory
            )
        } else {
            shellIntegrationEnv = [:]
        }
        let launchCommand = ConchShellIntegration.launchCommand(
            tabKind: pane.kind,
            initialCommand: pane.initialCommand,
            defaultShell: config.normalizedDefaultShell,
            bashRcFilePath: stagedDirectory?.appendingPathComponent(".bashrc", isDirectory: false)
                .path,
            useShellIntegration: !shellIntegrationEnv.isEmpty
        )

        let initialDirectory = resolvedInitialWorkingDirectory(
            pane: pane,
            workspaceDirectory: workingDirectory
        )

        state.isSurfaceVisible = isActive
        state.configuration = TerminalSurfaceOptions(
            backend: .exec,
            workingDirectory: initialDirectory.path,
            envVars: shellIntegrationEnv,
            command: launchCommand,
            waitAfterCommand: nil,
            resizeThrottleMilliseconds: 40
        )
        _ = tab
    }

    private static func resolvedInitialWorkingDirectory(
        pane: TerminalPane,
        workspaceDirectory: URL
    ) -> URL {
        if let lastCWD = pane.lastWorkingDirectory {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: lastCWD.path, isDirectory: &isDir),
                isDir.boolValue
            {
                return lastCWD
            }
        }
        return workspaceDirectory
    }

    static func applyAppearance(
        config: ConchConfig,
        theme: ResolvedConchTheme? = nil,
        to tab: TerminalTab
    ) {
        for pane in tab.allPanes {
            applyAppearance(config: config, theme: theme, to: pane)
        }
    }

    static func applyAppearance(
        config: ConchConfig,
        theme: ResolvedConchTheme? = nil,
        to pane: TerminalPane
    ) {
        let state = pane.terminalState
        let resolvedTheme = theme ?? .builtIn(config.theme)
        let backgroundColor = TerminalConfigAdapter.backgroundCGColor(
            for: config,
            theme: resolvedTheme
        )
        let linkUnderlineColor =
            ConchTheme.palette(for: resolvedTheme).nsLinkUnderlineColor.cgColor

        state.controller.setTheme(
            TerminalConfigAdapter.terminalTheme(for: config, theme: resolvedTheme)
        )
        state.controller.setTerminalConfiguration(
            TerminalConfigAdapter.terminalConfiguration(for: config, theme: resolvedTheme)
        )

        let backgroundOpacity = TerminalConfigAdapter.resolvedBackgroundOpacity(for: config)
        let activeKeybindings = config.keybindings
        if let terminalView = state.attachedPlatformView as? ConchTerminalView {
            terminalView.setThemeBackgroundColor(backgroundColor, opacity: backgroundOpacity)
            terminalView.updateLinkUnderlineColor(linkUnderlineColor)
            terminalView.keybindings = activeKeybindings
        } else {
            let hasShellIntegration = ConchShellIntegration.isIntegrationAvailable(
                defaultShell: config.normalizedDefaultShell,
                userEnvironment: ProcessInfo.processInfo.environment
            )
            let hasInitialCommand =
                TerminalInputBarPolicy.sanitizedSubmission(pane.initialCommand ?? "") != nil
            let initiallyDocked = TerminalInputBarPolicy.shouldShowBar(
                tabKind: pane.kind,
                isCommandHidden: hasInitialCommand,
                isMouseCaptured: state.isMouseCaptured,
                isDockedInputEnabled: config.dockedInputBar,
                supportsShellIntegration: hasShellIntegration
            )
            if pane.wantsDockedInputBar != initiallyDocked {
                pane.wantsDockedInputBar = initiallyDocked
            }
            state.makePlatformView = {
                ConchTerminalView(
                    frame: .zero,
                    backgroundColor: backgroundColor,
                    backgroundOpacity: backgroundOpacity,
                    linkUnderlineColor: linkUnderlineColor,
                    isDockedInputActive: initiallyDocked,
                    keybindings: activeKeybindings
                )
            }
        }
    }
}
