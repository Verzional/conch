import Foundation

// MARK: - Context Menu Model

nonisolated enum TerminalContextMenuAction: Equatable, Sendable {
    case copy
    case paste
    case clearScreenAndScrollback
    case find
    case splitRight
    case splitDown
    case movePaneToNewTab
    case close
}

nonisolated enum TerminalContextMenuItem: Equatable, Sendable {
    case action(title: String, action: TerminalContextMenuAction, isEnabled: Bool)
    case separator
}

nonisolated struct TerminalContextMenuState: Equatable, Sendable {
    let hasSelection: Bool
    let hasPasteboardText: Bool
    let isSplit: Bool
    let canMovePaneToNewTab: Bool

    init(
        hasSelection: Bool,
        hasPasteboardText: Bool,
        isSplit: Bool,
        canMovePaneToNewTab: Bool? = nil
    ) {
        self.hasSelection = hasSelection
        self.hasPasteboardText = hasPasteboardText
        self.isSplit = isSplit
        self.canMovePaneToNewTab = canMovePaneToNewTab ?? isSplit
    }
}

/// Pure specification for `ConchTerminalView`'s native AppKit right-click context menu.
nonisolated enum TerminalContextMenuBuilder {
    static func items(for state: TerminalContextMenuState) -> [TerminalContextMenuItem] {
        var result: [TerminalContextMenuItem] = [
            .action(title: "Copy", action: .copy, isEnabled: state.hasSelection),
            .action(title: "Paste", action: .paste, isEnabled: state.hasPasteboardText),
            .separator,
            .action(
                title: "Clear Screen & Scrollback",
                action: .clearScreenAndScrollback,
                isEnabled: true
            ),
            .action(title: "Find…", action: .find, isEnabled: true),
            .separator,
            .action(title: "Split Right", action: .splitRight, isEnabled: true),
            .action(title: "Split Down", action: .splitDown, isEnabled: true),
        ]
        if state.isSplit && state.canMovePaneToNewTab {
            result.append(
                .action(
                    title: "Move Pane to New Tab",
                    action: .movePaneToNewTab,
                    isEnabled: true
                )
            )
        }
        result.append(
            .action(
                title: state.isSplit ? "Close Split" : "Close Tab",
                action: .close,
                isEnabled: true
            )
        )
        return result
    }

    /// Standard macOS terminal convention: forward right-click to mouse-capturing TUIs
    /// (`vim`, `tmux`, `htop`) unless the user holds `Shift` to bypass capture.
    static func shouldPresentContextMenu(
        isMouseCaptured: Bool,
        isShiftHeld: Bool
    ) -> Bool {
        !isMouseCaptured || isShiftHeld
    }
}
