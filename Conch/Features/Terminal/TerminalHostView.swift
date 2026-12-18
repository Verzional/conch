import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct TerminalHostView: View {
    let appState: AppState
    var notificationCoordinator: NotificationCoordinator? = nil

    @State private var inputBridge = ActiveTerminalInputBridge()
    @State private var isCanvasDropTargeted = false

    var body: some View {
        ZStack(alignment: .bottom) {
            ZStack {
                ForEach(appState.workspaces) { workspace in
                    ForEach(workspace.tabs) { tab in
                        let isActive =
                            workspace.id == appState.activeWorkspace?.id
                            && tab.id == workspace.activeTab?.id

                        TerminalTabContainerView(
                            tab: tab,
                            workspace: workspace,
                            isActive: isActive,
                            appState: appState,
                            inputBridge: inputBridge,
                            notificationCoordinator: notificationCoordinator
                        )
                    }
                }

                if appState.workspaces.isEmpty {
                    EmptyTerminalCanvasView(
                        recentWorkspaceURLs: appState.availableRecentWorkspaceURLs,
                        isDropTargeted: isCanvasDropTargeted,
                        onOpenFolderPicker: { appState.requestAddWorkspacePicker() },
                        onShowShortcuts: { appState.toggleShortcutCard() },
                        onOpenRecentWorkspace: { url in appState.addOrFocusWorkspace(at: url) }
                    )
                    .onDrop(of: [.fileURL], isTargeted: $isCanvasDropTargeted) { providers in
                        FolderDropHandler.handleDrop(providers: providers, into: appState)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Strictly ONE persistent AppKit CommandInputTextView per window — never destroyed
            // or recreated across tab switches, workspace switches, or TUI command handoffs.
            // Pane-height measurement is isolated inside this overlay so vertical window resizes
            // never invalidate the workspace/tab ForEach tree above.
            TerminalInputBarOverlay(
                bridge: inputBridge,
                config: appState.config,
                isOverlayActive: appState.isQuickSwitcherOpen
                    || appState.isUnstagedPopoverOpen
                    || appState.isDiffDrawerOpen
                    || appState.isTerminalSearchOpen
                    || appState.isShortcutCardOpen
            )
        }
        .onAppear {
            if appState.workspaces.isEmpty {
                inputBridge.clearActiveOwner()
            }
        }
        .onChange(of: appState.workspaces.isEmpty) { _, isEmpty in
            if isEmpty {
                inputBridge.clearActiveOwner()
            } else {
                isCanvasDropTargeted = false
            }
        }
        .onChange(of: appState.activeWorkspace?.id) { _, activeWorkspaceID in
            if activeWorkspaceID == nil {
                inputBridge.clearActiveOwner()
            }
        }
        .onChange(of: appState.activeWorkspace?.activeTabID) { _, _ in
            appState.closeTerminalSearch()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(TerminalConfigAdapter.backgroundColor(for: appState.config))
    }
}

@MainActor
private struct EmptyTerminalCanvasView: View {
    let recentWorkspaceURLs: [URL]
    let isDropTargeted: Bool
    let onOpenFolderPicker: () -> Void
    let onShowShortcuts: () -> Void
    let onOpenRecentWorkspace: (URL) -> Void

    @Environment(\.conchPalette) private var palette
    @Environment(\.openSettings) private var openSettings

    private var homePath: String {
        FileManager.default.homeDirectoryForCurrentUser.path
    }

    var body: some View {
        ZStack {
            palette.canvas

            VStack(alignment: .leading, spacing: 22) {
                headerLockup

                VStack(alignment: .leading, spacing: 8) {
                    Text("GET STARTED")
                        .font(.system(size: 10, weight: .medium))
                        .tracking(0.8)
                        .foregroundStyle(palette.textMuted)
                        .padding(.leading, 4)

                    launcherCard {
                        EmptyStateActionRow(
                            symbol: "folder.badge.plus",
                            title: "Open Workspace",
                            tokens: ["⌘", "O"],
                            action: onOpenFolderPicker
                        )
                        EmptyStateActionRow(
                            symbol: "keyboard",
                            title: "Keyboard Shortcuts",
                            tokens: ["⌘", "/"],
                            action: onShowShortcuts
                        )
                        EmptyStateActionRow(
                            symbol: "gearshape",
                            title: "Settings",
                            tokens: ["⌘", ","],
                            action: { openSettings() }
                        )
                    }
                }

                if !recentWorkspaceURLs.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("RECENT WORKSPACES")
                            .font(.system(size: 10, weight: .medium))
                            .tracking(0.8)
                            .foregroundStyle(palette.textMuted)
                            .padding(.leading, 4)

                        launcherCard {
                            ForEach(recentWorkspaceURLs, id: \.path) { url in
                                RecentWorkspaceRow(
                                    name: url.lastPathComponent,
                                    parentPath: WorkspaceMatcher.abbreviatedPath(
                                        url.deletingLastPathComponent().path,
                                        homePath: homePath
                                    ),
                                    action: { onOpenRecentWorkspace(url) }
                                )
                            }
                        }
                    }
                }
            }
            .frame(width: 420)
            .offset(y: -20)

            if isDropTargeted {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(palette.hairlineElevated, lineWidth: 1)
                    .padding(16)
                    .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }

    private var headerLockup: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 44, height: 44)

            VStack(alignment: .leading, spacing: 2) {
                Text("Conch")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(palette.textPrimary)

                Text("Drop a folder anywhere to open")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(palette.textMuted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private func launcherCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 2) {
            content()
        }
        .padding(4)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(palette.sidebar)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(palette.hairline, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

@MainActor
private struct EmptyStateActionRow: View {
    let symbol: String
    let title: String
    let tokens: [String]
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.conchPalette) private var palette

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(isHovered ? palette.textSecondary : palette.textMuted)
                    .frame(width: 16)

                Text(title)
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(palette.textPrimary)

                Spacer(minLength: 12)

                ShortcutKeycap(tokens: tokens)
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isHovered ? palette.hoverRow : .clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

@MainActor
private struct RecentWorkspaceRow: View {
    let name: String
    let parentPath: String
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.conchPalette) private var palette

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "folder")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(isHovered ? palette.textSecondary : palette.textMuted)
                    .frame(width: 16)

                Text(name)
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)

                Spacer(minLength: 12)

                Text(parentPath)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(palette.textMuted)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isHovered ? palette.hoverRow : .clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

@MainActor
private struct TerminalTabContainerView: View {
    let tab: TerminalTab
    let workspace: Workspace
    let isActive: Bool
    let appState: AppState
    let inputBridge: ActiveTerminalInputBridge
    let notificationCoordinator: NotificationCoordinator?

    private var reservedInputBarHeight: CGFloat {
        let activeBarHeight =
            isActive ? inputBridge.barHeight : TerminalInputDockLayout.restingReservedHeight
        return TerminalInputDockLayout.reservedBottomHeight(
            shouldShowInputBar: tab.focusedPane.wantsDockedInputBar,
            isActive: isActive,
            activeBarHeight: activeBarHeight
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            TerminalSplitContainerView(
                tab: tab,
                workspace: workspace,
                isTabActive: isActive,
                appState: appState,
                inputBridge: inputBridge,
                notificationCoordinator: notificationCoordinator
            )

            if reservedInputBarHeight > 0 {
                // Tab-level spacer reserves exact space beneath the tab's terminal surface(s)
                // for the window's single persistent TerminalInputBar (keeping inactive tabs pinned
                // at resting height for zero PTY SIGWINCH on tab switch).
                Color.clear
                    .frame(height: reservedInputBarHeight)
                    .allowsHitTesting(false)
            }
        }
    }
}

@MainActor
private struct TerminalInputBarOverlay: View {
    let bridge: ActiveTerminalInputBridge
    let config: ConchConfig
    let isOverlayActive: Bool

    @State private var paneHeight: CGFloat = 0

    private var popoverFont: Font {
        let clamped = min(13.0, max(11.5, ConchConfig.clampedFontSize(config.fontSize) - 0.5))
        return TerminalConfigAdapter.monospacedFont(for: config, size: CGFloat(clamped))
    }

    private var autocompleteLeadingInset: CGFloat {
        let base = TerminalConfigAdapter.windowPaddingX
        let width = bridge.prefixWidth
        guard width > 0 else { return base }
        return min(base + width + 8, 220)
    }

    private var showsAutocompletePopover: Bool {
        bridge.isVisible
            && !isOverlayActive
            && !bridge.isHistorySearchOpen
            && bridge.isAutocompleteVisible
            && !bridge.autocompleteItems.isEmpty
    }

    private var showsHistorySearchPopover: Bool {
        bridge.isVisible && !isOverlayActive && bridge.isHistorySearchOpen
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if showsHistorySearchPopover {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        bridge.onHistorySearchCancel?()
                    }
            }

            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 0)

                if showsAutocompletePopover {
                    AutocompletePopoverView(
                        items: bridge.autocompleteItems,
                        selectedIndex: bridge.autocompleteSelectedIndex,
                        font: popoverFont,
                        onAccept: { item in
                            bridge.onAcceptAutocompleteItem?(item)
                        }
                    )
                    .padding(.leading, autocompleteLeadingInset)
                    .padding(.bottom, 6)
                    .transition(.opacity)
                }

                if showsHistorySearchPopover {
                    HistorySearchPopoverView(
                        query: Binding(
                            get: { bridge.historySearchQuery },
                            set: { bridge.onHistorySearchQueryChange?($0) }
                        ),
                        scope: bridge.historySearchScope,
                        results: bridge.historySearchResults,
                        selectedIndex: bridge.historySearchSelectedIndex,
                        font: popoverFont,
                        focusRequest: bridge.historySearchFocusRequest,
                        onScopeChange: { bridge.onHistorySearchScopeChange?($0) },
                        onMoveUp: { bridge.onHistorySearchMoveUp?() },
                        onMoveDown: { bridge.onHistorySearchMoveDown?() },
                        onStepNext: { bridge.onHistorySearchStepNext?() },
                        onAccept: { bridge.onHistorySearchAccept?($0) },
                        onAcceptSelected: { bridge.onHistorySearchAcceptSelected?() },
                        onCancel: { bridge.onHistorySearchCancel?() }
                    )
                    .padding(.leading, TerminalConfigAdapter.windowPaddingX)
                    .padding(.trailing, TerminalConfigAdapter.windowPaddingX)
                    .padding(.bottom, 6)
                    .transition(.opacity)
                }

                TerminalInputBar(
                    bridge: bridge,
                    config: config,
                    availablePaneHeight: paneHeight > 0 ? paneHeight : nil
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear {
                        if abs(paneHeight - proxy.size.height) > 0.5 {
                            paneHeight = proxy.size.height
                        }
                    }
                    .onChange(of: proxy.size.height) { _, newHeight in
                        if abs(paneHeight - newHeight) > 0.5 {
                            paneHeight = newHeight
                        }
                    }
            }
            .allowsHitTesting(false)
        )
    }
}
