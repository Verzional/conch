import CoreGraphics
import Foundation
import GhosttyTerminal

/// Pure per-tab boot-veil readiness state machine.
///
/// Newly spawned tabs start veiled (`isReady == false`) so Metal first-frame setup and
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
/// preventing a default-theme / double-surface initialization flash on new tabs.
@MainActor
enum TerminalSurfaceBootstrapper {
    static func configureIfNeeded(
        tab: TerminalTab,
        workingDirectory: URL,
        config: ConchConfig,
        isActive: Bool
    ) {
        guard !tab.hasConfiguredSurface else { return }
        tab.hasConfiguredSurface = true

        let state = tab.terminalState
        let backgroundColor = TerminalConfigAdapter.backgroundCGColor(for: config)

        let stagedDirectory = ConchShellIntegration.preparedStagingDirectory(
            defaultShell: config.normalizedDefaultShell
        )
        let hasShellIntegration = stagedDirectory != nil

        if state.makePlatformView == nil {
            let initiallyDocked =
                config.dockedInputBar
                && hasShellIntegration
                && TerminalInputBarPolicy.sanitizedSubmission(tab.initialCommand ?? "") == nil
            state.makePlatformView = {
                ConchTerminalView(
                    frame: .zero,
                    backgroundColor: backgroundColor,
                    isDockedInputActive: initiallyDocked
                )
            }
        }

        state.controller.setTheme(TerminalConfigAdapter.terminalTheme(for: config))
        state.controller.setTerminalConfiguration(
            TerminalConfigAdapter.terminalConfiguration(for: config)
        )
        var restoredScrollbackPath: String?
        if hasShellIntegration,
            tab.initialCommand == nil,
            let restored = tab.restoredScrollback,
            !restored.isEmpty,
            let stagedURL = ConchShellIntegration.stageRestoredScrollback(restored, for: tab.id)
        {
            restoredScrollbackPath = stagedURL.path
            tab.restoredScrollback = nil
        }

        let shellIntegrationEnv: [String: String]
        if let stagedDirectory {
            shellIntegrationEnv = ConchShellIntegration.environmentVariables(
                tabKind: tab.kind,
                initialCommand: tab.initialCommand,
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
            tabKind: tab.kind,
            initialCommand: tab.initialCommand,
            defaultShell: config.normalizedDefaultShell,
            bashRcFilePath: stagedDirectory?.appendingPathComponent(".bashrc", isDirectory: false).path,
            useShellIntegration: !shellIntegrationEnv.isEmpty
        )

        let initialDirectory = resolvedInitialWorkingDirectory(
            tab: tab,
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
    }

    private static func resolvedInitialWorkingDirectory(
        tab: TerminalTab,
        workspaceDirectory: URL
    ) -> URL {
        if let lastCWD = tab.lastWorkingDirectory {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: lastCWD.path, isDirectory: &isDir),
                isDir.boolValue
            {
                return lastCWD
            }
        }
        return workspaceDirectory
    }

    static func applyAppearance(config: ConchConfig, to tab: TerminalTab) {
        let state = tab.terminalState
        let backgroundColor = TerminalConfigAdapter.backgroundCGColor(for: config)

        state.controller.setTheme(TerminalConfigAdapter.terminalTheme(for: config))
        state.controller.setTerminalConfiguration(
            TerminalConfigAdapter.terminalConfiguration(for: config)
        )

        if let terminalView = state.attachedPlatformView as? ConchTerminalView {
            terminalView.setThemeBackgroundColor(backgroundColor)
        } else {
            let hasShellIntegration = ConchShellIntegration.isIntegrationAvailable(
                defaultShell: config.normalizedDefaultShell
            )
            let initiallyDocked =
                config.dockedInputBar
                && hasShellIntegration
                && TerminalInputBarPolicy.sanitizedSubmission(tab.initialCommand ?? "") == nil
            state.makePlatformView = {
                ConchTerminalView(
                    frame: .zero,
                    backgroundColor: backgroundColor,
                    isDockedInputActive: initiallyDocked
                )
            }
        }
    }
}
