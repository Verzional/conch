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
    static func arguments(for location: FileLocation, editor: String) -> [String] {
        let normalized = URL(
            fileURLWithPath: editor.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        .lastPathComponent
        .lowercased()
        let path = location.url.path
        let pathWithLocation = location.displayPath

        switch normalized {
        case "code", "code-insiders", "cursor", "windsurf", "codium":
            return ["--goto", pathWithLocation]
        case "zed", "subl", "sublime_text", "fleet":
            return [pathWithLocation]
        case "nvim", "vim":
            if let line = location.line {
                return ["+\(line)", path]
            }
            return [path]
        default:
            return location.line != nil ? [pathWithLocation] : [path]
        }
    }

    static func open(_ location: FileLocation, editor: String) {
        let trimmedEditor = editor.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedEditor.isEmpty else {
            Task { @MainActor in
                NSWorkspace.shared.open(location.url)
            }
            return
        }

        let args = arguments(for: location, editor: trimmedEditor)
        Task.detached(priority: .userInitiated) {
            guard let executableURL = resolveExecutable(named: trimmedEditor) else {
                _ = await MainActor.run {
                    NSWorkspace.shared.open(location.url)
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
                _ = await MainActor.run {
                    NSWorkspace.shared.open(location.url)
                }
            }
        }
    }

    private static func resolveExecutable(named editor: String) -> URL? {
        let fm = FileManager.default
        if editor.contains("/") {
            let expanded = (editor as NSString).expandingTildeInPath
            return fm.isExecutableFile(atPath: expanded) ? URL(fileURLWithPath: expanded) : nil
        }

        var searchPaths = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin").path,
        ]
        if let envPath = ProcessInfo.processInfo.environment["PATH"] {
            searchPaths.append(contentsOf: envPath.split(separator: ":").map(String.init))
        }

        for dir in searchPaths {
            let candidate = URL(fileURLWithPath: dir).appendingPathComponent(editor).path
            if fm.isExecutableFile(atPath: candidate) {
                return URL(fileURLWithPath: candidate)
            }
        }

        let bundleCLIs: [String: String] = [
            "code": "/Applications/Visual Studio Code.app/Contents/Resources/app/bin/code",
            "cursor": "/Applications/Cursor.app/Contents/Resources/app/bin/cursor",
            "zed": "/Applications/Zed.app/Contents/MacOS/cli",
            "subl": "/Applications/Sublime Text.app/Contents/SharedSupport/bin/subl",
        ]
        if let bundled = bundleCLIs[editor.lowercased()], fm.isExecutableFile(atPath: bundled) {
            return URL(fileURLWithPath: bundled)
        }

        return nil
    }
}
