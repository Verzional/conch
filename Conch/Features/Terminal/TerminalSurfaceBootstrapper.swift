import CoreGraphics
import Foundation
import GhosttyTerminal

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

        if state.makePlatformView == nil {
            state.makePlatformView = {
                ConchTerminalView(frame: .zero, backgroundColor: backgroundColor)
            }
        }

        state.controller.setTheme(TerminalConfigAdapter.terminalTheme(for: config))
        state.controller.setTerminalConfiguration(
            TerminalConfigAdapter.terminalConfiguration(for: config)
        )
        state.isSurfaceVisible = isActive
        state.configuration = TerminalSurfaceOptions(
            backend: .exec,
            workingDirectory: workingDirectory.path,
            command: tab.initialCommand ?? config.normalizedDefaultShell,
            waitAfterCommand: tab.initialCommand != nil ? true : nil,
            resizeThrottleMilliseconds: 40
        )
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
            state.makePlatformView = {
                ConchTerminalView(frame: .zero, backgroundColor: backgroundColor)
            }
        }
    }
}
