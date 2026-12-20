import AppKit

/// Shared AppKit window classification helpers (LP-007).
@MainActor
enum WindowClassifier {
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
}
