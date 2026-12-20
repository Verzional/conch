import AppKit
import SwiftUI

// MARK: - Launcher Navigation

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

// MARK: - Empty Terminal Canvas View

@MainActor
struct EmptyTerminalCanvasView: View {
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

// MARK: - Key Monitor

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

// MARK: - Launcher Row Subviews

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
