import SwiftUI
import UniformTypeIdentifiers

// MARK: - Terminal Host View

@MainActor
struct TerminalHostView: View {
    let appState: AppState
    var notificationCoordinator: NotificationCoordinator? = nil
    var isHostVisible: Bool = true
    var externalInputBridge: ActiveTerminalInputBridge? = nil
    var windowID: UUID? = nil
    var activePaneDrag: PaneDragSource? = nil
    var regularWindowCount: Int = 0
    var onBeginPaneDrag: ((PaneDragSource) -> Void)? = nil
    var onEndPaneDrag: ((PaneDragSource) -> Void)? = nil
    var onDropPaneOnPane: ((PaneDragSource, UUID, PaneDropZone, UUID, UUID) -> Bool)? = nil
    var onMovePaneToNewTab: ((UUID, UUID, UUID) -> Void)? = nil
    var onRequestCloseFocusedPane: (() -> Void)? = nil
    var onSurfaceClosed: ((_ paneID: UUID, _ tabID: UUID, _ processAlive: Bool) -> Void)? = nil

    @State private var fallbackInputBridge = ActiveTerminalInputBridge()
    @State private var isCanvasDropTargeted = false

    private var inputBridge: ActiveTerminalInputBridge {
        externalInputBridge ?? fallbackInputBridge
    }

    private var isOverlayActive: Bool {
        appState.isQuickSwitcherOpen
            || appState.isUnstagedPopoverOpen
            || appState.isTerminalSearchOpen
            || appState.isShortcutCardOpen
            || appState.isWorktreesOverlayPresented
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            ZStack {
                ForEach(appState.workspaces) { workspace in
                    ForEach(workspace.tabs) { tab in
                        let isActive =
                            isHostVisible
                            && workspace.id == appState.activeWorkspace?.id
                            && tab.id == workspace.activeTab?.id

                        TerminalTabContainerView(
                            tab: tab,
                            workspace: workspace,
                            isActive: isActive,
                            appState: appState,
                            inputBridge: inputBridge,
                            notificationCoordinator: notificationCoordinator,
                            windowID: windowID,
                            activePaneDrag: activePaneDrag,
                            regularWindowCount: regularWindowCount,
                            onBeginPaneDrag: onBeginPaneDrag,
                            onEndPaneDrag: onEndPaneDrag,
                            onDropPaneOnPane: onDropPaneOnPane.map { handler in
                                { source, targetPaneID, zone in
                                    handler(source, targetPaneID, zone, tab.id, workspace.id)
                                }
                            },
                            onMovePaneToNewTab: onMovePaneToNewTab.map { handler in
                                { paneID in
                                    handler(paneID, tab.id, workspace.id)
                                }
                            },
                            onRequestCloseFocusedPane: onRequestCloseFocusedPane,
                            onSurfaceClosed: onSurfaceClosed
                        )
                    }
                }

                if appState.workspaces.isEmpty {
                    EmptyTerminalCanvasView(
                        recentWorkspaceURLs: appState.availableRecentWorkspaceURLs,
                        isDropTargeted: isCanvasDropTargeted,
                        isOverlayActive: isOverlayActive,
                        onOpenFolderPicker: { appState.requestAddWorkspacePicker() },
                        onOpenHome: {
                            appState.addOrFocusWorkspace(
                                at: FileManager.default.homeDirectoryForCurrentUser
                            )
                        },
                        onShowShortcuts: { appState.toggleShortcutCard() },
                        onOpenRecentWorkspace: { url in appState.addOrFocusWorkspace(at: url) }
                    )
                    .onDrop(of: [.fileURL], isTargeted: $isCanvasDropTargeted) { providers in
                        FolderDropHandler.handleDrop(providers: providers) { folders in
                            for folder in folders {
                                appState.addOrFocusWorkspace(at: folder)
                            }
                        }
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
                config: appState.config,
                isOverlayActive: isOverlayActive
            )
        }
        .onAppear {
            inputBridge.isOverlayActive = isOverlayActive
            if appState.workspaces.isEmpty {
                inputBridge.clearActiveOwner()
            }
        }
        .onChange(of: isOverlayActive) { _, overlayActive in
            if inputBridge.isOverlayActive != overlayActive {
                inputBridge.isOverlayActive = overlayActive
            }
        }
        .onChange(of: appState.workspaces.isEmpty) { _, isEmpty in
            if isEmpty {
                inputBridge.clearActiveOwner()
            } else {
                isCanvasDropTargeted = false
            }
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
        .background(
            TerminalConfigAdapter.backgroundColor(
                for: appState.config,
                theme: appState.effectiveTheme
            )
            .opacity(
                appState.config.isOpaqueBackground
                    ? 1
                    : (appState.workspaces.isEmpty
                        ? ConchConfig.clampedBackgroundOpacity(appState.config.backgroundOpacity)
                        : 0)
            )
        )
    }
}

// MARK: - Tab Container View

@MainActor
private struct TerminalTabContainerView: View {
    let tab: TerminalTab
    let workspace: Workspace
    let isActive: Bool
    let appState: AppState
    let inputBridge: ActiveTerminalInputBridge
    let notificationCoordinator: NotificationCoordinator?
    let windowID: UUID?
    let activePaneDrag: PaneDragSource?
    let regularWindowCount: Int
    let onBeginPaneDrag: ((PaneDragSource) -> Void)?
    let onEndPaneDrag: ((PaneDragSource) -> Void)?
    let onDropPaneOnPane: ((PaneDragSource, UUID, PaneDropZone) -> Bool)?
    let onMovePaneToNewTab: ((UUID) -> Void)?
    let onRequestCloseFocusedPane: (() -> Void)?
    let onSurfaceClosed: ((_ paneID: UUID, _ tabID: UUID, _ processAlive: Bool) -> Void)?

    private var reservedInputBarHeight: CGFloat {
        let activeBarHeight =
            isActive ? inputBridge.barHeight : TerminalInputDockLayout.restingReservedHeight
        return TerminalInputDockLayout.reservedBottomHeight(
            shouldShowInputBar: tab.focusedPane.wantsDockedInputBar,
            isActive: isActive,
            activeBarHeight: activeBarHeight
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            TerminalSplitContainerView(
                tab: tab,
                workspace: workspace,
                isTabActive: isActive,
                appState: appState,
                inputBridge: inputBridge,
                notificationCoordinator: notificationCoordinator,
                windowID: windowID,
                activePaneDrag: activePaneDrag,
                regularWindowCount: regularWindowCount,
                onBeginPaneDrag: onBeginPaneDrag,
                onEndPaneDrag: onEndPaneDrag,
                onDropPaneOnPane: onDropPaneOnPane,
                onMovePaneToNewTab: onMovePaneToNewTab,
                onRequestCloseFocusedPane: onRequestCloseFocusedPane,
                onSurfaceClosed: onSurfaceClosed
            )

            if reservedInputBarHeight > 0 {
                // Tab-level spacer reserves exact space beneath the tab's terminal surface(s)
                // for the window's single persistent TerminalInputBar (keeping inactive tabs pinned
                // at resting height for zero PTY SIGWINCH on tab switch).
                Color.clear
                    .frame(height: reservedInputBarHeight)
                    .allowsHitTesting(false)
            }
        }
    }
}

// MARK: - Persistent Input Bar Overlay

@MainActor
private struct TerminalInputBarOverlay: View {
    let bridge: ActiveTerminalInputBridge
    let config: ConchConfig
    let isOverlayActive: Bool

    @State private var paneHeight: CGFloat = 0

    private var popoverFont: Font {
        let clamped = min(13.0, max(11.5, ConchConfig.clampedFontSize(config.fontSize) - 0.5))
        return TerminalConfigAdapter.monospacedFont(for: config, size: CGFloat(clamped))
    }

    private var autocompleteLeadingInset: CGFloat {
        let base = TerminalConfigAdapter.windowPaddingX
        let width = bridge.prefixWidth
        guard width > 0 else { return base }
        return min(base + width + 8, 220)
    }

    private var showsAutocompletePopover: Bool {
        bridge.isVisible
            && !isOverlayActive
            && !bridge.isHistorySearchOpen
            && bridge.isAutocompleteVisible
            && !bridge.autocompleteItems.isEmpty
    }

    private var showsHistorySearchPopover: Bool {
        bridge.isVisible && !isOverlayActive && bridge.isHistorySearchOpen
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if showsHistorySearchPopover {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        bridge.onHistorySearchCancel?()
                    }
            }

            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 0)

                if showsAutocompletePopover {
                    AutocompletePopoverView(
                        items: bridge.autocompleteItems,
                        selectedIndex: bridge.autocompleteSelectedIndex,
                        font: popoverFont,
                        onAccept: { item in
                            bridge.onAcceptAutocompleteItem?(item)
                        }
                    )
                    .padding(.leading, autocompleteLeadingInset)
                    .padding(.bottom, 6)
                    .transition(.opacity)
                }

                if showsHistorySearchPopover {
                    HistorySearchPopoverView(
                        query: Binding(
                            get: { bridge.historySearchQuery },
                            set: { bridge.onHistorySearchQueryChange?($0) }
                        ),
                        scope: bridge.historySearchScope,
                        results: bridge.historySearchResults,
                        selectedIndex: bridge.historySearchSelectedIndex,
                        font: popoverFont,
                        focusRequest: bridge.historySearchFocusRequest,
                        onScopeChange: { bridge.onHistorySearchScopeChange?($0) },
                        onMoveUp: { bridge.onHistorySearchMoveUp?() },
                        onMoveDown: { bridge.onHistorySearchMoveDown?() },
                        onStepNext: { bridge.onHistorySearchStepNext?() },
                        onAccept: { bridge.onHistorySearchAccept?($0) },
                        onAcceptSelected: { bridge.onHistorySearchAcceptSelected?() },
                        onCancel: { bridge.onHistorySearchCancel?() }
                    )
                    .padding(.leading, TerminalConfigAdapter.windowPaddingX)
                    .padding(.trailing, TerminalConfigAdapter.windowPaddingX)
                    .padding(.bottom, 6)
                    .transition(.opacity)
                }

                TerminalInputBar(
                    bridge: bridge,
                    config: config,
                    availablePaneHeight: paneHeight > 0 ? paneHeight : nil
                )
            }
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
