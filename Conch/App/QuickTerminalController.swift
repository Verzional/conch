import AppKit
import Foundation
import Observation
import QuartzCore
import SwiftUI

// MARK: - Pure Panel Geometry

/// Pure screen-frame geometry for Conch's flush full-width Drop-Down Quick Terminal drawer.
nonisolated enum QuickTerminalLayout {
    static let minimumHeight: CGFloat = 220
    static let cornerRadius: CGFloat = 12
    static let resizeHandleThickness: CGFloat = 5
    static let resizeHandleHorizontalInset: CGFloat = 12

    /// Computes the visible on-screen frame spanning the full width of `visibleFrame`,
    /// flush to the top edge (directly beneath the menu bar) or bottom edge.
    static func panelFrame(
        for visibleFrame: CGRect,
        position: QuickTerminalPosition,
        sizeFraction: Double
    ) -> CGRect {
        let clampedFraction = ConchConfig.clampedQuickTerminalSize(sizeFraction)
        let desiredHeight = (visibleFrame.height * clampedFraction).rounded()
        let clampedHeight = min(visibleFrame.height, max(minimumHeight, desiredHeight))
        let y: CGFloat =
            switch position {
            case .top:
                visibleFrame.maxY - clampedHeight
            case .bottom:
                visibleFrame.minY
            }
        return CGRect(
            x: visibleFrame.minX,
            y: y,
            width: visibleFrame.width,
            height: clampedHeight
        )
    }

    /// Computes the clamped height fraction (`0.25...0.75`, respecting `minimumHeight`)
    /// from a pointer's AppKit screen Y coordinate during an exposed-edge drag resize.
    static func sizeFraction(
        forDragY screenY: CGFloat,
        in visibleFrame: CGRect,
        position: QuickTerminalPosition
    ) -> Double {
        guard visibleFrame.height > 0 else {
            return ConchConfig.fallbackQuickTerminalSize
        }
        let rawHeight: CGFloat =
            switch position {
            case .top:
                visibleFrame.maxY - screenY
            case .bottom:
                screenY - visibleFrame.minY
            }
        let minAllowedHeight = min(visibleFrame.height, minimumHeight)
        let clampedHeight = min(visibleFrame.height, max(minAllowedHeight, rawHeight))
        let fraction = Double(clampedHeight / visibleFrame.height)
        let clampedFraction = ConchConfig.clampedQuickTerminalSize(fraction)
        let minFractionForMinHeight = min(
            ConchConfig.quickTerminalSizeRange.upperBound,
            Double(minAllowedHeight / visibleFrame.height)
        )
        return ConchConfig.clampedQuickTerminalSize(max(clampedFraction, minFractionForMinHeight))
    }

    /// Computes the off-screen start/end frame for smooth vertical slide transitions.
    static func hiddenFrame(
        from shownFrame: CGRect,
        position: QuickTerminalPosition
    ) -> CGRect {
        switch position {
        case .top:
            CGRect(
                x: shownFrame.minX,
                y: shownFrame.maxY,
                width: shownFrame.width,
                height: shownFrame.height
            )
        case .bottom:
            CGRect(
                x: shownFrame.minX,
                y: shownFrame.minY - shownFrame.height,
                width: shownFrame.width,
                height: shownFrame.height
            )
        }
    }
}

// MARK: - Non-Activating Floating Panel

/// Borderless, non-activating floating panel that overlays any macOS Space or full-screen app
/// without triggering a Space switch (`LP-007` isolated via `WindowClassifier`).
final class QuickTerminalPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        identifier = NSUserInterfaceItemIdentifier(WindowClassifier.quickTerminalWindowIdentifier)
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = false
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isMovableByWindowBackground = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

// MARK: - Quick Terminal Controller

/// Owns the lazily instantiated scratch `AppState` and floating `QuickTerminalPanel`.
///
/// Cold launch incurs zero PTY cost if the user never opens Quick Terminal. Sessions are never
/// persisted to `conch.sqlite` (`persistsSession = false`).
@Observable
@MainActor
final class QuickTerminalController {
    private(set) var isVisible: Bool = false
    @ObservationIgnored private(set) var appState: AppState?
    @ObservationIgnored private(set) var panel: QuickTerminalPanel?

    @ObservationIgnored private weak var coordinator: AppWindowCoordinator?
    @ObservationIgnored private var animationGeneration: UInt64 = 0
    @ObservationIgnored private weak var activeScreen: NSScreen?
    @ObservationIgnored private var isResizingByDrag = false
    @ObservationIgnored private var pendingSessionReset = false
    @ObservationIgnored nonisolated(unsafe) private var resignKeyObserver: NSObjectProtocol?

    init(coordinator: AppWindowCoordinator? = nil) {
        self.coordinator = coordinator
    }

    func bind(coordinator: AppWindowCoordinator) {
        self.coordinator = coordinator
    }

    deinit {
        if let resignKeyObserver {
            NotificationCenter.default.removeObserver(resignKeyObserver)
        }
    }

    var activeProcessCount: Int {
        appState?.activeProcessCount ?? 0
    }

    var hasActiveProcess: Bool {
        appState?.hasActiveProcess ?? false
    }

    /// Lazily creates the dedicated scratch `AppState` (never persisted to SQLite).
    @discardableResult
    func ensureAppState() -> AppState? {
        if let appState {
            return appState
        }
        guard let coordinator else { return nil }
        let state = AppState(
            userDefaults: coordinator.userDefaults,
            configURL: coordinator.configURL,
            dockedModeFileURL: nil,
            databaseURL: coordinator.sessionStore.databaseURL,
            loadPersistedWorkspaces: false,
            startWatchingWorkspaces: false,
            persistsSession: false,
            sessionStore: coordinator.sessionStore,
            notificationCoordinator: coordinator.notificationCoordinator,
            initialConfig: coordinator.config,
            initialCustomThemes: coordinator.customThemes,
            initialSystemIsDarkMode: coordinator.isSystemDarkMode,
            initialWorkspaceURL: FileManager.default.homeDirectoryForCurrentUser,
            onConfigChange: { [weak coordinator] updated in
                coordinator?.updateConfig(updated)
            },
            onExternalConfigReloadWithDiagnostics: { [weak coordinator] loadResult in
                coordinator?.applyReloadedConfig(
                    loadResult.config,
                    warnings: loadResult.warnings,
                    customThemes: loadResult.customThemes
                )
            }
        )
        state.isSidebarVisible = false
        self.appState = state
        return state
    }

    func toggle() {
        if isVisible {
            hide()
        } else {
            show()
        }
    }

    func show() {
        if pendingSessionReset {
            resetSessionNow()
        }
        guard let coordinator, let state = ensureAppState() else { return }

        let mouseLocation = NSEvent.mouseLocation
        let screen =
            NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let screen else { return }
        activeScreen = screen

        let position = coordinator.config.quickTerminalPosition
        let shownFrame = QuickTerminalLayout.panelFrame(
            for: screen.visibleFrame,
            position: position,
            sizeFraction: coordinator.config.quickTerminalSize
        )

        let panel = ensurePanel(
            initialFrame: shownFrame,
            appState: state,
            coordinator: coordinator
        )
        syncLayerCornerMask(for: position)

        animationGeneration &+= 1
        isVisible = true

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotion {
            panel.setFrame(shownFrame, display: true)
            panel.alphaValue = 1
            panel.orderFrontRegardless()
            panel.makeKey()
            panel.invalidateShadow()
        } else {
            let startFrame = QuickTerminalLayout.hiddenFrame(from: shownFrame, position: position)
            panel.setFrame(startFrame, display: false)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            panel.makeKey()

            NSAnimationContext.runAnimationGroup(
                { context in
                    context.duration = 0.18
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    panel.animator().setFrame(shownFrame, display: true)
                    panel.animator().alphaValue = 1
                },
                completionHandler: { [weak panel] in
                    Task { @MainActor in
                        panel?.invalidateShadow()
                    }
                }
            )
        }
    }

    func hide() {
        guard isVisible, let panel, let coordinator else { return }

        animationGeneration &+= 1
        let generation = animationGeneration
        isVisible = false

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotion {
            panel.orderOut(nil)
            return
        }

        let endFrame = QuickTerminalLayout.hiddenFrame(
            from: panel.frame,
            position: coordinator.config.quickTerminalPosition
        )
        NSAnimationContext.runAnimationGroup(
            { context in
                context.duration = 0.16
                context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                panel.animator().setFrame(endFrame, display: true)
                panel.animator().alphaValue = 0
            },
            completionHandler: { [weak self, weak panel] in
                Task { @MainActor in
                    guard let self, self.animationGeneration == generation, !self.isVisible else {
                        return
                    }
                    panel?.orderOut(nil)
                }
            }
        )
    }

    /// Handles explicit `⌘W` inside Quick Terminal:
    /// split pane → active tab → guarded hide-and-reset of the sole scratch session.
    func requestCloseCommandW() {
        guard let coordinator,
            let state = appState,
            let workspace = state.activeWorkspace,
            let tab = workspace.activeTab
        else {
            hideAndResetSession()
            return
        }

        let action = WindowCloseShortcutPolicy.resolveCommandW(
            persistsSession: false,
            workspaceCount: state.workspaces.count,
            activeWorkspaceTabCount: workspace.tabs.count,
            activeTabPaneCount: tab.allPanes.count
        )
        switch action {
        case .closePane:
            coordinator.requestCloseFocusedPane(in: state)
        case .closeTab:
            coordinator.requestCloseActiveTab(in: state)
        case .closeWindow, .keepOpen:
            let activeCount = state.activeProcessCount
            if activeCount == 0 {
                hideAndResetSession()
                return
            }
            guard panel?.attachedSheet == nil else { return }
            coordinator.confirmCloseHandler(
                .window(activeProcessCount: activeCount),
                panel,
                { [weak self] in
                    self?.hideAndResetSession()
                },
                nil
            )
        }
    }

    /// Handles natural shell exit (`exit` / `Ctrl+D`) inside Quick Terminal:
    /// closes the exited pane/tab, or hides and discards the sole session so the next open
    /// boots a fresh Shell tab.
    func handleSurfaceClosed(paneID: UUID, tabID: UUID, processAlive: Bool) {
        _ = processAlive
        guard let state = appState,
            let workspace = state.activeWorkspace,
            let tab = workspace.tabs.first(where: { $0.id == tabID }),
            tab.rootNode.pane(id: paneID) != nil
        else {
            return
        }

        if tab.isSplit {
            state.focusPane(id: paneID, in: tab, workspace: workspace)
            state.closeFocusedPane()
            return
        }
        if workspace.tabs.count > 1 {
            state.closeTab(id: tabID, in: workspace)
            return
        }
        hideAndResetSession()
    }

    /// Hides the Quick Terminal drawer and tears down the scratch `AppState` and `NSPanel`
    /// so no idle PTY/FD lingers (`LP-004`) and the next `show()` boots a fresh Shell tab.
    func hideAndResetSession() {
        pendingSessionReset = true

        guard isVisible, let panel, let coordinator else {
            isVisible = false
            resetSessionNow()
            return
        }

        animationGeneration &+= 1
        let generation = animationGeneration
        isVisible = false

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotion {
            panel.orderOut(nil)
            resetSessionNow()
            return
        }

        let endFrame = QuickTerminalLayout.hiddenFrame(
            from: panel.frame,
            position: coordinator.config.quickTerminalPosition
        )
        NSAnimationContext.runAnimationGroup(
            { context in
                context.duration = 0.16
                context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                panel.animator().setFrame(endFrame, display: true)
                panel.animator().alphaValue = 0
            },
            completionHandler: { [weak self] in
                Task { @MainActor in
                    guard let self, self.animationGeneration == generation, !self.isVisible else {
                        return
                    }
                    self.resetSessionNow()
                }
            }
        )
    }

    @discardableResult
    func previewDragResize(screenY: CGFloat) -> Double? {
        guard isVisible,
            let panel,
            let coordinator,
            let screen = panel.screen ?? activeScreen ?? NSScreen.main
        else {
            return nil
        }
        isResizingByDrag = true
        let position = coordinator.config.quickTerminalPosition
        let fraction = QuickTerminalLayout.sizeFraction(
            forDragY: screenY,
            in: screen.visibleFrame,
            position: position
        )
        let targetFrame = QuickTerminalLayout.panelFrame(
            for: screen.visibleFrame,
            position: position,
            sizeFraction: fraction
        )
        if panel.frame != targetFrame {
            panel.setFrame(targetFrame, display: true)
            panel.layoutIfNeeded()
            panel.invalidateShadow()
        }
        return fraction
    }

    func commitDragResize(screenY: CGFloat) {
        let fraction = previewDragResize(screenY: screenY)
        isResizingByDrag = false
        panel?.layoutIfNeeded()
        guard let fraction, let coordinator else { return }
        let rounded = ConchConfig.clampedQuickTerminalSize(fraction)
        guard abs(coordinator.config.quickTerminalSize - rounded) > 0.001 else { return }
        var updated = coordinator.config
        updated.quickTerminalSize = rounded
        coordinator.updateConfig(updated)
    }

    private func resetSessionNow() {
        pendingSessionReset = false
        isResizingByDrag = false
        if let state = appState {
            for workspace in state.workspaces {
                for tab in workspace.tabs {
                    for pane in tab.allPanes {
                        pane.captureScrollbackForPersistence = nil
                        pane.captureScrollbackFilesForUndo = nil
                        pane.needsConfirmClose = nil
                        pane.releasePlatformView()
                    }
                }
            }
            state.stopWatchingWorkspaces()
        }
        appState = nil
        if let resignKeyObserver {
            NotificationCenter.default.removeObserver(resignKeyObserver)
            self.resignKeyObserver = nil
        }
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }

    func applyConfig(_ sanitized: ConchConfig, customThemes: [CustomTheme]) {
        appState?.applySharedConfig(sanitized, customThemes: customThemes)
        syncLayerCornerMask(for: sanitized.quickTerminalPosition)
        guard isVisible,
            let panel,
            let screen = panel.screen ?? activeScreen ?? NSScreen.main
        else {
            return
        }
        let targetFrame = QuickTerminalLayout.panelFrame(
            for: screen.visibleFrame,
            position: sanitized.quickTerminalPosition,
            sizeFraction: sanitized.quickTerminalSize
        )
        if panel.frame != targetFrame {
            panel.setFrame(targetFrame, display: true)
            panel.invalidateShadow()
        }
    }

    func applySystemAppearance(isDark: Bool) {
        appState?.applySystemAppearance(isDark: isDark)
    }

    func handleApplicationWillTerminate() {
        isVisible = false
        panel?.orderOut(nil)
        if let resignKeyObserver {
            NotificationCenter.default.removeObserver(resignKeyObserver)
            self.resignKeyObserver = nil
        }
        appState?.stopWatchingWorkspaces()
    }

    private func ensurePanel(
        initialFrame: CGRect,
        appState: AppState,
        coordinator: AppWindowCoordinator
    ) -> QuickTerminalPanel {
        if let panel {
            return panel
        }
        let panel = QuickTerminalPanel(contentRect: initialFrame)
        let hostingView = NSHostingView(
            rootView: QuickTerminalHostView(
                controller: self,
                appState: appState,
                coordinator: coordinator
            )
        )
        hostingView.autoresizingMask = [.width, .height]
        hostingView.wantsLayer = true
        panel.contentView = hostingView
        self.panel = panel
        syncLayerCornerMask(for: coordinator.config.quickTerminalPosition)

        resignKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handlePanelDidResignKey()
            }
        }
        return panel
    }

    private func syncLayerCornerMask(for position: QuickTerminalPosition) {
        guard let hostingView = panel?.contentView, let layer = hostingView.layer else { return }
        let bottomCorners: CACornerMask =
            hostingView.isFlipped
            ? [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            : [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        let topCorners: CACornerMask =
            hostingView.isFlipped
            ? [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            : [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        layer.cornerRadius = QuickTerminalLayout.cornerRadius
        layer.cornerCurve = .continuous
        layer.masksToBounds = true
        layer.maskedCorners = (position == .top) ? bottomCorners : topCorners
    }

    private func handlePanelDidResignKey() {
        guard !isResizingByDrag,
            let coordinator,
            coordinator.config.quickTerminalAutoHide,
            isVisible,
            let panel,
            panel.attachedSheet == nil
        else {
            return
        }
        let hasKeyChildWindow =
            panel.childWindows?.contains(where: { $0.isVisible && $0.isKeyWindow }) ?? false
        guard !hasKeyChildWindow else { return }
        hide()
    }
}

// MARK: - Quick Terminal Host View

@MainActor
private struct QuickTerminalHostView: View {
    let controller: QuickTerminalController
    let appState: AppState
    let coordinator: AppWindowCoordinator

    private var palette: ConchPalette {
        ConchTheme.palette(for: appState.effectiveTheme)
    }

    private var activeWorkspace: Workspace? {
        appState.activeWorkspace
    }

    private var showsCompactTabStrip: Bool {
        (activeWorkspace?.tabs.count ?? 0) > 1
    }

    var body: some View {
        let position = appState.config.quickTerminalPosition
        let radius = QuickTerminalLayout.cornerRadius
        let drawerShape = UnevenRoundedRectangle(
            topLeadingRadius: position == .bottom ? radius : 0,
            bottomLeadingRadius: position == .top ? radius : 0,
            bottomTrailingRadius: position == .top ? radius : 0,
            topTrailingRadius: position == .bottom ? radius : 0,
            style: .continuous
        )
        let flushEdges: Edge.Set =
            position == .top ? [.top, .leading, .trailing] : [.bottom, .leading, .trailing]
        let clampedOpacity = ConchConfig.clampedBackgroundOpacity(appState.config.backgroundOpacity)

        ZStack {
            VStack(spacing: 0) {
                if showsCompactTabStrip, let workspace = activeWorkspace {
                    QuickTerminalCompactTabStrip(
                        workspace: workspace,
                        onSelectTab: { tabID in
                            workspace.activeTabID = tabID
                        },
                        onCloseTab: { tabID in
                            coordinator.requestCloseTab(
                                id: tabID,
                                in: workspace,
                                appState: appState
                            )
                        },
                        onNewTab: {
                            appState.newTabInActiveWorkspace()
                        }
                    )
                    palette.hairline.frame(height: 1)
                }

                TerminalHostView(
                    appState: appState,
                    notificationCoordinator: coordinator.notificationCoordinator,
                    isHostVisible: controller.isVisible,
                    onRequestCloseFocusedPane: { [weak coordinator] in
                        coordinator?.requestCloseFocusedPane(in: appState)
                    },
                    onSurfaceClosed: { [weak controller] paneID, tabID, processAlive in
                        controller?.handleSurfaceClosed(
                            paneID: paneID,
                            tabID: tabID,
                            processAlive: processAlive
                        )
                    }
                )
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
        .background(palette.canvas.opacity(clampedOpacity))
        .background(
            WindowBackgroundSync(
                backgroundColor: TerminalConfigAdapter.backgroundNSColor(
                    for: appState.config,
                    theme: appState.effectiveTheme
                ),
                appearanceName: palette.nsAppearanceName,
                backgroundOpacity: appState.config.backgroundOpacity,
                backgroundBlur: appState.config.backgroundBlur,
                cornerRadius: QuickTerminalLayout.cornerRadius
            )
        )
        .overlay(
            drawerShape
                .strokeBorder(palette.hairlineElevated, lineWidth: 1)
                .padding(flushEdges, -1)
                .allowsHitTesting(false)
        )
        .overlay(alignment: position == .top ? .bottom : .top) {
            QuickTerminalResizeHandle(
                onDragChanged: { screenY in
                    controller.previewDragResize(screenY: screenY)
                },
                onDragEnded: { screenY in
                    controller.commitDragResize(screenY: screenY)
                }
            )
        }
        .clipShape(drawerShape)
        .environment(\.conchPalette, palette)
        .preferredColorScheme(palette.colorScheme)
    }
}

@MainActor
private struct QuickTerminalCompactTabStrip: View {
    let workspace: Workspace
    let onSelectTab: (UUID) -> Void
    let onCloseTab: (UUID) -> Void
    let onNewTab: () -> Void

    @State private var hoveredTabID: UUID?
    @Environment(\.conchPalette) private var palette

    var body: some View {
        HStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(workspace.tabs) { tab in
                        let isActive = tab.id == workspace.activeTab?.id
                        let isHovered = hoveredTabID == tab.id

                        HStack(spacing: 6) {
                            Text(tab.name)
                                .font(.system(size: 11.5, weight: isActive ? .medium : .regular))
                                .foregroundStyle(
                                    isActive ? palette.textPrimary : palette.textSecondary
                                )
                                .lineLimit(1)

                            if isActive || isHovered {
                                Button {
                                    onCloseTab(tab.id)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 8.5, weight: .semibold))
                                        .foregroundStyle(palette.textMuted)
                                        .frame(width: 14, height: 14)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Close \(tab.name)")
                            }
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 20)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(
                                    isActive
                                        ? palette.activeRow
                                        : (isHovered ? palette.hoverRow : .clear)
                                )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .strokeBorder(
                                    isActive ? palette.hairlineElevated : .clear,
                                    lineWidth: 1
                                )
                        )
                        .contentShape(Rectangle())
                        .onTapGesture {
                            onSelectTab(tab.id)
                        }
                        .onHover { hovering in
                            if hovering {
                                hoveredTabID = tab.id
                            } else if hoveredTabID == tab.id {
                                hoveredTabID = nil
                            }
                        }
                    }
                }
            }

            Spacer(minLength: 4)

            IconButton(symbol: "plus", help: "New Tab (⌘T)", action: onNewTab)
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(palette.sidebar)
    }
}

/// Invisible exposed-edge drag-to-resize hit strip with balanced `NSCursor.resizeUpDown` push/pop.
@MainActor
private struct QuickTerminalResizeHandle: View {
    let onDragChanged: (CGFloat) -> Void
    let onDragEnded: (CGFloat) -> Void

    @State private var isHovered = false
    @State private var isDragging = false
    @State private var hasPushedCursor = false

    var body: some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: QuickTerminalLayout.resizeHandleThickness)
            .padding(.horizontal, QuickTerminalLayout.resizeHandleHorizontalInset)
            .contentShape(Rectangle())
            .onHover { hovering in
                isHovered = hovering
                updateCursorState()
            }
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { _ in
                        if !isDragging {
                            isDragging = true
                            updateCursorState()
                        }
                        onDragChanged(NSEvent.mouseLocation.y)
                    }
                    .onEnded { _ in
                        isDragging = false
                        updateCursorState()
                        onDragEnded(NSEvent.mouseLocation.y)
                    }
            )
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
        NSCursor.resizeUpDown.push()
        hasPushedCursor = true
    }

    private func popCursorIfNeeded() {
        guard hasPushedCursor else { return }
        NSCursor.pop()
        hasPushedCursor = false
    }
}
