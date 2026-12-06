import AppKit
import SwiftUI

@MainActor
struct WorkspaceSidebar: View {
    let appState: AppState

    var body: some View {
        VStack(spacing: 0) {
            Color.clear
                .frame(height: ConchTheme.headerHeight)

            ConchTheme.hairline.frame(height: 1)

            HStack {
                Text("WORKSPACES")
                    .font(.system(size: 10.5, weight: .medium))
                    .tracking(0.8)
                    .foregroundStyle(ConchTheme.textMuted)

                Spacer()

                SidebarIconButton(symbol: "plus", help: "Add Workspace Folder") {
                    pickWorkspaceFolder()
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 6)

            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(appState.workspaces) { workspace in
                        WorkspaceRow(
                            workspace: workspace,
                            isActive: workspace.id == appState.activeWorkspace?.id,
                            canRemove: appState.workspaces.count > 1,
                            onSelect: { appState.activeWorkspaceID = workspace.id },
                            onRemove: { appState.removeWorkspace(id: workspace.id) }
                        )
                    }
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
        if isActive { return ConchTheme.activeRow }
        return isHovered ? ConchTheme.hoverRow : .clear
    }
}

@MainActor
struct SidebarIconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: .regular))
                .foregroundStyle(isHovered ? ConchTheme.textPrimary : ConchTheme.textSecondary)
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isHovered ? ConchTheme.activeRow : .clear)
                )
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { isHovered = $0 }
    }
}
