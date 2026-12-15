import SwiftUI

@MainActor
struct TerminalHostView: View {
    let appState: AppState
    var notificationCoordinator: NotificationCoordinator? = nil

    @State private var inputBridge = ActiveTerminalInputBridge()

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
                            workspaceName: workspace.name,
                            workingDirectory: workspace.rootURL,
                            isActive: isActive,
                            config: appState.config,
                            isOverlayActive: appState.isQuickSwitcherOpen
                                || appState.isUnstagedPopoverOpen
                                || appState.isDiffDrawerOpen
                                || appState.isTerminalSearchOpen,
                            isSearchOpen: isActive && appState.isTerminalSearchOpen,
                            searchCommandRequest: isActive ? appState.searchCommandRequest : nil,
                            sessionStore: appState.sessionStore,
                            persistsSession: appState.persistsSession,
                            inputBridge: inputBridge,
                            blockCopyRequest: isActive ? appState.blockCopyRequest : nil,
                            onCloseSearch: { appState.closeTerminalSearch() },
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
                            },
                            onNotify: { payload, isBell in
                                notificationCoordinator?.postNotification(
                                    payload: payload,
                                    workspaceID: workspace.id,
                                    tabID: tab.id,
                                    isBell: isBell
                                )
                            }
                        )
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Strictly ONE persistent AppKit CommandInputTextView per window — never destroyed
            // or recreated across tab switches, workspace switches, or TUI command handoffs.
            // Pane-height measurement is isolated inside this overlay so vertical window resizes
            // never invalidate the workspace/tab ForEach tree above.
            TerminalInputBarOverlay(
                bridge: inputBridge,
                config: appState.config
            )
        }
        .onChange(of: appState.activeWorkspace?.id) { _, activeWorkspaceID in
            if activeWorkspaceID == nil {
                inputBridge.clearActiveOwner()
            }
        }
        .onChange(of: appState.activeWorkspace?.activeTabID) { _, _ in
            appState.closeTerminalSearch()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(TerminalConfigAdapter.backgroundColor(for: appState.config))
    }
}

@MainActor
private struct TerminalInputBarOverlay: View {
    let bridge: ActiveTerminalInputBridge
    let config: ConchConfig

    @State private var paneHeight: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            TerminalInputBar(
                bridge: bridge,
                config: config,
                availablePaneHeight: paneHeight > 0 ? paneHeight : nil
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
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
            .allowsHitTesting(false)
        )
    }
}
