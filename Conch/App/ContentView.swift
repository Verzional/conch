import AppKit
import SwiftUI

@MainActor
struct ContentView: View {
    let appState: AppState
    var notificationCoordinator: NotificationCoordinator? = nil
    var windowID: UUID? = nil
    var inputBridge: ActiveTerminalInputBridge? = nil
    var activePaneDrag: PaneDragSource? = nil
    var regularWindowCount: Int = 0
    var hostWindowProvider: (() -> NSWindow?)? = nil
    var configWarnings: [ConfigDiagnostic] = []
    var showDiagnosticsCopiedToast: Bool = false
    var onBeginPaneDrag: ((PaneDragSource) -> Void)? = nil
    var onEndPaneDrag: ((PaneDragSource) -> Void)? = nil
    var onDropPaneOnPane: ((PaneDragSource, UUID, PaneDropZone, UUID, UUID) -> Bool)? = nil
    var onExtractPaneToNewTab: ((PaneDragSource, UUID, Int?) -> Bool)? = nil
    var onMovePaneToNewTab: ((UUID, UUID, UUID) -> Void)? = nil
    var onRequestCloseTab: ((UUID, Workspace) -> Void)? = nil
    var onRequestCloseFocusedPane: (() -> Void)? = nil
    var onRequestRemoveWorkspace: ((UUID) -> Void)? = nil
    var onRequestRemoveWorktree: ((GitWorktree, URL, @escaping (Result<Void, Error>) -> Void) -> Void)? = nil
    var onOpenConfigAtLine: ((Int?) -> Void)? = nil
    var onDismissConfigWarnings: (() -> Void)? = nil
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
        ConchTheme.palette(for: appState.effectiveTheme)
    }

    var body: some View {
        ZStack {
            mainLayout

            ZStack {
                if appState.isUnstagedPopoverOpen {
                    UnstagedChangesPopover(appState: appState)
                        .transition(.opacity)
                }
            }
            .animation(
                reduceMotion ? nil : .easeOut(duration: 0.14),
                value: appState.isUnstagedPopoverOpen
            )
            .zIndex(20)

            if appState.isQuickSwitcherOpen {
                WorkspaceQuickSwitcher(appState: appState)
                    .transition(.opacity)
                    .zIndex(30)
            }

            if appState.isWorktreesOverlayPresented {
                WorktreesOverlay(
                    appState: appState,
                    hostWindowProvider: hostWindowProvider,
                    onRequestRemoveWorktree: onRequestRemoveWorktree
                )
                .transition(.opacity)
                .zIndex(32)
            }

            if appState.isShortcutCardOpen {
                ShortcutCardOverlay(
                    keybindings: appState.config.keybindings,
                    quickTerminalHotkey: appState.config.quickTerminalHotkey,
                    onDismiss: { appState.isShortcutCardOpen = false }
                )
                .transition(.opacity)
                .zIndex(35)
            }
        }
        .background(palette.canvas.opacity(appState.config.isOpaqueBackground ? 1 : 0))
        .background(
            WindowFullScreenReader(isFullScreen: $isFullScreen)
        )
        .background(
            WindowBackgroundSync(
                backgroundColor: TerminalConfigAdapter.backgroundNSColor(
                    for: appState.config,
                    theme: appState.effectiveTheme
                ),
                appearanceName: palette.nsAppearanceName,
                backgroundOpacity: appState.config.backgroundOpacity,
                backgroundBlur: appState.config.backgroundBlur
            )
            .ignoresSafeArea(.container, edges: .top)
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
                WorkspaceSidebar(
                    appState: appState,
                    onRequestRemoveWorkspace: onRequestRemoveWorkspace
                )
                palette.hairline.frame(width: 1)
            }
            .frame(width: sidebarDrawerWidth)
            .frame(width: appState.isSidebarVisible ? sidebarDrawerWidth : 0, alignment: .trailing)
            .clipped()
            .zIndex(1)
            .allowsHitTesting(appState.isSidebarVisible)
            .accessibilityHidden(!appState.isSidebarVisible)

            VStack(spacing: 0) {
                TabBarView(
                    appState: appState,
                    isFullScreen: isFullScreen,
                    windowID: windowID,
                    activePaneDrag: activePaneDrag,
                    onExtractPaneToNewTab: onExtractPaneToNewTab,
                    onRequestCloseTab: onRequestCloseTab
                )

                palette.hairline.frame(height: 1)

                ZStack(alignment: .top) {
                    TerminalHostView(
                        appState: appState,
                        notificationCoordinator: notificationCoordinator,
                        externalInputBridge: inputBridge,
                        windowID: windowID,
                        activePaneDrag: activePaneDrag,
                        regularWindowCount: regularWindowCount,
                        onBeginPaneDrag: onBeginPaneDrag,
                        onEndPaneDrag: onEndPaneDrag,
                        onDropPaneOnPane: onDropPaneOnPane,
                        onMovePaneToNewTab: onMovePaneToNewTab,
                        onRequestCloseFocusedPane: onRequestCloseFocusedPane
                    )

                    if !configWarnings.isEmpty {
                        ConfigWarningBanner(
                            warnings: configWarnings,
                            onOpenConfig: { line in onOpenConfigAtLine?(line) },
                            onDismiss: { onDismissConfigWarnings?() }
                        )
                        .padding(.top, 8)
                        .padding(.horizontal, 12)
                        .zIndex(15)
                    }

                    if showDiagnosticsCopiedToast {
                        diagnosticsCopiedToast
                            .padding(.top, configWarnings.isEmpty ? 10 : 54)
                            .padding(.trailing, 12)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .allowsHitTesting(false)
                            .zIndex(16)
                    }
                }
            }
        }
        .overlay(alignment: .topLeading) {
            HStack(spacing: 6) {
                IconButton(
                    symbol: "sidebar.left",
                    help: appState.isSidebarVisible ? "Hide Sidebar (⌘B)" : "Show Sidebar (⌘B)"
                ) {
                    withAnimation(reduceMotion ? nil : ConchTheme.sidebarAnimation) {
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

    private var diagnosticsCopiedToast: some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(palette.textSecondary)
            Text("Diagnostics copied")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(palette.textPrimary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(palette.elevated)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(palette.hairlineElevated, lineWidth: 1)
        )
        .shadow(
            color: Color.black.opacity(palette.popoverShadowOpacity),
            radius: 10,
            y: 3
        )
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
