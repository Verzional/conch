import AppKit
import SwiftUI
import UniformTypeIdentifiers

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
                            appState.moveTab(fromID: sourceID, toID: destinationID, in: workspace)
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
                    DiffCountPill(count: workspace.unstagedFileCount) {
                        appState.isDiffDrawerOpen.toggle()
                    }
                }
            } else {
                Spacer(minLength: 0)
            }
        }
        .padding(.leading, leadingPadding)
        .padding(.trailing, 10)
        .frame(height: ConchTheme.headerHeight)
        .background {
            TitlebarDragRegion()
        }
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
    let onRenameTab: (UUID, String) -> Void

    @Namespace private var activeTabNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var draggingTabID: UUID?
    @State private var dropTargetTabID: UUID?
    @State private var editingTabID: UUID?

    private var tabAnimation: Animation? {
        reduceMotion ? nil : ConchTheme.tabAnimation
    }

    var body: some View {
        let layout = TabBarLayout.compute(
            availableWidth: availableWidth, tabCount: workspace.tabs.count)
        let tabIDs = workspace.tabs.map(\.id)
        let activeTabID = workspace.activeTab?.id

        HStack(spacing: TabBarLayout.tabSpacing) {
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    HStack(spacing: TabBarLayout.tabSpacing) {
                        tabPills(layout: layout, activeTabID: activeTabID)
                    }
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
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(tabAnimation, value: tabIDs)
        .animation(tabAnimation, value: activeTabID)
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
            TabPillView(
                tab: tab,
                index: index,
                isActive: tab.id == activeTabID,
                canClose: workspace.tabs.count > 1,
                showShortcutHint: layout.showShortcutHints,
                maxWidth: layout.tabMaxWidth,
                activeTabNamespace: activeTabNamespace,
                isEditing: isEditing,
                isDragging: draggingTabID == tab.id,
                isDropTarget: dropTargetTabID == tab.id && draggingTabID != tab.id,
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
                }
            )
            .id(tab.id)
            .onDrag {
                guard editingTabID == nil else {
                    return NSItemProvider()
                }
                draggingTabID = tab.id
                return NSItemProvider(object: tab.id.uuidString as NSString)
            }
            .onDrop(
                of: [.text],
                delegate: TabPillDropDelegate(
                    targetID: tab.id,
                    draggingID: $draggingTabID,
                    dropTargetID: $dropTargetTabID,
                    animation: tabAnimation,
                    onMove: onMoveTab
                )
            )
            .transition(
                .asymmetric(
                    insertion: .opacity.combined(with: .scale(scale: 0.9, anchor: .leading)),
                    removal: .opacity.combined(with: .scale(scale: 0.9, anchor: .leading))
                )
            )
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
    let showShortcutHint: Bool
    let maxWidth: CGFloat
    let activeTabNamespace: Namespace.ID
    let isEditing: Bool
    let isDragging: Bool
    let isDropTarget: Bool
    let onSelect: () -> Void
    let onClose: () -> Void
    let onBeginRename: () -> Void
    let onCommitRename: (String) -> Void
    let onCancelRename: () -> Void

    @State private var isHovered = false
    @State private var renameDraft = ""
    @State private var lastTapTimestamp: TimeInterval?
    @FocusState private var isRenameFieldFocused: Bool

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
        HStack(spacing: 6) {
            Image(systemName: tab.kind.symbolName)
                .font(.system(size: 11.5, weight: .regular))
                .foregroundStyle(iconColor)
                .frame(width: 14)

            if isEditing {
                TextField("", text: $renameDraft)
                    .textFieldStyle(.plain)
                    .font(
                        .system(
                            size: 11.5, weight: isActive ? .medium : .regular, design: .monospaced)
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
                            size: 11.5, weight: isActive ? .medium : .regular, design: .monospaced)
                    )
                    .foregroundStyle(isActive ? ConchTheme.textPrimary : ConchTheme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)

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
                if !isActive && isHovered {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(ConchTheme.hoverRow)
                }
                if isActive {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(ConchTheme.activeRow)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(ConchTheme.hairline, lineWidth: 1)
                        )
                        .matchedGeometryEffect(id: "activeTabPill", in: activeTabNamespace)
                }
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(
                    isDropTarget || isEditing ? ConchTheme.hairlineElevated : .clear,
                    lineWidth: 1
                )
        )
        .contentShape(Rectangle())
        .onTapGesture {
            guard !isEditing else { return }
            let now = ProcessInfo.processInfo.systemUptime
            if isActive, let lastTap = lastTapTimestamp,
                now - lastTap <= NSEvent.doubleClickInterval
            {
                lastTapTimestamp = nil
                onBeginRename()
            } else {
                lastTapTimestamp = now
                if !isActive {
                    onSelect()
                }
            }
        }
        .onHover { isHovered = $0 }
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
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .contextMenu {
            Button("Rename Tab", action: onBeginRename)
            Divider()
            Button("Close Tab", action: onClose)
                .disabled(!canClose)
        }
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
        HStack(spacing: 2) {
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
        CloseGlyphButton(action: onClose)
            .frame(minWidth: 22, alignment: .trailing)
    }
}

@MainActor
private struct TabPillDropDelegate: DropDelegate {
    let targetID: UUID
    @Binding var draggingID: UUID?
    @Binding var dropTargetID: UUID?
    let animation: Animation?
    let onMove: (UUID, UUID) -> Void

    func dropEntered(info: DropInfo) {
        guard let sourceID = draggingID, sourceID != targetID else { return }
        dropTargetID = targetID
        withAnimation(animation) {
            onMove(sourceID, targetID)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        if dropTargetID == targetID {
            dropTargetID = nil
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingID = nil
        dropTargetID = nil
        return true
    }
}

@MainActor
private struct CloseGlyphButton: View {
    let action: () -> Void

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
        .onHover { isHovered = $0 }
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
