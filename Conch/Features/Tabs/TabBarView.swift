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
                    TabStrip(workspace: workspace, availableWidth: proxy.size.width)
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

    var body: some View {
        let layout = TabBarLayout.compute(
            availableWidth: availableWidth, tabCount: workspace.tabs.count)

        HStack(spacing: TabBarLayout.tabSpacing) {
            if layout.isOverflowing {
                overflowingTabs(layout: layout)
            } else {
                tabRow(layout: layout)
            }

            IconButton(symbol: "plus", help: "New Tab (⌘T)") {
                workspace.addTab()
            }

            if !layout.isOverflowing {
                Spacer(minLength: 0)
            }
        }
    }

    private func tabRow(layout: TabBarLayout) -> some View {
        HStack(spacing: TabBarLayout.tabSpacing) {
            tabPills(layout: layout)
        }
    }

    private func overflowingTabs(layout: TabBarLayout) -> some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                HStack(spacing: TabBarLayout.tabSpacing) {
                    tabPills(layout: layout)
                }
            }
            .scrollIndicators(.never)
            .mask(trailingFade)
            .onChange(of: workspace.activeTab?.id) { _, id in
                guard let id else { return }
                withAnimation(ConchTheme.sidebarAnimation) {
                    reader.scrollTo(id)
                }
            }
        }
    }

    private func tabPills(layout: TabBarLayout) -> some View {
        ForEach(Array(workspace.tabs.enumerated()), id: \.element.id) { index, tab in
            TabPillView(
                tab: tab,
                index: index,
                isActive: tab.id == workspace.activeTab?.id,
                canClose: workspace.tabs.count > 1,
                showShortcutHint: layout.showShortcutHints,
                maxWidth: layout.tabMaxWidth,
                onSelect: { workspace.activeTabID = tab.id },
                onClose: { workspace.closeTab(id: tab.id) }
            )
            .id(tab.id)
        }
    }

    private var trailingFade: some View {
        HStack(spacing: 0) {
            Rectangle().fill(.black)
            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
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
    let onSelect: () -> Void
    let onClose: () -> Void

    @State private var isHovered = false

    private var iconColor: Color {
        if tab.hasError { return ConchTheme.errorRose }
        return isActive ? ConchTheme.textPrimary : ConchTheme.textSecondary
    }

    private var showsClose: Bool {
        canClose && isHovered
    }

    private var showsHint: Bool {
        !showsClose && showShortcutHint && index < 9
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: tab.kind.symbolName)
                .font(.system(size: 11.5, weight: .regular))
                .foregroundStyle(iconColor)
                .frame(width: 14)

            Text(tab.name)
                .font(
                    .system(size: 11.5, weight: isActive ? .medium : .regular, design: .monospaced)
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
        .padding(.leading, 9)
        .padding(.trailing, 8)
        .frame(minWidth: ConchTheme.tabMinWidth, maxWidth: maxWidth, alignment: .leading)
        .frame(height: 24)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isActive ? ConchTheme.activeRow : (isHovered ? ConchTheme.hoverRow : .clear))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(isActive ? ConchTheme.hairline : .clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .contextMenu {
            Button("Close Tab", action: onClose)
                .disabled(!canClose)
        }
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
