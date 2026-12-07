import GhosttyTerminal
import SwiftUI

@MainActor
struct TerminalLeafView: View {
    let tab: TerminalTab
    let workingDirectory: URL
    let isActive: Bool
    let config: ConchConfig
    let isOverlayActive: Bool

    @ObservedObject private var state: TerminalViewState

    init(
        tab: TerminalTab,
        workingDirectory: URL,
        isActive: Bool,
        config: ConchConfig,
        isOverlayActive: Bool
    ) {
        self.tab = tab
        self.workingDirectory = workingDirectory
        self.isActive = isActive
        self.config = config
        self.isOverlayActive = isOverlayActive
        if tab.terminalState.makePlatformView == nil {
            tab.terminalState.makePlatformView = { ConchTerminalView(frame: .zero) }
        }
        self._state = ObservedObject(wrappedValue: tab.terminalState)
    }

    var body: some View {
        TerminalSurfaceView(context: state)
            .opacity(isActive ? 1 : 0)
            .transaction { $0.animation = nil }
            .allowsHitTesting(isActive)
            .onAppear {
                configureIfNeeded()
                state.isSurfaceVisible = isActive
                if isActive && !isOverlayActive {
                    state.requestFocus()
                }
            }
            .onChange(of: isActive) { _, active in
                state.isSurfaceVisible = active
                if active && !isOverlayActive {
                    state.requestFocus()
                }
            }
            .onChange(of: isOverlayActive) { _, overlayActive in
                if !overlayActive && isActive {
                    state.requestFocus()
                }
            }
            .onChange(of: config) { _, newConfig in
                applyAppearanceConfig(newConfig)
            }
            .onChange(of: state.lastCommandExitCode) { _, exitCode in
                tab.hasError = (exitCode ?? 0) != 0
            }
    }

    private func configureIfNeeded() {
        guard !tab.hasConfiguredSurface else { return }
        tab.hasConfiguredSurface = true
        applyAppearanceConfig(config)
        state.configuration = TerminalSurfaceOptions(
            backend: .exec,
            workingDirectory: workingDirectory.path,
            command: tab.initialCommand ?? config.normalizedDefaultShell,
            waitAfterCommand: tab.initialCommand != nil ? true : nil,
            resizeThrottleMilliseconds: 40
        )
    }

    private func applyAppearanceConfig(_ config: ConchConfig) {
        state.controller.setTheme(TerminalConfigAdapter.terminalTheme(for: config))
        state.controller.setTerminalConfiguration(
            TerminalConfigAdapter.terminalConfiguration(for: config))
    }
}
