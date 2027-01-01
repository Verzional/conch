import AppKit

/// Shared AppKit window classification helpers (LP-007).
@MainActor
enum WindowClassifier {
    nonisolated static let quickTerminalWindowIdentifier = "conch.quick-terminal"

    /// Returns `true` when `window` is Conch's SwiftUI Settings window, matching either
    /// SwiftUI's scene identifier or the Settings window titles.
    static func isSettingsWindow(_ window: NSWindow) -> Bool {
        isSettingsWindow(
            identifier: window.identifier?.rawValue,
            title: window.title
        )
    }

    nonisolated static func isSettingsWindow(identifier: String?, title: String) -> Bool {
        if let identifier, identifier.contains("Settings") {
            return true
        }
        return title == "Settings" || title == "Conch Settings"
    }

    /// Returns `true` when `window` is Conch's floating Drop-Down Quick Terminal panel.
    static func isQuickTerminalWindow(_ window: NSWindow) -> Bool {
        isQuickTerminalWindow(identifier: window.identifier?.rawValue)
    }

    nonisolated static func isQuickTerminalWindow(identifier: String?) -> Bool {
        identifier == quickTerminalWindowIdentifier
    }
}
