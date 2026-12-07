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
        self._state = ObservedObject(wrappedValue: tab.terminalState)
    }

    var body: some View {
        TerminalSurfaceView(context: state)
            .opacity(isActive ? 1 : 0)
            .transaction { $0.animation = nil }
            .allowsHitTesting(isActive)
            .onAppear {
                TerminalSurfaceBootstrapper.configureIfNeeded(
                    tab: tab,
                    workingDirectory: workingDirectory,
                    config: config,
                    isActive: isActive
                )
                if state.isSurfaceVisible != isActive {
                    state.isSurfaceVisible = isActive
                }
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
                TerminalSurfaceBootstrapper.applyAppearance(config: newConfig, to: tab)
            }
            .onChange(of: state.lastCommandExitCode) { _, exitCode in
                tab.hasError = (exitCode ?? 0) != 0
            }
    }
}
