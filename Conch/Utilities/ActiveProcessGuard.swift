import AppKit
import Foundation

/// Identifies the scope of a destructive close/quit action that has active terminal processes.
nonisolated enum CloseGuardScope: Equatable, Sendable {
    case pane(tabName: String)
    case tab(tabName: String, activePaneCount: Int)
    case workspace(workspaceName: String, activeTabCount: Int)
    case window(activeProcessCount: Int)
    case application(activeProcessCount: Int, windowCount: Int)
}

/// Pure, testable alert copy for an active-process close/quit confirmation sheet.
nonisolated struct CloseGuardPrompt: Equatable, Sendable {
    let title: String
    let message: String
    let confirmButtonTitle: String
}

/// Pure policy factory and AppKit sheet presenter protecting running terminal processes
/// from accidental close/remove/quit actions.
enum ActiveProcessGuard {
    nonisolated static func prompt(for scope: CloseGuardScope) -> CloseGuardPrompt {
        switch scope {
        case .pane(let tabName):
            return CloseGuardPrompt(
                title: "Close split in \"\(tabName)\"?",
                message:
                    "A process is still running in this split. Closing it will terminate the running process.",
                confirmButtonTitle: "Close"
            )

        case .tab(let tabName, let activePaneCount):
            let message =
                activePaneCount <= 1
                ? "A process is still running in this tab. Closing it will terminate the running process."
                : "\(activePaneCount) processes are still running in this tab. Closing it will terminate them."
            return CloseGuardPrompt(
                title: "Close \"\(tabName)\"?",
                message: message,
                confirmButtonTitle: "Close"
            )

        case .workspace(let workspaceName, let activeTabCount):
            let message =
                activeTabCount <= 1
                ? "A tab in this workspace still has a running process. Removing the workspace will terminate it."
                : "\(activeTabCount) tabs in this workspace still have running processes. Removing the workspace will terminate them."
            return CloseGuardPrompt(
                title: "Remove \"\(workspaceName)\"?",
                message: message,
                confirmButtonTitle: "Remove"
            )

        case .window(let activeProcessCount):
            let message =
                activeProcessCount <= 1
                ? "A process is still running in this window. Closing it will terminate the running process."
                : "\(activeProcessCount) processes are still running in this window. Closing it will terminate them."
            return CloseGuardPrompt(
                title: "Close this window?",
                message: message,
                confirmButtonTitle: "Close"
            )

        case .application(let activeProcessCount, let windowCount):
            let message: String
            if activeProcessCount <= 1 {
                message =
                    "A process is still running. Quitting Conch will terminate the running process."
            } else if windowCount > 1 {
                message =
                    "\(activeProcessCount) processes are still running across \(windowCount) windows. Quitting Conch will terminate them."
            } else {
                message =
                    "\(activeProcessCount) processes are still running. Quitting Conch will terminate them."
            }
            return CloseGuardPrompt(
                title: "Quit Conch?",
                message: message,
                confirmButtonTitle: "Quit"
            )
        }
    }

    @MainActor
    static func confirm(
        _ scope: CloseGuardScope,
        window: NSWindow?,
        onConfirm: @escaping () -> Void,
        onCancel: (() -> Void)? = nil
    ) {
        let copy = prompt(for: scope)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = copy.title
        alert.informativeText = copy.message

        let confirmButton = alert.addButton(withTitle: copy.confirmButtonTitle)
        confirmButton.hasDestructiveAction = true

        let cancelButton = alert.addButton(withTitle: "Cancel")
        cancelButton.keyEquivalent = "\u{1b}"

        if let window, window.isVisible, !window.isMiniaturized {
            if !window.isKeyWindow {
                NSApp?.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
            }
            alert.beginSheetModal(for: window) { response in
                if response == .alertFirstButtonReturn {
                    onConfirm()
                } else {
                    onCancel?()
                }
            }
        } else {
            NSApp?.activate(ignoringOtherApps: true)
            let response = alert.runModal()
            if response == .alertFirstButtonReturn {
                onConfirm()
            } else {
                onCancel?()
            }
        }
    }
}
