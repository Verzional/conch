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
            return ConchTheme.sidebarWidth - 14 - 24  // directly above `+`
        }
        return isFullScreen ? 10 : 76  // far-left in full screen, beside traffic lights in windowed
    }

    var body: some View {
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
                // Header strip (Commit 4 replaces this with TabBarView)
                Color.clear
                    .frame(height: ConchTheme.headerHeight)
                    .background(ConchTheme.canvas)

                ConchTheme.hairline.frame(height: 1)

                TerminalHostView(appState: appState)
            }
        }
        .overlay(alignment: .topLeading) {
            SidebarIconButton(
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
        .background(ConchTheme.canvas)
        .background(
            WindowFullScreenReader(
                isFullScreen: $isFullScreen.animation(ConchTheme.sidebarAnimation))
        )
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 780, minHeight: 500)
    }
}
