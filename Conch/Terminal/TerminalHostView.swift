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
                        isActive: isActive
                    )
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 17 / 255, green: 18 / 255, blue: 22 / 255))  // #111216
    }
}
