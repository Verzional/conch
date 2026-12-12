import Foundation

/// Zero-config bundled zsh integration for Conch `Shell` tabs.
///
/// Stages Conch's bundled `.zsh` bootstrap scripts into a temporary `ZDOTDIR` with the
/// dotfile names zsh expects (`.zshenv`, `.zprofile`, `.zshrc`, `conch-integration`) so
/// Xcode always bundles them reliably and the user's `$HOME` dotfiles are never modified.
enum ConchShellIntegration {
    private struct StagedFile {
        let resourceName: String
        let stagedName: String
    }

    private nonisolated static let stagedFiles: [StagedFile] = [
        StagedFile(resourceName: "conch-zshenv", stagedName: ".zshenv"),
        StagedFile(resourceName: "conch-zprofile", stagedName: ".zprofile"),
        StagedFile(resourceName: "conch-zshrc", stagedName: ".zshrc"),
        StagedFile(resourceName: "conch-integration", stagedName: "conch-integration"),
    ]

    private static var cachedStagedDirectory: URL?

    /// Returns custom environment variables to inject into `TerminalSurfaceOptions` for a tab.
    static func environmentVariables(
        tabKind: TerminalTab.Kind,
        initialCommand: String?,
        defaultShell: String?,
        ghosttyResourcesPath: String? = nil,
        userEnvironment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String: String] {
        guard tabKind == .shell, initialCommand == nil,
            isZshShell(defaultShell: defaultShell, userEnvironment: userEnvironment)
        else {
            return [:]
        }

        guard let stagedDirectory = defaultPreparedZshDirectory() else {
            return [:]
        }

        return environmentVariables(
            tabKind: tabKind,
            initialCommand: initialCommand,
            defaultShell: defaultShell,
            ghosttyResourcesPath: ghosttyResourcesPath,
            userEnvironment: userEnvironment,
            stagedDirectoryURL: stagedDirectory
        )
    }

    /// Pure, testable environment-variable builder for Conch's zsh bootstrap.
    nonisolated static func environmentVariables(
        tabKind: TerminalTab.Kind,
        initialCommand: String?,
        defaultShell: String?,
        ghosttyResourcesPath: String? = nil,
        userEnvironment: [String: String],
        stagedDirectoryURL: URL?
    ) -> [String: String] {
        guard tabKind == .shell,
            initialCommand == nil,
            isZshShell(defaultShell: defaultShell, userEnvironment: userEnvironment),
            let stagedDirectoryURL
        else {
            return [:]
        }

        var env: [String: String] = [
            "ZDOTDIR": stagedDirectoryURL.path,
            "CONCH_SHELL_INTEGRATION_DIR": stagedDirectoryURL.path,
        ]

        if let ghosttyResourcesPath = ghosttyResourcesPath?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !ghosttyResourcesPath.isEmpty
        {
            env["CONCH_GHOSTTY_RESOURCES_DIR"] = ghosttyResourcesPath
        }

        if let existingZdotdir = userEnvironment["ZDOTDIR"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !existingZdotdir.isEmpty,
            existingZdotdir != stagedDirectoryURL.path
        {
            env["CONCH_USER_ZDOTDIR"] = existingZdotdir
        }

        return env
    }

    /// Returns the launch command for `TerminalSurfaceOptions.command`.
    ///
    /// - When `initialCommand` is non-nil (e.g., `Agent` / `Server` preset tabs), wraps it in
    ///   `<resolvedShell> -lic <singleQuoted("<initialCommand>; exec <shellQuoted> -l")>` so
    ///   Finder-launched `/Applications/Conch.app` resolves Homebrew, nvm, and pnpm `PATH` entries
    ///   cleanly and hands off to a live interactive login shell when the command exits or fails.
    /// - For `Shell` tabs with no `initialCommand` running `zsh`, launches `<zsh> -l` directly
    ///   so macOS `/usr/bin/login` is bypassed (eliminating the `Last login:` flash) while still
    ///   running login startup (`/etc/zprofile`, `~/.zprofile`, `~/.zshrc`, `~/.zlogin`).
    nonisolated static func launchCommand(
        tabKind: TerminalTab.Kind,
        initialCommand: String?,
        defaultShell: String?,
        userEnvironment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String? {
        if let rawInitial = initialCommand?.trimmingCharacters(in: .whitespacesAndNewlines),
            !rawInitial.isEmpty
        {
            let effectiveShell = resolvedShellPath(
                defaultShell: defaultShell,
                userEnvironment: userEnvironment
            )
            let shellExecutable =
                effectiveShell.split(whereSeparator: \.isWhitespace).first.map(String.init)
                ?? "/bin/zsh"
            let wrappedCommand = "\(rawInitial); exec \(singleQuoted(shellExecutable)) -l"
            return "\(shellExecutable) -lic \(singleQuoted(wrappedCommand))"
        }

        guard tabKind == .shell,
            isZshShell(defaultShell: defaultShell, userEnvironment: userEnvironment)
        else {
            return defaultShell
        }

        let effectiveShell = resolvedShellPath(
            defaultShell: defaultShell,
            userEnvironment: userEnvironment
        )
        if effectiveShell.contains(where: \.isWhitespace) {
            return effectiveShell
        }
        return "\(effectiveShell) -l"
    }

    nonisolated static func singleQuoted(_ command: String) -> String {
        "'\(command.replacingOccurrences(of: "'", with: "'\\''"))'"
    }

    nonisolated static func isZshShell(
        defaultShell: String?,
        userEnvironment: [String: String]
    ) -> Bool {
        let effectiveShell = resolvedShellPath(
            defaultShell: defaultShell,
            userEnvironment: userEnvironment
        )
        let executableName = URL(fileURLWithPath: effectiveShell).lastPathComponent.lowercased()
        return executableName == "zsh"
    }

    private nonisolated static func resolvedShellPath(
        defaultShell: String?,
        userEnvironment: [String: String]
    ) -> String {
        if let configured = defaultShell?.trimmingCharacters(in: .whitespacesAndNewlines),
            !configured.isEmpty
        {
            return configured
        }
        if let envShell = userEnvironment["SHELL"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !envShell.isEmpty
        {
            return envShell
        }
        return "/bin/zsh"
    }

    /// Materializes bundled `.zsh` resources into a `ZDOTDIR` directory containing dotfiles.
    nonisolated static func prepareZshDirectory(
        bundle: Bundle = .main,
        stagingDirectory: URL,
        fileManager: FileManager = .default
    ) -> URL? {
        do {
            try fileManager.createDirectory(
                at: stagingDirectory,
                withIntermediateDirectories: true
            )

            for file in stagedFiles {
                guard let sourceURL = resourceURL(named: file.resourceName, in: bundle) else {
                    return nil
                }
                let data = try Data(contentsOf: sourceURL)
                let destinationURL = stagingDirectory.appendingPathComponent(
                    file.stagedName,
                    isDirectory: false
                )

                if let existingData = try? Data(contentsOf: destinationURL), existingData == data {
                    continue
                }
                try data.write(to: destinationURL, options: .atomic)
            }

            return stagingDirectory
        } catch {
            return nil
        }
    }

    private static func defaultPreparedZshDirectory() -> URL? {
        if let cachedStagedDirectory,
            FileManager.default.fileExists(
                atPath: cachedStagedDirectory.appendingPathComponent(".zshrc").path
            )
        {
            return cachedStagedDirectory
        }

        let stagingDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("com.Verzional.Conch", isDirectory: true)
            .appendingPathComponent("shell-integration", isDirectory: true)
            .appendingPathComponent("zsh", isDirectory: true)

        let prepared = prepareZshDirectory(bundle: .main, stagingDirectory: stagingDirectory)
        cachedStagedDirectory = prepared
        return prepared
    }

    private nonisolated static func resourceURL(named name: String, in bundle: Bundle) -> URL? {
        bundle.url(forResource: name, withExtension: "zsh", subdirectory: "ShellIntegration")
            ?? bundle.url(
                forResource: name,
                withExtension: "zsh",
                subdirectory: "Resources/ShellIntegration"
            )
            ?? bundle.url(forResource: name, withExtension: "zsh")
    }
}
