import SwiftUI

@MainActor
struct TerminalHostView: View {
    let appState: AppState

    var body: some View {
        ZStack {
            ForEach(appState.workspaces) { workspace in
                ForEach(workspace.tabs) { tab in
                    let isActive =
                        workspace.id == appState.activeWorkspace?.id
                        && tab.id == workspace.activeTab?.id

                    TerminalLeafView(
                        tab: tab,
                        workingDirectory: workspace.rootURL,
                        isActive: isActive,
                        config: appState.config,
                        isOverlayActive: appState.isQuickSwitcherOpen || appState.isDiffDrawerOpen,
                        blockCopyRequest: isActive ? appState.blockCopyRequest : nil
                    )
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(TerminalConfigAdapter.backgroundColor(for: appState.config))
    }
}
