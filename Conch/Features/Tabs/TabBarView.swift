import AppKit
import SwiftUI

/// Pure uniform-width horizontal tab reorder layout calculator.
///
/// Computes clamped drag translation, target insertion index, sibling shift offsets,
/// and exact residual post-commit offset from uniform `tabWidth` + `spacing` so no
/// frame-measurement feedback loops or mid-drag array mutations ever happen.
nonisolated enum TabReorderLayout {
    struct Result: Equatable, Sendable {
        let clampedDeltaX: CGFloat
        let targetIndex: Int
        let siblingOffsets: [CGFloat]
        let residualOffsetAfterCommit: CGFloat
    }

    static func compute(
        tabCount: Int,
        startIndex: Int,
        tabWidth: CGFloat,
        spacing: CGFloat,
        rawDeltaX: CGFloat
    ) -> Result {
        guard tabCount > 0, startIndex >= 0, startIndex < tabCount else {
            return Result(
                clampedDeltaX: 0,
                targetIndex: max(0, min(startIndex, max(0, tabCount - 1))),
                siblingOffsets: Array(repeating: 0, count: max(0, tabCount)),
                residualOffsetAfterCommit: 0
            )
        }

        let stride = tabWidth + spacing
        guard stride > 0 else {
            return Result(
                clampedDeltaX: 0,
                targetIndex: startIndex,
                siblingOffsets: Array(repeating: 0, count: tabCount),
                residualOffsetAfterCommit: 0
            )
        }

        let minDelta = -CGFloat(startIndex) * stride
        let maxDelta = CGFloat(max(0, tabCount - 1 - startIndex)) * stride
        let clampedDeltaX = min(max(rawDeltaX, minDelta), maxDelta)
        let rawTarget = startIndex + Int((clampedDeltaX / stride).rounded())
        let targetIndex = min(max(rawTarget, 0), tabCount - 1)

        var siblingOffsets = Array(repeating: CGFloat(0), count: tabCount)
        if targetIndex > startIndex {
            for index in (startIndex + 1)...targetIndex {
                siblingOffsets[index] = -stride
            }
        } else if targetIndex < startIndex {
            for index in targetIndex..<startIndex {
                siblingOffsets[index] = stride
            }
        }

        let residualOffsetAfterCommit =
            clampedDeltaX - CGFloat(targetIndex - startIndex) * stride

        return Result(
            clampedDeltaX: clampedDeltaX,
            targetIndex: targetIndex,
            siblingOffsets: siblingOffsets,
            residualOffsetAfterCommit: residualOffsetAfterCommit
        )
    }
}

@MainActor
struct TabBarView: View {
    let appState: AppState
    let isFullScreen: Bool
    var onRequestCloseTab: ((UUID, Workspace) -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.conchPalette) private var palette

    private var leadingPadding: CGFloat {
        if appState.isSidebarVisible { return 8 }
        return isFullScreen
            ? ConchTheme.collapsedTabFullScreenLeadingPadding
            : ConchTheme.collapsedTabLeadingPadding
    }

    var body: some View {
        HStack(spacing: 0) {
            Color.clear
                .frame(width: leadingPadding, height: 1)
                .allowsHitTesting(false)
                .animation(reduceMotion ? nil : ConchTheme.sidebarAnimation, value: isFullScreen)

            HStack(spacing: 8) {
                if let workspace = appState.activeWorkspace {
                    GeometryReader { proxy in
                        TabStrip(
                            workspace: workspace,
                            availableWidth: proxy.size.width,
                            onAddTab: { appState.addTab(to: workspace) },
                            onSelectTab: { tabID in appState.selectTab(id: tabID, in: workspace) },
                            onCloseTab: { tabID in
                                if let onRequestCloseTab {
                                    onRequestCloseTab(tabID, workspace)
                                } else {
                                    appState.closeTab(id: tabID, in: workspace)
                                }
                            },
                            onMoveTab: { sourceIndex, destinationIndex in
                                appState.moveTab(
                                    from: sourceIndex,
                                    to: destinationIndex,
                                    in: workspace
                                )
                            },
                            onRenameTab: { tabID, newName in
                                appState.renameTab(id: tabID, to: newName, in: workspace)
                            }
                        )
                        .id(workspace.id)
                        .frame(
                            width: proxy.size.width, height: proxy.size.height, alignment: .leading)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if workspace.unstagedFileCount > 0 {
                        DiffCountPill(
                            count: workspace.unstagedFileCount,
                            isActive: appState.isUnstagedPopoverOpen
                        ) {
                            appState.toggleUnstagedPopover()
                        }
                    }
                } else {
                    TitlebarDragRegion()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .padding(.trailing, 10)
        }
        .frame(height: ConchTheme.headerHeight)
        .background(palette.canvas)
    }
}

@MainActor
private struct TabStrip: View {
    let workspace: Workspace
    let availableWidth: CGFloat
    let onAddTab: () -> Void
    let onSelectTab: (UUID) -> Void
    let onCloseTab: (UUID) -> Void
    let onMoveTab: (Int, Int) -> Void
    let onRenameTab: (UUID, String) -> Void

    @Namespace private var activeTabNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var draggedTabID: UUID?
    @State private var dragStartIndex: Int?
    @State private var dragTranslationX: CGFloat = 0
    @State private var settlingTabID: UUID?
    @State private var settleOffsetX: CGFloat = 0
    @State private var editingTabID: UUID?
    @State private var hoveredTabIDs: Set<UUID> = []

    private var shouldAllowWindowMove: Bool {
        hoveredTabIDs.isEmpty && draggedTabID == nil
    }

    private var tabAnimation: Animation? {
        reduceMotion ? nil : ConchTheme.tabAnimation
    }

    private func reorderResult(for tabWidth: CGFloat) -> TabReorderLayout.Result? {
        guard draggedTabID != nil, let startIndex = dragStartIndex else {
            return nil
        }
        return TabReorderLayout.compute(
            tabCount: workspace.tabs.count,
            startIndex: startIndex,
            tabWidth: tabWidth,
            spacing: TabBarLayout.tabSpacing,
            rawDeltaX: dragTranslationX
        )
    }

    var body: some View {
        let layout = TabBarLayout.compute(
            availableWidth: availableWidth, tabCount: workspace.tabs.count)
        let tabIDs = workspace.tabs.map(\.id)
        let tabIDSet = Set(tabIDs)
        let activeTabID = workspace.activeTab?.id
        let stripWidth = nonOverflowingWidth(layout: layout, tabCount: workspace.tabs.count)
        let currentReorderResult = reorderResult(for: layout.tabMaxWidth)

        HStack(spacing: 0) {
            HStack(spacing: TabBarLayout.tabSpacing) {
                ScrollViewReader { reader in
                    ScrollView(.horizontal) {
                        HStack(spacing: TabBarLayout.tabSpacing) {
                            tabPills(
                                layout: layout,
                                activeTabID: activeTabID,
                                reorderResult: currentReorderResult
                            )
                        }
                        .padding(.trailing, layout.isOverflowing ? 18 : 0)
                    }
                    .scrollIndicators(.never)
                    .scrollDisabled(!layout.isOverflowing)
                    .frame(width: layout.isOverflowing ? nil : stripWidth)
                    .frame(maxWidth: layout.isOverflowing ? .infinity : nil)
                    .mask(scrollFadeMask(isOverflowing: layout.isOverflowing))
                    .onChange(of: activeTabID) { _, id in
                        guard layout.isOverflowing, let id else { return }
                        withAnimation(tabAnimation) {
                            reader.scrollTo(id)
                        }
                    }
                }

                IconButton(symbol: "plus", help: "New Tab (⌘T)", action: onAddTab)
            }
            .frame(
                width: layout.isOverflowing
                    ? nil : (stripWidth + TabBarLayout.addButtonReservedWidth),
                alignment: .leading
            )
            .frame(
                maxWidth: layout.isOverflowing ? .infinity : nil,
                alignment: .leading
            )
            .layoutPriority(1)
            .animation(tabAnimation, value: tabIDSet)
            .animation(
                (draggedTabID != nil || settlingTabID != nil) ? nil : tabAnimation,
                value: activeTabID
            )

            if !layout.isOverflowing {
                TitlebarDragRegion()
                    .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background {
            WindowMovabilityBridge(isMovable: shouldAllowWindowMove)
                .frame(width: 0, height: 0)
        }
        .onChange(of: tabIDSet) { _, validIDs in
            let filtered = hoveredTabIDs.intersection(validIDs)
            if filtered != hoveredTabIDs {
                hoveredTabIDs = filtered
            }
            if draggedTabID != nil || settlingTabID != nil {
                resetDragStateImmediately()
            }
        }
        .onDisappear {
            hoveredTabIDs.removeAll()
            resetDragStateImmediately()
        }
    }

    private func nonOverflowingWidth(layout: TabBarLayout, tabCount: Int) -> CGFloat {
        guard tabCount > 0 else { return 0 }
        let tabsWidth = CGFloat(tabCount) * layout.tabMaxWidth
        let spacingWidth = CGFloat(max(0, tabCount - 1)) * TabBarLayout.tabSpacing
        return tabsWidth + spacingWidth
    }

    private func tabPills(
        layout: TabBarLayout,
        activeTabID: UUID?,
        reorderResult: TabReorderLayout.Result?
    ) -> some View {
        let isAnyDragging = draggedTabID != nil
        let suppressMatchedGeometry = draggedTabID != nil || settlingTabID != nil

        return ForEach(Array(workspace.tabs.enumerated()), id: \.element.id) { index, tab in
            let isEditing = editingTabID == tab.id
            let isDraggedPill = draggedTabID == tab.id
            let isSettlingPill = settlingTabID == tab.id
            let pillOffsetX: CGFloat = {
                if let reorderResult {
                    if isDraggedPill {
                        return reorderResult.clampedDeltaX
                    }
                    return reorderResult.siblingOffsets.indices.contains(index)
                        ? reorderResult.siblingOffsets[index] : 0
                }
                return isSettlingPill ? settleOffsetX : 0
            }()

            TabPillView(
                tab: tab,
                index: index,
                isActive: tab.id == activeTabID,
                canClose: workspace.tabs.count > 1,
                canReorder: workspace.tabs.count > 1,
                showShortcutHint: layout.showShortcutHints,
                maxWidth: layout.tabMaxWidth,
                activeTabNamespace: activeTabNamespace,
                isEditing: isEditing,
                isDragging: isDraggedPill,
                suppressMatchedGeometry: suppressMatchedGeometry,
                onSelect: {
                    if settlingTabID != nil {
                        settlingTabID = nil
                        settleOffsetX = 0
                    }
                    onSelectTab(tab.id)
                },
                onClose: {
                    if editingTabID == tab.id {
                        editingTabID = nil
                    }
                    onCloseTab(tab.id)
                },
                onBeginRename: { editingTabID = tab.id },
                onCommitRename: { newName in
                    onRenameTab(tab.id, newName)
                    if editingTabID == tab.id {
                        editingTabID = nil
                    }
                },
                onCancelRename: {
                    if editingTabID == tab.id {
                        editingTabID = nil
                    }
                },
                onDragStart: {
                    beginTabDrag(for: tab)
                },
                onDragChanged: { deltaX in
                    updateTabDrag(for: tab, deltaX: deltaX)
                },
                onDragEnded: {
                    endTabDrag(for: tab, tabWidth: layout.tabMaxWidth)
                },
                onDragCancelled: {
                    cancelTabDrag(for: tab)
                },
                onTabHoverChange: { hovering in
                    if hovering {
                        if !hoveredTabIDs.contains(tab.id) {
                            hoveredTabIDs.insert(tab.id)
                        }
                    } else if hoveredTabIDs.contains(tab.id) {
                        hoveredTabIDs.remove(tab.id)
                    }
                }
            )
            .id(tab.id)
            .offset(x: pillOffsetX)
            .transaction { transaction in
                if isDraggedPill {
                    transaction.animation = nil
                }
            }
            .animation(
                isDraggedPill
                    ? nil
                    : (isAnyDragging ? tabAnimation : nil),
                value: pillOffsetX
            )
            .zIndex(isDraggedPill ? 100 : (isSettlingPill ? 50 : 0))
            .transition(
                .asymmetric(
                    insertion: .opacity.combined(with: .scale(scale: 0.9, anchor: .leading)),
                    removal: .opacity.combined(with: .scale(scale: 0.9, anchor: .leading))
                )
            )
        }
    }

    private func beginTabDrag(for tab: TerminalTab) {
        guard editingTabID == nil,
            let startIndex = workspace.tabs.firstIndex(where: { $0.id == tab.id })
        else {
            return
        }
        settlingTabID = nil
        settleOffsetX = 0
        dragStartIndex = startIndex
        dragTranslationX = 0
        draggedTabID = tab.id
    }

    private func updateTabDrag(for tab: TerminalTab, deltaX: CGFloat) {
        guard draggedTabID == tab.id else { return }
        dragTranslationX = deltaX
    }

    private func endTabDrag(for tab: TerminalTab, tabWidth: CGFloat) {
        guard draggedTabID == tab.id,
            let startIndex = dragStartIndex,
            let result = reorderResult(for: tabWidth)
        else {
            resetDragStateImmediately()
            return
        }

        let targetIndex = result.targetIndex
        let residual = result.residualOffsetAfterCommit
        let shouldSettle = !reduceMotion && abs(residual) > 0.5

        var transaction = Transaction()
        transaction.animation = nil
        withTransaction(transaction) {
            if startIndex != targetIndex {
                onMoveTab(startIndex, targetIndex)
            }
            draggedTabID = nil
            dragStartIndex = nil
            dragTranslationX = 0
            if shouldSettle {
                settlingTabID = tab.id
                settleOffsetX = residual
            } else {
                settlingTabID = nil
                settleOffsetX = 0
            }
        }

        if shouldSettle {
            let settledID = tab.id
            DispatchQueue.main.async {
                guard settlingTabID == settledID else { return }
                withAnimation(tabAnimation) {
                    settleOffsetX = 0
                } completion: {
                    if settlingTabID == settledID {
                        settlingTabID = nil
                    }
                }
            }
        }
    }

    private func cancelTabDrag(for tab: TerminalTab) {
        guard draggedTabID == tab.id else { return }
        resetDragStateImmediately()
    }

    private func resetDragStateImmediately() {
        var transaction = Transaction()
        transaction.animation = nil
        withTransaction(transaction) {
            draggedTabID = nil
            dragStartIndex = nil
            dragTranslationX = 0
            settlingTabID = nil
            settleOffsetX = 0
        }
    }

    private func scrollFadeMask(isOverflowing: Bool) -> some View {
        HStack(spacing: 0) {
            Rectangle().fill(.black)
            LinearGradient(
                colors: [.black, isOverflowing ? .clear : .black],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: 20)
        }
    }
}

@MainActor
private struct TabPillView: View {
    let tab: TerminalTab
    let index: Int
    let isActive: Bool
    let canClose: Bool
    let canReorder: Bool
    let showShortcutHint: Bool
    let maxWidth: CGFloat
    let activeTabNamespace: Namespace.ID
    let isEditing: Bool
    let isDragging: Bool
    let suppressMatchedGeometry: Bool
    let onSelect: () -> Void
    let onClose: () -> Void
    let onBeginRename: () -> Void
    let onCommitRename: (String) -> Void
    let onCancelRename: () -> Void
    let onDragStart: () -> Void
    let onDragChanged: (CGFloat) -> Void
    let onDragEnded: () -> Void
    let onDragCancelled: () -> Void
    let onTabHoverChange: (Bool) -> Void

    @State private var isPillHovered = false
    @State private var isCloseButtonHovered = false
    @State private var renameDraft = ""
    @FocusState private var isRenameFieldFocused: Bool
    @Environment(\.conchPalette) private var palette

    private var isHovered: Bool {
        isPillHovered || isCloseButtonHovered
    }

    private var iconColor: Color {
        if tab.hasError { return palette.errorRose }
        return isActive ? palette.textPrimary : palette.textSecondary
    }

    private var showsClose: Bool {
        !isEditing && canClose && isHovered
    }

    private var showsHint: Bool {
        !isEditing && !showsClose && showShortcutHint && index < 9
    }

    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: tab.resolvedSymbolName)
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(iconColor)
                    .frame(width: 14, alignment: .center)

                if isEditing {
                    TextField("", text: $renameDraft)
                        .textFieldStyle(.plain)
                        .font(
                            .system(
                                size: 11.5, weight: isActive ? .medium : .regular,
                                design: .monospaced)
                        )
                        .foregroundStyle(palette.textPrimary)
                        .focused($isRenameFieldFocused)
                        .onSubmit(commitRename)
                        .onExitCommand(perform: cancelRename)
                        .onChange(of: isRenameFieldFocused) { wasFocused, nowFocused in
                            if wasFocused && !nowFocused && isEditing {
                                commitRename()
                            }
                        }
                } else {
                    Text(tab.name)
                        .font(
                            .system(
                                size: 11.5, weight: isActive ? .medium : .regular,
                                design: .monospaced)
                        )
                        .foregroundStyle(
                            isActive ? palette.textPrimary : palette.textSecondary
                        )
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }

            if !isEditing {
                Spacer(minLength: 6)

                if showsClose {
                    closeButton
                } else if showsHint {
                    shortcutHint
                }
            }
        }
        .padding(.leading, 9)
        .padding(.trailing, 8)
        .frame(width: maxWidth, height: 24, alignment: .leading)
        .background {
            ZStack {
                if isDragging {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(palette.canvas)
                }
                if !isActive && (isHovered || isDragging) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isDragging ? palette.activeRow : palette.hoverRow)
                }
                if isActive {
                    let activePill = RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(palette.activeRow)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(palette.hairlineElevated, lineWidth: 1)
                        )
                    if suppressMatchedGeometry {
                        activePill
                    } else {
                        activePill
                            .matchedGeometryEffect(id: "activeTabPill", in: activeTabNamespace)
                    }
                }
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(
                    isDragging || isEditing ? palette.hairlineElevated : .clear,
                    lineWidth: 1
                )
        )
        .shadow(
            color: isDragging ? Color.black.opacity(palette.dragShadowOpacity) : .clear,
            radius: isDragging ? 6 : 0,
            y: isDragging ? 2 : 0
        )
        .contentShape(Rectangle())
        .overlay {
            TabPillInteractionView(
                isRenaming: isEditing,
                showsClose: showsClose,
                canClose: canClose,
                canReorder: canReorder,
                onSelect: onSelect,
                onDoubleClick: onBeginRename,
                onClose: onClose,
                onHoverChange: { hovering in
                    if isPillHovered != hovering {
                        isPillHovered = hovering
                    }
                },
                onDragStart: onDragStart,
                onDragChanged: onDragChanged,
                onDragEnded: onDragEnded,
                onDragCancelled: onDragCancelled
            )
        }
        .onChange(of: isEditing) { _, nowEditing in
            if nowEditing {
                renameDraft = tab.name
                Task { @MainActor in
                    isRenameFieldFocused = true
                }
            } else {
                isRenameFieldFocused = false
            }
        }
        .onChange(of: isHovered) { _, hovering in
            onTabHoverChange(hovering)
        }
        .onDisappear {
            onTabHoverChange(false)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private func commitRename() {
        let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            onCancelRename()
        } else {
            onCommitRename(trimmed)
        }
    }

    private func cancelRename() {
        renameDraft = tab.name
        onCancelRename()
    }

    private var shortcutHint: some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Image(systemName: "command")
                .font(.system(size: 10.5, weight: .medium))
            Text("\(index + 1)")
                .font(.system(size: 11, weight: .regular, design: .monospaced))
        }
        .foregroundStyle(palette.textMuted)
        .fixedSize()
        .frame(minWidth: 22, alignment: .trailing)
    }

    private var closeButton: some View {
        CloseGlyphButton(action: onClose, onHoverChange: { isCloseButtonHovered = $0 })
            .frame(minWidth: 22, alignment: .trailing)
    }
}

@MainActor
private struct TabPillInteractionView: NSViewRepresentable {
    let isRenaming: Bool
    let showsClose: Bool
    let canClose: Bool
    let canReorder: Bool
    let onSelect: () -> Void
    let onDoubleClick: () -> Void
    let onClose: () -> Void
    let onHoverChange: (Bool) -> Void
    let onDragStart: () -> Void
    let onDragChanged: (CGFloat) -> Void
    let onDragEnded: () -> Void
    let onDragCancelled: () -> Void

    func makeNSView(context: Context) -> InteractionNSView {
        let view = InteractionNSView()
        sync(view)
        return view
    }

    func updateNSView(_ nsView: InteractionNSView, context: Context) {
        sync(nsView)
    }

    private func sync(_ view: InteractionNSView) {
        view.isRenaming = isRenaming
        view.showsClose = showsClose
        view.canClose = canClose
        view.canReorder = canReorder
        view.onSelect = onSelect
        view.onDoubleClick = onDoubleClick
        view.onClose = onClose
        view.onHoverChange = onHoverChange
        view.onDragStart = onDragStart
        view.onDragChanged = onDragChanged
        view.onDragEnded = onDragEnded
        view.onDragCancelled = onDragCancelled
    }

    @MainActor
    final class InteractionNSView: NSView {
        var isRenaming = false
        var showsClose = false
        var canClose = false
        var canReorder = false
        var onSelect: () -> Void = {}
        var onDoubleClick: () -> Void = {}
        var onClose: () -> Void = {}
        var onHoverChange: (Bool) -> Void = { _ in }
        var onDragStart: () -> Void = {}
        var onDragChanged: (CGFloat) -> Void = { _ in }
        var onDragEnded: () -> Void = {}
        var onDragCancelled: () -> Void = {}

        private var trackingArea: NSTrackingArea?
        private var dragStartScreenX: CGFloat?
        private var isDragging = false
        private var hasPushedDragCursor = false
        private var lastReportedHover = false
        private var hasScheduledHoverSync = false
        private nonisolated(unsafe) var mouseUpMonitor: Any?
        private nonisolated(unsafe) var resignObservers: [NSObjectProtocol] = []

        deinit {
            if let monitor = mouseUpMonitor {
                NSEvent.removeMonitor(monitor)
            }
            for observer in resignObservers {
                NotificationCenter.default.removeObserver(observer)
            }
        }

        override var mouseDownCanMoveWindow: Bool { false }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
            true
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard !isRenaming else { return nil }
            let localPoint = convert(point, from: superview)
            guard bounds.contains(localPoint) else { return nil }
            if showsClose && localPoint.x >= bounds.width - 28 {
                return nil
            }
            return self
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let trackingArea {
                removeTrackingArea(trackingArea)
            }
            let area = NSTrackingArea(
                rect: .zero,
                options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            trackingArea = area
            scheduleSyncHoverStateWithCurrentMouseLocation()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            scheduleSyncHoverStateWithCurrentMouseLocation()
        }

        override func mouseEntered(with event: NSEvent) {
            reportHover(true)
        }

        override func mouseExited(with event: NSEvent) {
            reportHover(false)
        }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                cancelDragIfNeeded()
                onDoubleClick()
                return
            }
            if event.clickCount == 1 {
                dragStartScreenX = NSEvent.mouseLocation.x
                isDragging = false
                installDragLifecycleMonitors()
                onSelect()
            }
        }

        override func mouseDragged(with event: NSEvent) {
            guard canReorder, let startX = dragStartScreenX else { return }
            let deltaX = NSEvent.mouseLocation.x - startX
            if !isDragging && abs(deltaX) >= 4 {
                isDragging = true
                pushDragCursorIfNeeded()
                onDragStart()
            }
            if isDragging {
                onDragChanged(deltaX)
            }
        }

        override func mouseUp(with event: NSEvent) {
            endDragIfNeeded()
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil {
                if lastReportedHover {
                    lastReportedHover = false
                    let callback = onHoverChange
                    DispatchQueue.main.async {
                        callback(false)
                    }
                }
                cancelDragIfNeeded()
            }
            super.viewWillMove(toWindow: newWindow)
        }

        private func scheduleSyncHoverStateWithCurrentMouseLocation() {
            guard !hasScheduledHoverSync else { return }
            hasScheduledHoverSync = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.hasScheduledHoverSync = false
                guard let window = self.window else {
                    self.reportHover(false)
                    return
                }
                let localPoint = self.convert(window.mouseLocationOutsideOfEventStream, from: nil)
                self.reportHover(self.bounds.contains(localPoint))
            }
        }

        private func reportHover(_ hovering: Bool) {
            guard hovering != lastReportedHover else { return }
            lastReportedHover = hovering
            onHoverChange(hovering)
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            let menu = NSMenu()
            menu.autoenablesItems = false

            let renameItem = NSMenuItem(
                title: "Rename Tab",
                action: #selector(handleRenameTab),
                keyEquivalent: ""
            )
            renameItem.target = self
            menu.addItem(renameItem)

            menu.addItem(.separator())

            let closeItem = NSMenuItem(
                title: "Close Tab",
                action: #selector(handleCloseTab),
                keyEquivalent: ""
            )
            closeItem.target = self
            closeItem.isEnabled = canClose
            menu.addItem(closeItem)

            return menu
        }

        @objc private func handleRenameTab() {
            onDoubleClick()
        }

        @objc private func handleCloseTab() {
            guard canClose else { return }
            onClose()
        }

        private func pushDragCursorIfNeeded() {
            guard !hasPushedDragCursor else { return }
            NSCursor.closedHand.push()
            hasPushedDragCursor = true
        }

        private func popDragCursorIfNeeded() {
            guard hasPushedDragCursor else { return }
            NSCursor.pop()
            hasPushedDragCursor = false
        }

        private func installDragLifecycleMonitors() {
            removeDragLifecycleMonitors()

            mouseUpMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) {
                [weak self] event in
                self?.endDragIfNeeded()
                return event
            }

            let center = NotificationCenter.default
            if let window {
                let resignKey = center.addObserver(
                    forName: NSWindow.didResignKeyNotification,
                    object: window,
                    queue: .main
                ) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.cancelDragIfNeeded()
                    }
                }
                resignObservers.append(resignKey)
            }

            let resignApp = center.addObserver(
                forName: NSApplication.didResignActiveNotification,
                object: NSApp,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.cancelDragIfNeeded()
                }
            }
            resignObservers.append(resignApp)
        }

        private func removeDragLifecycleMonitors() {
            if let monitor = mouseUpMonitor {
                NSEvent.removeMonitor(monitor)
                mouseUpMonitor = nil
            }
            if !resignObservers.isEmpty {
                for observer in resignObservers {
                    NotificationCenter.default.removeObserver(observer)
                }
                resignObservers.removeAll()
            }
        }

        private func endDragIfNeeded() {
            removeDragLifecycleMonitors()
            dragStartScreenX = nil
            popDragCursorIfNeeded()
            if isDragging {
                isDragging = false
                onDragEnded()
            }
        }

        private func cancelDragIfNeeded() {
            removeDragLifecycleMonitors()
            dragStartScreenX = nil
            popDragCursorIfNeeded()
            if isDragging {
                isDragging = false
                onDragCancelled()
            }
        }
    }
}

@MainActor
private struct WindowMovabilityBridge: NSViewRepresentable {
    let isMovable: Bool

    func makeNSView(context: Context) -> BridgeNSView {
        let view = BridgeNSView()
        view.desiredMovable = isMovable
        return view
    }

    func updateNSView(_ nsView: BridgeNSView, context: Context) {
        nsView.desiredMovable = isMovable
        nsView.applyMovability()
    }

    static func dismantleNSView(_ nsView: BridgeNSView, coordinator: ()) {
        nsView.restoreWindowMovability()
    }

    @MainActor
    final class BridgeNSView: NSView {
        var desiredMovable = true
        private var hasScheduledApply = false

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            applyMovability()
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil {
                restoreWindowMovability()
            }
            super.viewWillMove(toWindow: newWindow)
        }

        func applyMovability() {
            guard !hasScheduledApply else { return }
            hasScheduledApply = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.hasScheduledApply = false
                guard let window = self.window, window.isMovable != self.desiredMovable else {
                    return
                }
                window.isMovable = self.desiredMovable
            }
        }

        func restoreWindowMovability() {
            guard let window, !window.isMovable else { return }
            window.isMovable = true
        }
    }
}

@MainActor
private struct CloseGlyphButton: View {
    let action: () -> Void
    let onHoverChange: (Bool) -> Void

    @State private var isHovered = false
    @Environment(\.conchPalette) private var palette

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(isHovered ? palette.textPrimary : palette.textSecondary)
                .frame(width: 16, height: 16)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(isHovered ? palette.activeRow : .clear)
                )
        }
        .buttonStyle(.plain)
        .help("Close Tab (⌘W)")
        .onHover { hovering in
            isHovered = hovering
            onHoverChange(hovering)
        }
    }
}

@MainActor
private struct DiffCountPill: View {
    let count: Int
    let isActive: Bool
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.conchPalette) private var palette

    var body: some View {
        Button(action: action) {
            Text("± \(count)")
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(
                    isActive
                        ? palette.textPrimary
                        : (isHovered ? palette.textPrimary.opacity(0.86) : palette.textSecondary)
                )
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isActive ? palette.activeRow : palette.elevated)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(
                            (isActive || isHovered) ? palette.hairlineElevated : palette.hairline,
                            lineWidth: 1
                        )
                )
        }
        .buttonStyle(.plain)
        .help("Unstaged Changes (⌘⇧U)")
        .onHover { isHovered = $0 }
    }
}
