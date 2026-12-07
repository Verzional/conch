import SwiftUI

@MainActor
struct ContentView: View {
    let appState: AppState
    @State private var isFullScreen = false

    private var sidebarDrawerWidth: CGFloat {
        ConchTheme.sidebarWidth + 1
    }

    private var toggleLeadingOffset: CGFloat {
        if appState.isSidebarVisible {
            return ConchTheme.sidebarWidth - 14 - 24
        }
        return isFullScreen ? 10 : 76
    }

    var body: some View {
        ZStack {
            mainLayout

            if appState.isQuickSwitcherOpen {
                WorkspaceQuickSwitcher(appState: appState)
            }
        }
        .background(ConchTheme.canvas)
        .background(
            WindowFullScreenReader(
                isFullScreen: $isFullScreen.animation(ConchTheme.sidebarAnimation))
        )
        .background(
            WindowBackgroundSync(
                backgroundColor: TerminalConfigAdapter.backgroundNSColor(for: appState.config))
        )
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 780, minHeight: 500)
    }

    private var mainLayout: some View {
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                WorkspaceSidebar(appState: appState)
                ConchTheme.hairline.frame(width: 1)
            }
            .frame(width: sidebarDrawerWidth)
            .frame(width: appState.isSidebarVisible ? sidebarDrawerWidth : 0, alignment: .trailing)
            .clipped()
            .allowsHitTesting(appState.isSidebarVisible)
            .accessibilityHidden(!appState.isSidebarVisible)

            VStack(spacing: 0) {
                TabBarView(appState: appState, isFullScreen: isFullScreen)

                ConchTheme.hairline.frame(height: 1)

                TerminalHostView(appState: appState)
            }
        }
        .overlay(alignment: .topLeading) {
            IconButton(
                symbol: "sidebar.left",
                help: appState.isSidebarVisible ? "Hide Sidebar (⌘B)" : "Show Sidebar (⌘B)"
            ) {
                withAnimation(ConchTheme.sidebarAnimation) {
                    appState.isSidebarVisible.toggle()
                }
            }
            .frame(height: ConchTheme.headerHeight)
            .offset(x: toggleLeadingOffset)
        }
    }
}
