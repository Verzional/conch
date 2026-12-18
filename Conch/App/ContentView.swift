import AppKit
import SwiftUI

@MainActor
struct ContentView: View {
    let appState: AppState
    var notificationCoordinator: NotificationCoordinator? = nil
    var hostWindowProvider: (() -> NSWindow?)? = nil
    @State private var isFullScreen = false
    @State private var isPresentingFolderPicker = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var sidebarDrawerWidth: CGFloat {
        ConchTheme.sidebarWidth + 1
    }

    private var toggleLeadingOffset: CGFloat {
        if appState.isSidebarVisible {
            return ConchTheme.sidebarWidth - 14 - 24
        }
        return isFullScreen ? 10 : 78
    }

    private var palette: ConchPalette {
        ConchTheme.palette(for: appState.config.theme)
    }

    var body: some View {
        ZStack {
            mainLayout

            if appState.isUnstagedPopoverOpen {
                UnstagedChangesPopover(appState: appState)
                    .transition(.opacity)
                    .zIndex(20)
            }

            if appState.isQuickSwitcherOpen {
                WorkspaceQuickSwitcher(appState: appState)
                    .transition(.opacity)
                    .zIndex(30)
            }
        }
        .animation(
            reduceMotion ? nil : .easeOut(duration: 0.14),
            value: appState.isUnstagedPopoverOpen
        )
        .background(palette.canvas)
        .background(
            WindowFullScreenReader(isFullScreen: $isFullScreen)
        )
        .background(
            WindowBackgroundSync(
                backgroundColor: TerminalConfigAdapter.backgroundNSColor(for: appState.config),
                appearanceName: palette.nsAppearanceName
            )
        )
        .onChange(of: appState.addWorkspacePickerRequestID) { _, requestID in
            guard requestID != nil else { return }
            presentAddWorkspaceFolderPicker()
        }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
        ) { _ in
            appState.refreshWorkspacesGitStatusIfNeeded()
        }
        .environment(\.conchPalette, palette)
        .preferredColorScheme(palette.colorScheme)
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 780, minHeight: 500)
    }

    private var mainLayout: some View {
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                WorkspaceSidebar(appState: appState)
                palette.hairline.frame(width: 1)
            }
            .frame(width: sidebarDrawerWidth)
            .frame(width: appState.isSidebarVisible ? sidebarDrawerWidth : 0, alignment: .trailing)
            .clipped()
            .zIndex(1)
            .allowsHitTesting(appState.isSidebarVisible)
            .accessibilityHidden(!appState.isSidebarVisible)

            VStack(spacing: 0) {
                TabBarView(appState: appState, isFullScreen: isFullScreen)

                palette.hairline.frame(height: 1)

                TerminalHostView(
                    appState: appState,
                    notificationCoordinator: notificationCoordinator
                )
            }
        }
        .overlay(alignment: .topLeading) {
            HStack(spacing: 6) {
                IconButton(
                    symbol: "sidebar.left",
                    help: appState.isSidebarVisible ? "Hide Sidebar (⌘B)" : "Show Sidebar (⌘B)"
                ) {
                    withAnimation(ConchTheme.sidebarAnimation) {
                        appState.isSidebarVisible.toggle()
                    }
                }

                palette.hairline
                    .frame(width: 1, height: 14)
                    .opacity(appState.isSidebarVisible ? 0 : 1)
                    .allowsHitTesting(false)
            }
            .frame(height: ConchTheme.headerHeight)
            .offset(x: toggleLeadingOffset)
            .animation(
                reduceMotion ? nil : ConchTheme.sidebarAnimation,
                value: isFullScreen
            )
        }
    }

    private func presentAddWorkspaceFolderPicker() {
        guard !isPresentingFolderPicker else { return }
        isPresentingFolderPicker = true

        DispatchQueue.main.async {
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.allowsMultipleSelection = false
            panel.canCreateDirectories = true
            panel.prompt = "Add Workspace"

            let handleCompletion: (NSApplication.ModalResponse) -> Void = { response in
                isPresentingFolderPicker = false
                guard response == .OK, let url = panel.url else { return }
                DispatchQueue.main.async {
                    appState.addWorkspace(url: url)
                }
            }

            if let targetWindow = hostWindowProvider?() ?? NSApp.mainWindow ?? NSApp.keyWindow {
                if targetWindow.isMiniaturized {
                    targetWindow.deminiaturize(nil)
                }
                if !targetWindow.isKeyWindow {
                    targetWindow.makeKeyAndOrderFront(nil)
                }
                panel.beginSheetModal(for: targetWindow, completionHandler: handleCompletion)
            } else {
                panel.begin(completionHandler: handleCompletion)
            }
        }
    }
}
