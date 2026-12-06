import GhosttyTerminal
import SwiftUI

@MainActor
struct TerminalLeafView: View {
    let tab: TerminalTab
    let workingDirectory: URL
    let isActive: Bool

    @ObservedObject private var state: TerminalViewState

    init(tab: TerminalTab, workingDirectory: URL, isActive: Bool) {
        self.tab = tab
        self.workingDirectory = workingDirectory
        self.isActive = isActive
        self._state = ObservedObject(wrappedValue: tab.terminalState)
    }

    var body: some View {
        TerminalSurfaceView(context: state)
            .opacity(isActive ? 1 : 0)
            .allowsHitTesting(isActive)
            .onAppear {
                configureIfNeeded()
                state.isSurfaceVisible = isActive
            }
            .onChange(of: isActive) { _, active in
                state.isSurfaceVisible = active
            }
    }

    private func configureIfNeeded() {
        guard !tab.hasConfiguredSurface else { return }
        tab.hasConfiguredSurface = true
        state.configuration = TerminalSurfaceOptions(
            backend: .exec,
            workingDirectory: workingDirectory.path,
            command: tab.initialCommand,
            waitAfterCommand: tab.initialCommand != nil ? true : nil,
            resizeThrottleMilliseconds: 40
        )
    }
}
