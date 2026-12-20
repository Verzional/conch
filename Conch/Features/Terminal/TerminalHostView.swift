import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct TerminalHostView: View {
    let appState: AppState
    var notificationCoordinator: NotificationCoordinator? = nil

    @State private var inputBridge = ActiveTerminalInputBridge()
    @State private var isCanvasDropTargeted = false

    private var isOverlayActive: Bool {
        appState.isQuickSwitcherOpen
            || appState.isUnstagedPopoverOpen
            || appState.isTerminalSearchOpen
            || appState.isShortcutCardOpen
    }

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
                        isOverlayActive: isOverlayActive,
                        onOpenFolderPicker: { appState.requestAddWorkspacePicker() },
                        onOpenHome: {
                            appState.addOrFocusWorkspace(
                                at: FileManager.default.homeDirectoryForCurrentUser
                            )
                        },
                        onShowShortcuts: { appState.toggleShortcutCard() },
                        onOpenRecentWorkspace: { url in appState.addOrFocusWorkspace(at: url) }
                    )
                    .onDrop(of: [.fileURL], isTargeted: $isCanvasDropTargeted) { providers in
                        FolderDropHandler.handleDrop(providers: providers) { folders in
                            for folder in folders {
                                appState.addOrFocusWorkspace(at: folder)
                            }
                        }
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
                isOverlayActive: isOverlayActive
            )
        }
        .onAppear {
            inputBridge.isOverlayActive = isOverlayActive
            if appState.workspaces.isEmpty {
                inputBridge.clearActiveOwner()
            }
        }
        .onChange(of: isOverlayActive) { _, overlayActive in
            if inputBridge.isOverlayActive != overlayActive {
                inputBridge.isOverlayActive = overlayActive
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

nonisolated enum EmptyLauncherNavigation {
    enum Item: Equatable, Hashable, Sendable {
        case openWorkspace
        case openHome
        case keyboardShortcuts
        case settings
        case recentWorkspace(URL)
    }

    static func items(recentWorkspaceURLs: [URL]) -> [Item] {
        var result: [Item] = [.openWorkspace]
        if recentWorkspaceURLs.isEmpty {
            result.append(.openHome)
        }
        result.append(.keyboardShortcuts)
        result.append(.settings)
        if !recentWorkspaceURLs.isEmpty {
            result.append(contentsOf: recentWorkspaceURLs.map(Item.recentWorkspace))
        }
        return result
    }

    static func moveSelection(current: Int?, count: Int, delta: Int) -> Int? {
        guard count > 0 else { return nil }
        guard let current else {
            return delta > 0 ? 0 : count - 1
        }
        let step = delta % count
        return (current + step + count) % count
    }

    static func clampedSelection(_ current: Int?, count: Int) -> Int? {
        guard let current, count > 0 else { return nil }
        return min(max(current, 0), count - 1)
    }
}

@MainActor
private struct EmptyTerminalCanvasView: View {
    let recentWorkspaceURLs: [URL]
    let isDropTargeted: Bool
    let isOverlayActive: Bool
    let onOpenFolderPicker: () -> Void
    let onOpenHome: () -> Void
    let onShowShortcuts: () -> Void
    let onOpenRecentWorkspace: (URL) -> Void

    @State private var selectedIndex: Int? = nil
    @Environment(\.conchPalette) private var palette
    @Environment(\.openSettings) private var openSettings

    private var homePath: String {
        FileManager.default.homeDirectoryForCurrentUser.path
    }

    private var navigationItems: [EmptyLauncherNavigation.Item] {
        EmptyLauncherNavigation.items(recentWorkspaceURLs: recentWorkspaceURLs)
    }

    var body: some View {
        let items = navigationItems
        let actionItems = items.enumerated().filter {
            if case .recentWorkspace = $0.element { return false }
            return true
        }
        let recentItems = items.enumerated().compactMap { index, item -> (Int, URL)? in
            if case .recentWorkspace(let url) = item { return (index, url) }
            return nil
        }

        ZStack {
            palette.canvas

            VStack(alignment: .leading, spacing: 18) {
                headerLockup

                palette.hairline.frame(height: 1)

                VStack(alignment: .leading, spacing: 4) {
                    Text("GET STARTED")
                        .font(.system(size: 10, weight: .medium))
                        .tracking(0.8)
                        .foregroundStyle(palette.textMuted)
                        .padding(.leading, 10)

                    VStack(spacing: 2) {
                        ForEach(actionItems, id: \.element) { index, item in
                            actionRow(for: item, isSelected: selectedIndex == index)
                        }
                    }
                }

                if recentItems.isEmpty {
                    Text("Drag a folder from Finder, or press ⌘K once workspaces are open")
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(palette.textMuted)
                        .padding(.leading, 10)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("RECENT WORKSPACES")
                            .font(.system(size: 10, weight: .medium))
                            .tracking(0.8)
                            .foregroundStyle(palette.textMuted)
                            .padding(.leading, 10)

                        VStack(spacing: 2) {
                            ForEach(recentItems, id: \.1.path) { index, url in
                                RecentWorkspaceRow(
                                    name: url.lastPathComponent,
                                    parentPath: PathDisplayFormatter.abbreviatedPath(
                                        url.deletingLastPathComponent().path,
                                        homePath: homePath
                                    ),
                                    isSelected: selectedIndex == index,
                                    onHoverChange: { hovering in
                                        if hovering { selectedIndex = nil }
                                    },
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
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(palette.activeRow.opacity(0.35))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(palette.hairlineElevated, lineWidth: 1)
                        )

                    HStack(spacing: 6) {
                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: 11.5, weight: .medium))
                        Text("Drop folder to open workspace")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(palette.textPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        Capsule(style: .continuous)
                            .fill(palette.elevated)
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(palette.hairlineElevated, lineWidth: 1)
                    )
                    .padding(.bottom, 20)
                }
                .padding(16)
                .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .background(
            EmptyLauncherKeyMonitor(
                isEnabled: !isOverlayActive,
                onMoveDown: {
                    selectedIndex = EmptyLauncherNavigation.moveSelection(
                        current: selectedIndex,
                        count: items.count,
                        delta: 1
                    )
                },
                onMoveUp: {
                    selectedIndex = EmptyLauncherNavigation.moveSelection(
                        current: selectedIndex,
                        count: items.count,
                        delta: -1
                    )
                },
                onActivate: {
                    guard let index = selectedIndex, items.indices.contains(index) else {
                        return false
                    }
                    activate(items[index])
                    return true
                },
                onEscape: {
                    guard selectedIndex != nil else { return false }
                    selectedIndex = nil
                    return true
                }
            )
            .allowsHitTesting(false)
        )
        .onChange(of: isOverlayActive) { _, active in
            if active {
                selectedIndex = nil
            }
        }
        .onChange(of: items.count) { _, newCount in
            selectedIndex = EmptyLauncherNavigation.clampedSelection(
                selectedIndex,
                count: newCount
            )
        }
    }

    @ViewBuilder
    private func actionRow(
        for item: EmptyLauncherNavigation.Item,
        isSelected: Bool
    ) -> some View {
        switch item {
        case .openWorkspace:
            EmptyStateActionRow(
                symbol: "folder.badge.plus",
                title: "Open Workspace",
                tokens: ["⌘", "O"],
                isSelected: isSelected,
                onHoverChange: { if $0 { selectedIndex = nil } },
                action: onOpenFolderPicker
            )
        case .openHome:
            EmptyStateActionRow(
                symbol: "house",
                title: "Open Home",
                trailingLabel: "~",
                isSelected: isSelected,
                onHoverChange: { if $0 { selectedIndex = nil } },
                action: onOpenHome
            )
        case .keyboardShortcuts:
            EmptyStateActionRow(
                symbol: "keyboard",
                title: "Keyboard Shortcuts",
                tokens: ["⌘", "/"],
                isSelected: isSelected,
                onHoverChange: { if $0 { selectedIndex = nil } },
                action: onShowShortcuts
            )
        case .settings:
            EmptyStateActionRow(
                symbol: "gearshape",
                title: "Settings",
                tokens: ["⌘", ","],
                isSelected: isSelected,
                onHoverChange: { if $0 { selectedIndex = nil } },
                action: { openSettings() }
            )
        case .recentWorkspace:
            EmptyView()
        }
    }

    private func activate(_ item: EmptyLauncherNavigation.Item) {
        switch item {
        case .openWorkspace:
            onOpenFolderPicker()
        case .openHome:
            onOpenHome()
        case .keyboardShortcuts:
            onShowShortcuts()
        case .settings:
            openSettings()
        case .recentWorkspace(let url):
            onOpenRecentWorkspace(url)
        }
    }

    private var headerLockup: some View {
        HStack(spacing: 12) {
            Image("ConchMark")
                .renderingMode(.template)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 34, height: 34)
                .foregroundStyle(palette.textPrimary.opacity(0.88))

            VStack(alignment: .leading, spacing: 2) {
                Text("Conch")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)

                Text("Drop any folder to start")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(palette.textMuted)
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

@MainActor
private struct EmptyLauncherKeyMonitor: NSViewRepresentable {
    let isEnabled: Bool
    let onMoveDown: () -> Void
    let onMoveUp: () -> Void
    let onActivate: () -> Bool
    let onEscape: () -> Bool

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        update(view)
        return view
    }

    func updateNSView(_ nsView: MonitorView, context: Context) {
        update(nsView)
    }

    private func update(_ view: MonitorView) {
        view.isEnabled = isEnabled
        view.onMoveDown = onMoveDown
        view.onMoveUp = onMoveUp
        view.onActivate = onActivate
        view.onEscape = onEscape
    }

    final class MonitorView: NSView {
        var isEnabled = true
        var onMoveDown: (() -> Void)?
        var onMoveUp: (() -> Void)?
        var onActivate: (() -> Bool)?
        var onEscape: (() -> Bool)?

        nonisolated(unsafe) private var keyDownMonitor: Any?

        deinit {
            if let monitor = keyDownMonitor {
                NSEvent.removeMonitor(monitor)
            }
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            if newWindow == nil {
                removeMonitor()
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil {
                installMonitorIfNeeded()
            } else {
                removeMonitor()
            }
        }

        private func installMonitorIfNeeded() {
            guard keyDownMonitor == nil, window != nil else { return }
            keyDownMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) {
                [weak self] event in
                let consumed = MainActor.assumeIsolated {
                    guard let self else { return false }
                    return self.handleKeyDown(event)
                }
                return consumed ? nil : event
            }
        }

        private func removeMonitor() {
            if let monitor = keyDownMonitor {
                NSEvent.removeMonitor(monitor)
                keyDownMonitor = nil
            }
        }

        private func handleKeyDown(_ event: NSEvent) -> Bool {
            guard isEnabled else { return false }
            guard let window = self.window, window.isKeyWindow, window.attachedSheet == nil else {
                return false
            }
            guard event.window == nil || event.window === window else { return false }
            guard event.modifierFlags.intersection([.command, .option, .shift, .control]).isEmpty
            else {
                return false
            }

            switch event.keyCode {
            case 125:
                onMoveDown?()
                return true
            case 126:
                onMoveUp?()
                return true
            case 36, 76:
                return onActivate?() ?? false
            case 53:
                return onEscape?() ?? false
            default:
                return false
            }
        }
    }
}

@MainActor
private struct EmptyStateActionRow: View {
    let symbol: String
    let title: String
    var tokens: [String] = []
    var trailingLabel: String? = nil
    var isSelected: Bool = false
    var onHoverChange: ((Bool) -> Void)? = nil
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.conchPalette) private var palette

    private var iconColor: Color {
        (isSelected || isHovered) ? palette.textPrimary : palette.textMuted
    }

    private var rowFill: Color {
        if isSelected {
            return palette.activeRow
        }
        return isHovered ? palette.hoverRow : .clear
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(iconColor)
                    .frame(width: 16)

                Text(title)
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(palette.textPrimary)

                Spacer(minLength: 12)

                if let trailingLabel {
                    Text(trailingLabel)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(palette.textMuted)
                } else if !tokens.isEmpty {
                    ShortcutKeycap(tokens: tokens)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(rowFill)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
            onHoverChange?(hovering)
        }
    }
}

@MainActor
private struct RecentWorkspaceRow: View {
    let name: String
    let parentPath: String
    var isSelected: Bool = false
    var onHoverChange: ((Bool) -> Void)? = nil
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.conchPalette) private var palette

    private var rowFill: Color {
        if isSelected {
            return palette.activeRow
        }
        return isHovered ? palette.hoverRow : .clear
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "folder")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle((isSelected || isHovered) ? palette.textPrimary : palette.textMuted)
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
            .padding(.horizontal, 10)
            .frame(height: 32)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(rowFill)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
            onHoverChange?(hovering)
        }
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
