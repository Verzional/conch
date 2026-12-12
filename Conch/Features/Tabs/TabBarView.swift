import AppKit
import SwiftUI

@MainActor
struct TabBarView: View {
    let appState: AppState
    let isFullScreen: Bool

    private var leadingPadding: CGFloat {
        if appState.isSidebarVisible { return 8 }
        return isFullScreen
            ? ConchTheme.collapsedTabFullScreenLeadingPadding
            : ConchTheme.collapsedTabLeadingPadding
    }

    var body: some View {
        HStack(spacing: 8) {
            if let workspace = appState.activeWorkspace {
                GeometryReader { proxy in
                    TabStrip(
                        workspace: workspace,
                        availableWidth: proxy.size.width,
                        onAddTab: { appState.addTab(to: workspace) },
                        onSelectTab: { tabID in appState.selectTab(id: tabID, in: workspace) },
                        onCloseTab: { tabID in appState.closeTab(id: tabID, in: workspace) },
                        onMoveTab: { sourceID, destinationID in
                            appState.moveTab(
                                fromID: sourceID,
                                toID: destinationID,
                                in: workspace,
                                persist: false
                            )
                        },
                        onCommitTabOrder: { appState.persistSessionOrder() },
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
                    DiffCountPill(count: workspace.unstagedFileCount) {
                        appState.isDiffDrawerOpen.toggle()
                    }
                }
            } else {
                TitlebarDragRegion()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.leading, leadingPadding)
        .padding(.trailing, 10)
        .frame(height: ConchTheme.headerHeight)
        .background(ConchTheme.canvas)
    }
}

@MainActor
private struct TabStrip: View {
    let workspace: Workspace
    let availableWidth: CGFloat
    let onAddTab: () -> Void
    let onSelectTab: (UUID) -> Void
    let onCloseTab: (UUID) -> Void
    let onMoveTab: (UUID, UUID) -> Void
    let onCommitTabOrder: () -> Void
    let onRenameTab: (UUID, String) -> Void

    @Namespace private var activeTabNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var draggedTabID: UUID?
    @State private var dragStartIndex: Int?
    @State private var dragTranslationX: CGFloat = 0
    @State private var editingTabID: UUID?
    @State private var hoveredTabIDs: Set<UUID> = []

    private var shouldAllowWindowMove: Bool {
        hoveredTabIDs.isEmpty && draggedTabID == nil
    }

    private var tabAnimation: Animation? {
        reduceMotion ? nil : ConchTheme.tabAnimation
    }

    var body: some View {
        let layout = TabBarLayout.compute(
            availableWidth: availableWidth, tabCount: workspace.tabs.count)
        let tabIDs = workspace.tabs.map(\.id)
        let activeTabID = workspace.activeTab?.id

        HStack(spacing: 0) {
            HStack(spacing: TabBarLayout.tabSpacing) {
                ScrollViewReader { reader in
                    ScrollView(.horizontal) {
                        HStack(spacing: TabBarLayout.tabSpacing) {
                            tabPills(layout: layout, activeTabID: activeTabID)
                        }
                        .coordinateSpace(name: "tabStrip")
                        .padding(.trailing, layout.isOverflowing ? 18 : 0)
                    }
                    .scrollIndicators(.never)
                    .scrollDisabled(!layout.isOverflowing)
                    .frame(
                        maxWidth: layout.isOverflowing
                            ? .infinity
                            : nonOverflowingWidth(layout: layout, tabCount: workspace.tabs.count)
                    )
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
                maxWidth: layout.isOverflowing ? .infinity : nil,
                alignment: .leading
            )
            .animation(tabAnimation, value: tabIDs)
            .animation(tabAnimation, value: activeTabID)

            if !layout.isOverflowing {
                TitlebarDragRegion()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background {
            WindowMovabilityBridge(isMovable: shouldAllowWindowMove)
                .frame(width: 0, height: 0)
        }
        .onChange(of: tabIDs) { _, currentIDs in
            let validIDs = Set(currentIDs)
            hoveredTabIDs = hoveredTabIDs.intersection(validIDs)
            if let draggedTabID, !validIDs.contains(draggedTabID) {
                self.draggedTabID = nil
                self.dragStartIndex = nil
                self.dragTranslationX = 0
            }
        }
        .onDisappear {
            hoveredTabIDs.removeAll()
            draggedTabID = nil
            dragStartIndex = nil
            dragTranslationX = 0
        }
    }

    private func nonOverflowingWidth(layout: TabBarLayout, tabCount: Int) -> CGFloat {
        guard tabCount > 0 else { return 0 }
        let tabsWidth = CGFloat(tabCount) * layout.tabMaxWidth
        let spacingWidth = CGFloat(max(0, tabCount - 1)) * TabBarLayout.tabSpacing
        return tabsWidth + spacingWidth
    }

    private func tabPills(layout: TabBarLayout, activeTabID: UUID?) -> some View {
        ForEach(Array(workspace.tabs.enumerated()), id: \.element.id) { index, tab in
            let isEditing = editingTabID == tab.id
            let isDragging = draggedTabID == tab.id
            let visualOffsetX =
                isDragging ? currentVisualOffsetX(for: tab.id, tabWidth: layout.tabMaxWidth) : 0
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
                isDragging: isDragging,
                onSelect: { onSelectTab(tab.id) },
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
                    updateTabDrag(for: tab, deltaX: deltaX, tabWidth: layout.tabMaxWidth)
                },
                onDragEnded: {
                    endTabDrag(for: tab)
                },
                onTabHoverChange: { hovering in
                    if hovering {
                        hoveredTabIDs.insert(tab.id)
                    } else {
                        hoveredTabIDs.remove(tab.id)
                    }
                }
            )
            .id(tab.id)
            .offset(x: visualOffsetX)
            .animation(nil, value: visualOffsetX)
            .zIndex(isDragging ? 100 : 0)
            .transition(
                .asymmetric(
                    insertion: .opacity.combined(with: .scale(scale: 0.9, anchor: .leading)),
                    removal: .opacity.combined(with: .scale(scale: 0.9, anchor: .leading))
                )
            )
        }
    }

    private func currentVisualOffsetX(for tabID: UUID, tabWidth: CGFloat) -> CGFloat {
        guard let startIndex = dragStartIndex,
            let currentIndex = workspace.tabs.firstIndex(where: { $0.id == tabID })
        else {
            return 0
        }
        return ReorderCalculator.compute(
            sizes: Array(repeating: tabWidth, count: workspace.tabs.count),
            spacing: TabBarLayout.tabSpacing,
            startIndex: startIndex,
            currentIndex: currentIndex,
            translation: dragTranslationX
        ).visualOffset
    }

    private func beginTabDrag(for tab: TerminalTab) {
        guard editingTabID == nil,
            let index = workspace.tabs.firstIndex(where: { $0.id == tab.id })
        else {
            return
        }
        draggedTabID = tab.id
        dragStartIndex = index
        dragTranslationX = 0
    }

    private func updateTabDrag(for tab: TerminalTab, deltaX: CGFloat, tabWidth: CGFloat) {
        guard draggedTabID == tab.id, let startIndex = dragStartIndex else { return }

        dragTranslationX = deltaX

        if let currentIndex = workspace.tabs.firstIndex(where: { $0.id == tab.id }) {
            let result = ReorderCalculator.compute(
                sizes: Array(repeating: tabWidth, count: workspace.tabs.count),
                spacing: TabBarLayout.tabSpacing,
                startIndex: startIndex,
                currentIndex: currentIndex,
                translation: dragTranslationX
            )
            if result.targetIndex != currentIndex,
                workspace.tabs.indices.contains(result.targetIndex)
            {
                let targetID = workspace.tabs[result.targetIndex].id
                withAnimation(tabAnimation) {
                    onMoveTab(tab.id, targetID)
                }
            }
        }
    }

    private func endTabDrag(for tab: TerminalTab) {
        guard draggedTabID == tab.id else { return }
        withAnimation(tabAnimation) {
            dragTranslationX = 0
            dragStartIndex = nil
            draggedTabID = nil
        }
        onCommitTabOrder()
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
    let onSelect: () -> Void
    let onClose: () -> Void
    let onBeginRename: () -> Void
    let onCommitRename: (String) -> Void
    let onCancelRename: () -> Void
    let onDragStart: () -> Void
    let onDragChanged: (CGFloat) -> Void
    let onDragEnded: () -> Void
    let onTabHoverChange: (Bool) -> Void

    @State private var isPillHovered = false
    @State private var isCloseButtonHovered = false
    @State private var renameDraft = ""
    @FocusState private var isRenameFieldFocused: Bool

    private var isHovered: Bool {
        isPillHovered || isCloseButtonHovered
    }

    private var iconColor: Color {
        if tab.hasError { return ConchTheme.errorRose }
        return isActive ? ConchTheme.textPrimary : ConchTheme.textSecondary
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
                        .foregroundStyle(ConchTheme.textPrimary)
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
                            isActive ? ConchTheme.textPrimary : ConchTheme.textSecondary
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
                        .fill(ConchTheme.canvas)
                }
                if !isActive && (isHovered || isDragging) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isDragging ? ConchTheme.activeRow : ConchTheme.hoverRow)
                }
                if isActive {
                    let activePill = RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(ConchTheme.activeRow)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(ConchTheme.hairline, lineWidth: 1)
                        )
                    if isDragging {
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
                    isDragging
                        ? Color.white.opacity(0.18)
                        : (isEditing ? ConchTheme.hairlineElevated : .clear),
                    lineWidth: 1
                )
        )
        .shadow(
            color: isDragging ? Color.black.opacity(0.35) : .clear,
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
                onHoverChange: { isPillHovered = $0 },
                onDragStart: onDragStart,
                onDragChanged: onDragChanged,
                onDragEnded: onDragEnded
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
        .foregroundStyle(ConchTheme.textMuted)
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

        private var trackingArea: NSTrackingArea?
        private var dragStartScreenX: CGFloat?
        private var isDragging = false
        private var hasPushedDragCursor = false
        private var lastReportedHover = false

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
            syncHoverStateWithCurrentMouseLocation()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            syncHoverStateWithCurrentMouseLocation()
        }

        override func mouseEntered(with event: NSEvent) {
            reportHover(true)
        }

        override func mouseExited(with event: NSEvent) {
            reportHover(false)
        }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                endDragIfNeeded()
                dragStartScreenX = nil
                onDoubleClick()
                return
            }
            if event.clickCount == 1 {
                dragStartScreenX = NSEvent.mouseLocation.x
                isDragging = false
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
            dragStartScreenX = nil
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil {
                reportHover(false)
                endDragIfNeeded()
                dragStartScreenX = nil
            }
            super.viewWillMove(toWindow: newWindow)
        }

        private func syncHoverStateWithCurrentMouseLocation() {
            guard let window else { return }
            let localPoint = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            reportHover(bounds.contains(localPoint))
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

        private func endDragIfNeeded() {
            popDragCursorIfNeeded()
            if isDragging {
                isDragging = false
                onDragEnded()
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
            guard let window, window.isMovable != desiredMovable else { return }
            window.isMovable = desiredMovable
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

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(isHovered ? ConchTheme.textPrimary : ConchTheme.textSecondary)
                .frame(width: 16, height: 16)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(isHovered ? ConchTheme.activeRow : .clear)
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
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text("± \(count)")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(isHovered ? ConchTheme.textPrimary : ConchTheme.textSecondary)
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(ConchTheme.activeRow)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(ConchTheme.hairline, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .help("Unstaged Changes (⌘⇧D)")
        .onHover { isHovered = $0 }
    }
}
