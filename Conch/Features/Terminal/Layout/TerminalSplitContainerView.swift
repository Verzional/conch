import AppKit
import SwiftUI

/// Renders all panes of a `TerminalTab` via a flat `ForEach(tab.allPanes)` positioned by
/// `TerminalSplitLayout` frames so splitting or unsplitting never alters a pane's SwiftUI
/// structural identity or recreates its underlying Ghostty `NSView`.
@MainActor
struct TerminalSplitContainerView: View {
    let tab: TerminalTab
    let workspace: Workspace
    let isTabActive: Bool
    let appState: AppState
    let inputBridge: ActiveTerminalInputBridge
    let notificationCoordinator: NotificationCoordinator?
    var windowID: UUID? = nil
    var activePaneDrag: PaneDragSource? = nil
    var regularWindowCount: Int = 0
    var onBeginPaneDrag: ((PaneDragSource) -> Void)? = nil
    var onEndPaneDrag: ((PaneDragSource) -> Void)? = nil
    var onDropPaneOnPane: ((PaneDragSource, UUID, PaneDropZone) -> Bool)? = nil
    var onMovePaneToNewTab: ((UUID) -> Void)? = nil
    var onRequestCloseFocusedPane: (() -> Void)? = nil
    var onSurfaceClosed: ((_ paneID: UUID, _ tabID: UUID, _ processAlive: Bool) -> Void)? = nil

    @State private var activeDropPreview: PaneDropPreviewTarget? = nil

    private var isOverlayActive: Bool {
        appState.isQuickSwitcherOpen
            || appState.isUnstagedPopoverOpen
            || appState.isTerminalSearchOpen
            || appState.isShortcutCardOpen
            || appState.isWorktreesOverlayPresented
    }

    private var canShowDragHandles: Bool {
        guard isTabActive,
            !isOverlayActive,
            !tab.isZoomed,
            windowID != nil,
            onBeginPaneDrag != nil
        else {
            return false
        }
        return tab.isSplit || workspace.tabs.count > 1 || regularWindowCount > 1
    }

    var body: some View {
        GeometryReader { proxy in
            let activeZoomedPaneID = tab.isZoomed ? tab.zoomedPaneID : nil
            let layout = TerminalSplitLayout.compute(
                node: tab.rootNode,
                in: proxy.size,
                zoomedPaneID: activeZoomedPaneID
            )
            let isSplit = tab.isSplit

            ZStack(alignment: .topLeading) {
                ForEach(tab.allPanes) { pane in
                    let frame = layout.paneFrames[pane.id] ?? .zero
                    let isFocused = isTabActive && pane.id == tab.focusedPaneID
                    let isZoomedPane = activeZoomedPaneID == pane.id
                    let isHiddenByZoom = activeZoomedPaneID != nil && !isZoomedPane
                    let isPaneVisible = isTabActive && !isHiddenByZoom

                    let isDraggedSource = activePaneDrag?.paneID == pane.id
                    let paneOpacity: Double =
                        isHiddenByZoom ? 0 : (isDraggedSource ? 0.45 : 1)
                    TerminalLeafView(
                        pane: pane,
                        tab: tab,
                        workspaceID: workspace.id,
                        workspaceName: workspace.name,
                        workingDirectory: workspace.rootURL,
                        isVisibleInTab: isPaneVisible,
                        isFocused: isFocused,
                        isSplit: isSplit,
                        config: appState.config,
                        effectiveTheme: appState.effectiveTheme,
                        isOverlayActive: isOverlayActive,
                        isSearchOpen: isFocused && appState.isTerminalSearchOpen,
                        searchCommandRequest: isFocused ? appState.searchCommandRequest : nil,
                        sessionStore: appState.sessionStore,
                        persistsSession: appState.persistsSession,
                        inputBridge: inputBridge,
                        blockCopyRequest: isFocused ? appState.blockCopyRequest : nil,
                        clearScrollbackRequest: isFocused ? appState.clearScrollbackRequest : nil,
                        onFocusPane: {
                            appState.focusPane(id: pane.id, in: tab, workspace: workspace)
                        },
                        onCloseSearch: { appState.closeTerminalSearch() },
                        onOpenSearch: { appState.openTerminalSearch() },
                        onRequestClearScrollback: { appState.requestClearScrollback() },
                        onSplitPane: { axis in appState.splitFocusedPane(axis: axis) },
                        onMovePaneToNewTab: onMovePaneToNewTab.map { handler in
                            { handler(pane.id) }
                        },
                        onRequestCloseFocusedPane: { onRequestCloseFocusedPane?() },
                        onSurfaceClosed: onSurfaceClosed.map { handler in
                            { processAlive in
                                handler(pane.id, tab.id, processAlive)
                            }
                        },
                        onSpawnPreset: { presetName in
                            _ = appState.spawnPreset(
                                named: presetName,
                                in: workspace,
                                replacingTabID: tab.id
                            )
                        },
                        onWorkingDirectoryChange: { newDirectory in
                            appState.updatePaneWorkingDirectory(
                                newDirectory, for: pane, in: workspace
                            )
                        },
                        onNotify: { payload, isBell in
                            let targetAppState = appState
                            let targetWorkspaceID = workspace.id
                            let targetTabID = tab.id
                            notificationCoordinator?.postNotification(
                                payload: payload,
                                workspaceID: targetWorkspaceID,
                                tabID: targetTabID,
                                paneID: pane.id,
                                isBell: isBell,
                                shouldStillDeliver: { [weak targetAppState] in
                                    guard let targetAppState,
                                        targetAppState.config.notificationsEnabled,
                                        let liveWorkspace = targetAppState.workspaces.first(where: {
                                            $0.id == targetWorkspaceID
                                        }),
                                        liveWorkspace.tabs.contains(where: { $0.id == targetTabID })
                                    else {
                                        return false
                                    }
                                    return true
                                }
                            )
                        }
                    )
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
                    .opacity(paneOpacity)
                    .allowsHitTesting(!isHiddenByZoom)
                    .zIndex(isZoomedPane ? 1 : 0)
                    .transaction { $0.animation = nil }
                }

                if canShowDragHandles, let windowID {
                    ForEach(tab.allPanes) { pane in
                        let frame = layout.paneFrames[pane.id] ?? .zero
                        if frame.width >= 64 && frame.height >= 40 {
                            let dragSource = PaneDragSource(
                                paneID: pane.id,
                                sourceWindowID: windowID,
                                sourceWorkspaceID: workspace.id,
                                sourceTabID: tab.id
                            )
                            PaneDragHandleView(
                                source: dragSource,
                                paneWidth: frame.width,
                                dragLabel: dragPreviewLabel(for: pane),
                                isSourceDragging: activePaneDrag?.paneID == pane.id,
                                onBeginDrag: { source in
                                    if tab.zoomedPaneID != nil {
                                        tab.zoomedPaneID = nil
                                    }
                                    onBeginPaneDrag?(source)
                                },
                                onEndDrag: { source in
                                    activeDropPreview = nil
                                    onEndPaneDrag?(source)
                                }
                            )
                            .offset(x: frame.minX, y: frame.minY)
                            .zIndex(4)
                        }
                    }
                }

                if isTabActive && !layout.dividers.isEmpty {
                    ForEach(layout.dividers) { divider in
                        SplitDividerView(divider: divider) { splitID, newRatio, persist in
                            appState.updateSplitRatio(
                                splitID: splitID,
                                ratio: newRatio,
                                in: tab,
                                persist: persist
                            )
                        }
                    }
                }

                if isTabActive,
                    activePaneDrag != nil,
                    windowID != nil,
                    let onDropPaneOnPane
                {
                    PaneDropDestinationView(
                        paneFrames: layout.paneFrames,
                        activePaneDrag: activePaneDrag,
                        onPreviewChange: { preview in
                            if activeDropPreview != preview {
                                activeDropPreview = preview
                            }
                        },
                        onPerformDrop: { source, targetPaneID, zone in
                            activeDropPreview = nil
                            return onDropPaneOnPane(source, targetPaneID, zone)
                        }
                    )
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .zIndex(5)
                }

                if isTabActive, let activeDropPreview {
                    PaneDropPreviewOverlay(target: activeDropPreview)
                        .zIndex(6)
                }
            }
            .coordinateSpace(name: "splitContainer")
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            .onChange(of: activePaneDrag) { _, newDrag in
                if newDrag == nil && activeDropPreview != nil {
                    activeDropPreview = nil
                }
            }
            .onChange(of: isTabActive) { _, active in
                if !active && activeDropPreview != nil {
                    activeDropPreview = nil
                }
            }
        }
    }

    private func dragPreviewLabel(for pane: TerminalPane) -> String {
        let folder = (pane.liveWorkingDirectoryURL ?? workspace.rootURL).lastPathComponent
        if !folder.isEmpty && folder != "/" {
            return folder
        }
        let trimmedTabName = tab.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedTabName.isEmpty ? "Shell" : trimmedTabName
    }
}

@MainActor
private struct SplitDividerView: View {
    let divider: SplitDividerGeometry
    let onRatioChange: (UUID, CGFloat, Bool) -> Void

    @State private var isHovered = false
    @State private var isDragging = false
    @State private var hasPushedCursor = false
    @Environment(\.conchPalette) private var palette

    private var resizeCursor: NSCursor {
        divider.axis == .horizontal ? .resizeLeftRight : .resizeUpDown
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Rectangle()
                .fill((isHovered || isDragging) ? palette.hairlineElevated : palette.hairline)
                .frame(width: divider.lineFrame.width, height: divider.lineFrame.height)
                .offset(x: divider.lineFrame.minX, y: divider.lineFrame.minY)
                .allowsHitTesting(false)

            Color.clear
                .contentShape(Rectangle())
                .frame(width: divider.hitFrame.width, height: divider.hitFrame.height)
                .offset(x: divider.hitFrame.minX, y: divider.hitFrame.minY)
                .onHover { hovering in
                    isHovered = hovering
                    updateCursorState()
                }
                .onTapGesture(count: 2) {
                    onRatioChange(divider.id, 0.5, true)
                }
                .gesture(
                    DragGesture(minimumDistance: 2, coordinateSpace: .named("splitContainer"))
                        .onChanged { value in
                            if !isDragging {
                                isDragging = true
                                updateCursorState()
                            }
                            let location =
                                divider.axis == .horizontal
                                ? value.location.x
                                : value.location.y
                            let newRatio = TerminalSplitLayout.ratio(
                                forDragLocation: location,
                                in: divider
                            )
                            onRatioChange(divider.id, newRatio, false)
                        }
                        .onEnded { value in
                            let location =
                                divider.axis == .horizontal
                                ? value.location.x
                                : value.location.y
                            let newRatio = TerminalSplitLayout.ratio(
                                forDragLocation: location,
                                in: divider
                            )
                            isDragging = false
                            updateCursorState()
                            onRatioChange(divider.id, newRatio, true)
                        }
                )
        }
        .transaction { $0.animation = nil }
        .onDisappear {
            isHovered = false
            isDragging = false
            popCursorIfNeeded()
        }
    }

    private func updateCursorState() {
        if isHovered || isDragging {
            pushCursorIfNeeded()
        } else {
            popCursorIfNeeded()
        }
    }

    private func pushCursorIfNeeded() {
        guard !hasPushedCursor else { return }
        resizeCursor.push()
        hasPushedCursor = true
    }

    private func popCursorIfNeeded() {
        guard hasPushedCursor else { return }
        NSCursor.pop()
        hasPushedCursor = false
    }
}
