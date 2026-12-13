import SwiftUI

@MainActor
struct TerminalHostView: View {
    let appState: AppState

    @State private var inputBridge = ActiveTerminalInputBridge()
    @State private var paneHeight: CGFloat = 0

    var body: some View {
        ZStack(alignment: .bottom) {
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
                            inputBridge: inputBridge,
                            blockCopyRequest: isActive ? appState.blockCopyRequest : nil,
                            onSpawnPreset: { presetName in
                                _ = appState.spawnPreset(
                                    named: presetName,
                                    in: workspace,
                                    replacingTabID: tab.id
                                )
                            },
                            onWorkingDirectoryChange: { newDirectory in
                                appState.updateTabWorkingDirectory(
                                    newDirectory, for: tab, in: workspace
                                )
                            }
                        )
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Strictly ONE persistent AppKit CommandInputTextView per window — never destroyed
            // or recreated across tab switches, workspace switches, or TUI command handoffs.
            TerminalInputBar(
                bridge: inputBridge,
                config: appState.config,
                availablePaneHeight: paneHeight > 0 ? paneHeight : nil
            )
        }
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear {
                        if abs(paneHeight - proxy.size.height) > 0.5 {
                            paneHeight = proxy.size.height
                        }
                    }
                    .onChange(of: proxy.size.height) { _, newHeight in
                        if abs(paneHeight - newHeight) > 0.5 {
                            paneHeight = newHeight
                        }
                    }
            }
        )
        .onChange(of: appState.activeWorkspace?.id) { _, activeWorkspaceID in
            if activeWorkspaceID == nil {
                inputBridge.activeTabID = nil
                inputBridge.isVisible = false
                inputBridge.isFocused = false
                inputBridge.isAutocompleteVisible = false
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(TerminalConfigAdapter.backgroundColor(for: appState.config))
    }
}
