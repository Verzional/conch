import Foundation

/// Snapshot of environment-derived defaults applied once when `config.toml` is first materialized.
nonisolated struct FirstRunDefaults: Equatable, Sendable {
    var externalEditor: String
    var detectedAgentCLI: String?

    static func detect(
        isExecutable: (String) -> Bool = EnvironmentDetector.isInstalled
    ) -> FirstRunDefaults {
        FirstRunDefaults(
            externalEditor: EnvironmentDetector.detectExternalEditor(isExecutable: isExecutable),
            detectedAgentCLI: EnvironmentDetector.detectAgentCLI(isExecutable: isExecutable)
        )
    }
}

/// Locates developer executables (editors, AI agent CLIs) on the host. Stateless and thread-safe.
nonisolated enum EnvironmentDetector {
    static let externalEditorPriority = ["cursor", "zed", "code", "windsurf", "subl"]
    static let agentCLIPriority = ["claude", "codex", "gemini", "agy"]

    private static let bundleCLIs: [String: String] = [
        "code": "/Applications/Visual Studio Code.app/Contents/Resources/app/bin/code",
        "cursor": "/Applications/Cursor.app/Contents/Resources/app/bin/cursor",
        "zed": "/Applications/Zed.app/Contents/MacOS/cli",
        "subl": "/Applications/Sublime Text.app/Contents/SharedSupport/bin/subl",
        "windsurf": "/Applications/Windsurf.app/Contents/Resources/app/bin/windsurf",
    ]

    static func resolveExecutable(
        named name: String,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default
    ) -> URL? {
        if name.contains("/") {
            let expanded = (name as NSString).expandingTildeInPath
            return fileManager.isExecutableFile(atPath: expanded)
                ? URL(fileURLWithPath: expanded) : nil
        }

        var searchPaths = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            fileManager.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin").path,
        ]
        if let envPath = environment["PATH"] {
            searchPaths.append(
                contentsOf:
                    envPath
                    .split(separator: ":")
                    .map(String.init)
                    .filter { $0.hasPrefix("/") }
            )
        }

        for dir in searchPaths {
            let candidate = URL(fileURLWithPath: dir).appendingPathComponent(name).path
            if fileManager.isExecutableFile(atPath: candidate) {
                return URL(fileURLWithPath: candidate)
            }
        }

        if let bundled = bundleCLIs[name.lowercased()], fileManager.isExecutableFile(atPath: bundled) {
            return URL(fileURLWithPath: bundled)
        }
        return nil
    }

    static func isInstalled(_ name: String) -> Bool {
        resolveExecutable(named: name) != nil
    }

    /// First installed GUI editor in priority order (terminal editors like `nvim` are excluded because
    /// `ExternalEditorLauncher` spawns them without a TTY), or `""` so callers fall back to `NSWorkspace`.
    static func detectExternalEditor(isExecutable: (String) -> Bool) -> String {
        externalEditorPriority.first(where: isExecutable) ?? ""
    }

    static func detectAgentCLI(isExecutable: (String) -> Bool) -> String? {
        agentCLIPriority.first(where: isExecutable)
    }
}
