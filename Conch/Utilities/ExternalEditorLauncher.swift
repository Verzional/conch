import AppKit
import Foundation

nonisolated struct FileLocation: Equatable, Sendable {
    let url: URL
    let line: Int?
    let column: Int?

    var displayPath: String {
        var text = url.path
        if let line {
            text += ":\(line)"
            if let column {
                text += ":\(column)"
            }
        }
        return text
    }
}

/// Launches resolved local files in the user's configured external editor (fallback until Phase 5's MiniEditorDrawer).
nonisolated enum ExternalEditorLauncher {
    private static let headlessTerminalEditors: Set<String> = [
        "nvim", "vim", "vi", "nano", "emacs",
    ]

    private static let unsafeFallbackExtensions: Set<String> = [
        "app",
        "command",
        "tool",
        "pkg",
        "dmg",
        "workflow",
        "action",
        "scpt",
        "applescript",
        "terminal",
    ]

    static func arguments(for location: FileLocation, editor: String) -> [String] {
        let normalized = normalizedEditorName(editor)
        let path = location.url.path
        let pathWithLocation = location.displayPath

        switch normalized {
        case "code", "code-insiders", "cursor", "windsurf", "codium":
            if location.line != nil {
                return ["--goto", pathWithLocation]
            }
            return [path]
        case "zed", "subl", "sublime_text", "fleet":
            return [location.line != nil ? pathWithLocation : path]
        case "nvim", "vim":
            if let line = location.line {
                return ["+\(line)", "--", path]
            }
            return ["--", path]
        default:
            return [location.line != nil ? pathWithLocation : path]
        }
    }

    static func isHeadlessTerminalEditor(_ editor: String) -> Bool {
        headlessTerminalEditors.contains(normalizedEditorName(editor))
    }

    static func isSafeForFallbackWorkspaceOpen(_ url: URL) -> Bool {
        guard url.isFileURL, url.path.hasPrefix("/") else { return false }

        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        if unsafeFallbackExtensions.contains(url.pathExtension.lowercased())
            || unsafeFallbackExtensions.contains(resolved.pathExtension.lowercased())
        {
            return false
        }

        guard
            let values = try? resolved.resourceValues(
                forKeys: [.isPackageKey, .isApplicationKey, .isDirectoryKey, .isExecutableKey]
            )
        else {
            return false
        }

        if values.isPackage == true
            || values.isApplication == true
            || values.isDirectory == true
            || values.isExecutable == true
        {
            return false
        }
        return true
    }

    static func open(_ location: FileLocation, editor: String) {
        guard location.url.isFileURL, location.url.path.hasPrefix("/") else { return }

        let trimmedEditor = editor.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedEditor.isEmpty, !isHeadlessTerminalEditor(trimmedEditor) else {
            Task { @MainActor in
                openFallbackSafely(location.url)
            }
            return
        }

        let args = arguments(for: location, editor: trimmedEditor)
        Task.detached(priority: .userInitiated) {
            guard let executableURL = EnvironmentDetector.resolveExecutable(named: trimmedEditor) else {
                await MainActor.run {
                    openFallbackSafely(location.url)
                }
                return
            }

            let process = Process()
            process.executableURL = executableURL
            process.arguments = args
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
            } catch {
                await MainActor.run {
                    openFallbackSafely(location.url)
                }
            }
        }
    }

    private static func normalizedEditorName(_ editor: String) -> String {
        URL(fileURLWithPath: editor.trimmingCharacters(in: .whitespacesAndNewlines))
            .lastPathComponent
            .lowercased()
    }

    @MainActor
    private static func openFallbackSafely(_ url: URL) {
        if isSafeForFallbackWorkspaceOpen(url) {
            NSWorkspace.shared.open(url)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}
