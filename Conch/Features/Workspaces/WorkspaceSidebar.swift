import AppKit
import SwiftUI
import UniformTypeIdentifiers

private struct WorkspaceRowHeightPreferenceKey: PreferenceKey {
    static let defaultValue: [UUID: CGFloat] = [:]

    static func reduce(value: inout [UUID: CGFloat], nextValue: () -> [UUID: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

@MainActor
struct WorkspaceSidebar: View {
    let appState: AppState
    var onRequestRemoveWorkspace: ((UUID) -> Void)? = nil

    private let rowSpacing: CGFloat = 4
    private let fallbackRowHeight: CGFloat = 36

    @State private var rowHeights: [UUID: CGFloat] = [:]
    @State private var draggedWorkspaceID: UUID?
    @State private var dragStartIndex: Int?
    @State private var dragTranslationY: CGFloat = 0
    @State private var isDraggingCursorPushed = false
    @State private var isDropTargeted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.conchPalette) private var palette

    private var reorderAnimation: Animation? {
        reduceMotion ? nil : ConchTheme.tabAnimation
    }

    var body: some View {
        VStack(spacing: 0) {
            TitlebarDragRegion()
                .frame(height: ConchTheme.headerHeight)

            palette.hairline.frame(height: 1)

            HStack {
                Text("WORKSPACES")
                    .font(.system(size: 10.5, weight: .medium))
                    .tracking(0.8)
                    .foregroundStyle(palette.textMuted)

                Spacer()

                IconButton(symbol: "plus", help: "Add Workspace Folder (⌘O)") {
                    appState.requestAddWorkspacePicker()
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 6)

            ZStack {
                if appState.workspaces.isEmpty {
                    Color.clear
                } else {
                    ScrollView {
                        LazyVStack(spacing: rowSpacing) {
                            ForEach(appState.workspaces) { workspace in
                                let isDragging = draggedWorkspaceID == workspace.id
                                let visualOffsetY =
                                    isDragging ? currentVisualOffsetY(for: workspace.id) : 0
                                WorkspaceRow(
                                    workspace: workspace,
                                    isActive: workspace.id == appState.activeWorkspace?.id,
                                    canRemove: true,
                                    isDragging: isDragging,
                                    onSelect: { appState.activeWorkspaceID = workspace.id },
                                    onOpenWorktrees: {
                                        appState.openWorktreesOverlay(for: workspace.id)
                                    },
                                    onRemove: {
                                        if let onRequestRemoveWorkspace {
                                            onRequestRemoveWorkspace(workspace.id)
                                        } else {
                                            appState.removeWorkspace(id: workspace.id)
                                        }
                                    }
                                )
                                .background(
                                    GeometryReader { proxy in
                                        Color.clear.preference(
                                            key: WorkspaceRowHeightPreferenceKey.self,
                                            value: [workspace.id: proxy.size.height]
                                        )
                                    }
                                )
                                .offset(y: visualOffsetY)
                                .animation(nil, value: visualOffsetY)
                                .zIndex(isDragging ? 100 : 0)
                                .highPriorityGesture(
                                    workspaceDragGesture(for: workspace),
                                    including: appState.workspaces.count > 1 ? .all : .none
                                )
                            }
                        }
                        .coordinateSpace(name: "workspaceList")
                        .onPreferenceChange(WorkspaceRowHeightPreferenceKey.self) { heights in
                            if rowHeights != heights {
                                rowHeights = heights
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.bottom, 12)
                    }
                    .scrollIndicators(.never)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(palette.hairlineElevated, lineWidth: 1)
                        .padding(.horizontal, 6)
                        .padding(.bottom, 6)
                        .allowsHitTesting(false)
                }
            }
        }
        .frame(width: ConchTheme.sidebarWidth)
        .frame(maxHeight: .infinity)
        .background(
            palette.sidebar.opacity(
                ConchConfig.clampedBackgroundOpacity(appState.config.backgroundOpacity)
            )
        )
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            FolderDropHandler.handleDrop(providers: providers) { folders in
                for folder in folders {
                    appState.addOrFocusWorkspace(at: folder)
                }
            }
        }
        .onDisappear {
            popDragCursorIfNeeded()
        }
    }

    private func orderedRowHeights() -> [CGFloat] {
        appState.workspaces.map { rowHeights[$0.id] ?? fallbackRowHeight }
    }

    private func currentVisualOffsetY(for workspaceID: UUID) -> CGFloat {
        guard let startIndex = dragStartIndex,
            let currentIndex = appState.workspaces.firstIndex(where: { $0.id == workspaceID })
        else {
            return 0
        }
        return ReorderCalculator.compute(
            sizes: orderedRowHeights(),
            spacing: rowSpacing,
            startIndex: startIndex,
            currentIndex: currentIndex,
            translation: dragTranslationY
        ).visualOffset
    }

    private func workspaceDragGesture(for workspace: Workspace) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .named("workspaceList"))
            .onChanged { value in
                if draggedWorkspaceID == nil {
                    guard
                        let index = appState.workspaces.firstIndex(where: { $0.id == workspace.id })
                    else {
                        return
                    }
                    draggedWorkspaceID = workspace.id
                    dragStartIndex = index
                    pushDragCursorIfNeeded()
                }
                guard draggedWorkspaceID == workspace.id, let startIndex = dragStartIndex else {
                    return
                }

                dragTranslationY = value.translation.height

                if let currentIndex = appState.workspaces.firstIndex(where: { $0.id == workspace.id }) {
                    let result = ReorderCalculator.compute(
                        sizes: orderedRowHeights(),
                        spacing: rowSpacing,
                        startIndex: startIndex,
                        currentIndex: currentIndex,
                        translation: dragTranslationY
                    )
                    if result.targetIndex != currentIndex,
                        appState.workspaces.indices.contains(result.targetIndex)
                    {
                        let targetID = appState.workspaces[result.targetIndex].id
                        withAnimation(reorderAnimation) {
                            appState.moveWorkspace(
                                fromID: workspace.id, toID: targetID, persist: false)
                        }
                    }
                }
            }
            .onEnded { _ in
                guard draggedWorkspaceID == workspace.id else { return }
                popDragCursorIfNeeded()
                withAnimation(reorderAnimation) {
                    dragTranslationY = 0
                    dragStartIndex = nil
                    draggedWorkspaceID = nil
                }
                appState.persistSessionOrder()
            }
    }

    private func pushDragCursorIfNeeded() {
        guard !isDraggingCursorPushed else { return }
        NSCursor.closedHand.push()
        isDraggingCursorPushed = true
    }

    private func popDragCursorIfNeeded() {
        guard isDraggingCursorPushed else { return }
        NSCursor.pop()
        isDraggingCursorPushed = false
    }
}

@MainActor
private struct WorkspaceRow: View {
    let workspace: Workspace
    let isActive: Bool
    let canRemove: Bool
    let isDragging: Bool
    let onSelect: () -> Void
    let onOpenWorktrees: () -> Void
    let onRemove: () -> Void

    @State private var isHovered = false
    @Environment(\.conchPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Image(systemName: "folder")
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(folderColor)
                    .frame(width: 14)

                Text(workspace.name)
                    .font(
                        .system(
                            size: 12.5, weight: isActive ? .medium : .regular,
                            design: .monospaced)
                    )
                    .foregroundStyle(
                        isActive ? palette.textPrimary : palette.textSecondary
                    )
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 0)
            }

            if let branch = workspace.gitBranch {
                HStack(alignment: .center, spacing: 8) {
                    HStack(alignment: .center, spacing: 4) {
                        GitBranchGlyph()
                            .opacity(0.85)
                        Text(branch)
                            .font(.system(size: 11, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .foregroundStyle(
                        isActive ? palette.textSecondary : palette.textSecondary.opacity(0.68)
                    )

                    Spacer(minLength: 12)

                    if workspace.hasLineDiff {
                        HStack(spacing: 4) {
                            if workspace.linesAdded > 0 {
                                Text("+\(workspace.linesAdded)")
                                    .foregroundStyle(
                                        palette.diffGreen.opacity(isActive ? 0.96 : 0.76)
                                    )
                            }
                            if workspace.linesRemoved > 0 {
                                Text("-\(workspace.linesRemoved)")
                                    .foregroundStyle(
                                        palette.diffRed.opacity(isActive ? 0.96 : 0.76)
                                    )
                            }
                        }
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                    }
                }
                .padding(.leading, 22)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8.5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                if isDragging {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(palette.sidebar)
                }
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(rowBackground)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(rowBorderColor, lineWidth: 1)
        )
        .shadow(
            color: isDragging ? Color.black.opacity(palette.dragShadowOpacity) : .clear,
            radius: isDragging ? 8 : 0,
            y: isDragging ? 4 : 0
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .contextMenu {
            Button("Reveal in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([workspace.rootURL])
            }
            if workspace.gitBranch != nil {
                Button("Git Worktrees…", action: onOpenWorktrees)
            }
            if canRemove {
                Divider()
                Button("Remove Workspace", role: .destructive, action: onRemove)
            }
        }
    }

    private var folderColor: Color {
        if workspace.hasError { return palette.errorRose }
        return isActive ? palette.textPrimary : palette.textSecondary
    }

    private var rowBackground: Color {
        if isDragging || isActive { return palette.activeRow }
        return isHovered ? palette.hoverRow : .clear
    }

    private var rowBorderColor: Color {
        if isDragging { return palette.hairlineElevated }
        return isActive ? palette.hairline : .clear
    }
}
