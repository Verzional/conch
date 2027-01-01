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
    var onRequestCloseFocusedPane: (() -> Void)? = nil
    var onSurfaceClosed: ((_ paneID: UUID, _ tabID: UUID, _ processAlive: Bool) -> Void)? = nil

    private var isOverlayActive: Bool {
        appState.isQuickSwitcherOpen
            || appState.isUnstagedPopoverOpen
            || appState.isTerminalSearchOpen
            || appState.isShortcutCardOpen
            || appState.isWorktreesOverlayPresented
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
                    .opacity(isHiddenByZoom ? 0 : 1)
                    .allowsHitTesting(!isHiddenByZoom)
                    .zIndex(isZoomedPane ? 1 : 0)
                    .transaction { $0.animation = nil }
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
            }
            .coordinateSpace(name: "splitContainer")
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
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
