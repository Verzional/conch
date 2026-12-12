import AppKit
import SwiftUI

private struct WorkspaceRowFramePreferenceKey: PreferenceKey {
    static let defaultValue: [UUID: CGRect] = [:]

    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

@MainActor
struct WorkspaceSidebar: View {
    let appState: AppState

    private let rowSpacing: CGFloat = 2

    @State private var rowFrames: [UUID: CGRect] = [:]
    @State private var draggingWorkspaceID: UUID?
    @State private var dragAnchorY: CGFloat = 0
    @State private var draggedNaturalMidY: CGFloat = 0
    @State private var dragOffsetY: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var reorderAnimation: Animation? {
        reduceMotion ? nil : ConchTheme.tabAnimation
    }

    var body: some View {
        VStack(spacing: 0) {
            TitlebarDragRegion()
                .frame(height: ConchTheme.headerHeight)

            ConchTheme.hairline.frame(height: 1)

            HStack {
                Text("WORKSPACES")
                    .font(.system(size: 10.5, weight: .medium))
                    .tracking(0.8)
                    .foregroundStyle(ConchTheme.textMuted)

                Spacer()

                IconButton(symbol: "plus", help: "Add Workspace Folder") {
                    pickWorkspaceFolder()
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 6)

            ScrollView {
                LazyVStack(spacing: rowSpacing) {
                    ForEach(appState.workspaces) { workspace in
                        let isDragging = draggingWorkspaceID == workspace.id
                        WorkspaceRow(
                            workspace: workspace,
                            isActive: workspace.id == appState.activeWorkspace?.id,
                            canRemove: appState.workspaces.count > 1,
                            isDragging: isDragging,
                            onSelect: { appState.activeWorkspaceID = workspace.id },
                            onRemove: { appState.removeWorkspace(id: workspace.id) }
                        )
                        .background(
                            GeometryReader { proxy in
                                Color.clear.preference(
                                    key: WorkspaceRowFramePreferenceKey.self,
                                    value: [workspace.id: proxy.frame(in: .named("workspaceList"))]
                                )
                            }
                        )
                        .offset(y: isDragging ? dragOffsetY : 0)
                        .zIndex(isDragging ? 10 : 0)
                        .gesture(workspaceDragGesture(for: workspace))
                    }
                }
                .coordinateSpace(name: "workspaceList")
                .onPreferenceChange(WorkspaceRowFramePreferenceKey.self) { frames in
                    rowFrames = frames
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 12)
            }
            .scrollIndicators(.never)
        }
        .frame(width: ConchTheme.sidebarWidth)
        .frame(maxHeight: .infinity)
        .background(ConchTheme.sidebar)
    }

    private func workspaceDragGesture(for workspace: Workspace) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named("workspaceList"))
            .onChanged { value in
                if draggingWorkspaceID == nil {
                    draggingWorkspaceID = workspace.id
                    dragAnchorY = value.startLocation.y
                    draggedNaturalMidY = rowFrames[workspace.id]?.midY ?? value.startLocation.y
                }
                guard draggingWorkspaceID == workspace.id else { return }

                var currentOffset = value.location.y - dragAnchorY
                let visualMidY = draggedNaturalMidY + currentOffset

                if let currentIndex = appState.workspaces.firstIndex(where: { $0.id == workspace.id })
                {
                    if currentOffset > 0, currentIndex + 1 < appState.workspaces.count {
                        let next = appState.workspaces[currentIndex + 1]
                        if let nextFrame = rowFrames[next.id], visualMidY > nextFrame.midY {
                            let stride = nextFrame.height + rowSpacing
                            dragAnchorY += stride
                            draggedNaturalMidY += stride
                            currentOffset = value.location.y - dragAnchorY
                            withAnimation(reorderAnimation) {
                                appState.moveWorkspace(fromID: workspace.id, toID: next.id)
                            }
                        }
                    } else if currentOffset < 0, currentIndex - 1 >= 0 {
                        let prev = appState.workspaces[currentIndex - 1]
                        if let prevFrame = rowFrames[prev.id], visualMidY < prevFrame.midY {
                            let stride = prevFrame.height + rowSpacing
                            dragAnchorY -= stride
                            draggedNaturalMidY -= stride
                            currentOffset = value.location.y - dragAnchorY
                            withAnimation(reorderAnimation) {
                                appState.moveWorkspace(fromID: workspace.id, toID: prev.id)
                            }
                        }
                    }
                }

                dragOffsetY = currentOffset
            }
            .onEnded { _ in
                guard draggingWorkspaceID == workspace.id else { return }
                withAnimation(reorderAnimation) {
                    dragOffsetY = 0
                    draggingWorkspaceID = nil
                }
            }
    }

    private func pickWorkspaceFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Add Workspace"

        if panel.runModal() == .OK, let url = panel.url {
            appState.addWorkspace(url: url)
        }
    }
}

@MainActor
private struct WorkspaceRow: View {
    let workspace: Workspace
    let isActive: Bool
    let canRemove: Bool
    let isDragging: Bool
    let onSelect: () -> Void
    let onRemove: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 4) {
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
                            isActive ? ConchTheme.textPrimary : ConchTheme.textSecondary
                        )
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer(minLength: 0)
                }

                if let branch = workspace.gitBranch {
                    HStack(spacing: 6) {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.triangle.branch")
                                .font(.system(size: 10))
                            Text(branch)
                                .font(.system(size: 11, design: .monospaced))
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        .foregroundStyle(ConchTheme.textMuted)

                        Spacer(minLength: 4)

                        if workspace.hasLineDiff {
                            HStack(spacing: 5) {
                                if workspace.linesAdded > 0 {
                                    Text("+\(workspace.linesAdded)")
                                        .foregroundStyle(ConchTheme.diffGreen)
                                }
                                if workspace.linesRemoved > 0 {
                                    Text("-\(workspace.linesRemoved)")
                                        .foregroundStyle(ConchTheme.diffRed)
                                }
                            }
                            .font(.system(size: 11, design: .monospaced))
                        }
                    }
                    .padding(.leading, 22)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(rowBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        isDragging ? ConchTheme.hairlineElevated : .clear,
                        lineWidth: 1
                    )
            )
            .shadow(
                color: isDragging ? Color.black.opacity(0.35) : .clear,
                radius: isDragging ? 8 : 0,
                y: isDragging ? 3 : 0
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("Reveal in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([workspace.rootURL])
            }
            if canRemove {
                Divider()
                Button("Remove Workspace", role: .destructive, action: onRemove)
            }
        }
    }

    private var folderColor: Color {
        if workspace.hasError { return ConchTheme.errorRose }
        return isActive ? ConchTheme.textPrimary : ConchTheme.textSecondary
    }

    private var rowBackground: Color {
        if isDragging || isActive { return ConchTheme.activeRow }
        return isHovered ? ConchTheme.hoverRow : .clear
    }
}
