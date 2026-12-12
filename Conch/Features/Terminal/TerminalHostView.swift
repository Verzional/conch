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
                        workspaceID: workspace.id,
                        workingDirectory: workspace.rootURL,
                        isActive: isActive,
                        config: appState.config,
                        isOverlayActive: appState.isQuickSwitcherOpen
                            || appState.isUnstagedPopoverOpen
                            || appState.isDiffDrawerOpen,
                        sessionStore: appState.sessionStore,
                        blockCopyRequest: isActive ? appState.blockCopyRequest : nil,
                        onSpawnPreset: { presetName in
                            _ = appState.spawnPreset(
                                named: presetName,
                                in: workspace,
                                replacingTabID: tab.id
                            )
                        },
                        onWorkingDirectoryChange: { newDirectory in
                            appState.updateTabWorkingDirectory(newDirectory, for: tab, in: workspace)
                        }
                    )
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(TerminalConfigAdapter.backgroundColor(for: appState.config))
    }
}
