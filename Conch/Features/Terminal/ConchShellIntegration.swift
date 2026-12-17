import Foundation

/// Zero-config bundled zsh integration for Conch zsh tabs (`Shell`, `Agent`, and `Server`).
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
        restoredScrollbackFilePath: String? = nil,
        dockedInputBar: Bool = true,
        dockedModeFilePath: String? = ConchShellIntegration.defaultDockedModeFileURL().path,
        userEnvironment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String: String] {
        guard isZshShell(defaultShell: defaultShell, userEnvironment: userEnvironment) else {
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
            restoredScrollbackFilePath: restoredScrollbackFilePath,
            dockedInputBar: dockedInputBar,
            dockedModeFilePath: dockedModeFilePath,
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
        restoredScrollbackFilePath: String? = nil,
        dockedInputBar: Bool = true,
        dockedModeFilePath: String? = nil,
        userEnvironment: [String: String],
        stagedDirectoryURL: URL?
    ) -> [String: String] {
        _ = tabKind
        guard isZshShell(defaultShell: defaultShell, userEnvironment: userEnvironment),
            let stagedDirectoryURL
        else {
            return [:]
        }

        var env: [String: String] = [
            "ZDOTDIR": stagedDirectoryURL.path,
            "CONCH_SHELL_INTEGRATION_DIR": stagedDirectoryURL.path,
            "CONCH_DOCKED_INPUT": dockedInputBar ? "1" : "0",
        ]

        if let dockedModeFilePath = dockedModeFilePath?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !dockedModeFilePath.isEmpty
        {
            env["CONCH_DOCKED_MODE_FILE"] = dockedModeFilePath
        }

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

        if let rawInitial = initialCommand?.trimmingCharacters(in: .whitespacesAndNewlines),
            !rawInitial.isEmpty
        {
            env["CONCH_INITIAL_COMMAND"] = rawInitial
        }

        if let scrollbackPath = restoredScrollbackFilePath?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !scrollbackPath.isEmpty
        {
            env["CONCH_RESTORE_SCROLLBACK_FILE"] = scrollbackPath
        }

        return env
    }

    /// Shared live mode file read by every Conch zsh `precmd` (`1` = docked input bar, `0` = classic).
    nonisolated static func defaultDockedModeFileURL(fileManager: FileManager = .default) -> URL {
        fileManager.temporaryDirectory
            .appendingPathComponent("com.Verzional.Conch", isDirectory: true)
            .appendingPathComponent("shell-integration", isDirectory: true)
            .appendingPathComponent("docked-mode", isDirectory: false)
    }

    /// Atomically writes the live docked/classic mode so running shells switch on their next `precmd`.
    nonisolated static func syncDockedModeFile(
        enabled: Bool,
        url: URL? = nil,
        fileManager: FileManager = .default
    ) {
        let target = url ?? defaultDockedModeFileURL(fileManager: fileManager)
        let payload = Data((enabled ? "1\n" : "0\n").utf8)
        if let existing = try? Data(contentsOf: target), existing == payload { return }
        do {
            try fileManager.createDirectory(
                at: target.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try payload.write(to: target, options: .atomic)
        } catch {
            // Shells fall back to `CONCH_DOCKED_INPUT` when the mode file is unavailable.
        }
    }

    nonisolated static func defaultScrollbackRestoreDirectory(
        fileManager: FileManager = .default
    ) -> URL {
        fileManager.temporaryDirectory
            .appendingPathComponent("com.Verzional.Conch", isDirectory: true)
            .appendingPathComponent("scrollback-restore", isDirectory: true)
    }

    /// Stages a tab's persisted ANSI scrollback into a one-shot temp file consumed and deleted
    /// by `conch-integration.zsh` during initial shell boot.
    nonisolated static func stageRestoredScrollback(
        _ content: String,
        for tabID: UUID,
        stagingDirectory: URL? = nil,
        fileManager: FileManager = .default
    ) -> URL? {
        guard !content.isEmpty else { return nil }
        let directory =
            stagingDirectory ?? defaultScrollbackRestoreDirectory(fileManager: fileManager)
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            let fileURL = directory.appendingPathComponent("\(tabID.uuidString).ansi", isDirectory: false)
            try content.write(to: fileURL, atomically: true, encoding: .utf8)
            return fileURL
        } catch {
            return nil
        }
    }

    /// Removes any unconsumed `scrollback-restore/*.ansi` temp files (for example when Conch
    /// terminates before an inactive restored tab finishes booting its shell).
    nonisolated static func cleanupStagedScrollbacks(
        stagingDirectory: URL? = nil,
        fileManager: FileManager = .default
    ) {
        let directory =
            stagingDirectory ?? defaultScrollbackRestoreDirectory(fileManager: fileManager)
        guard
            let entries = try? fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: []
            )
        else {
            return
        }
        for url in entries where url.pathExtension == "ansi" {
            try? fileManager.removeItem(at: url)
        }
    }

    /// Returns the launch command for `TerminalSurfaceOptions.command`.
    ///
    /// - For all zsh tabs (`Shell`, `Agent`, `Server`, with or without `initialCommand`),
    ///   launches `<zsh> -l` directly so macOS `/usr/bin/login` is bypassed (eliminating the
    ///   `Last login:` flash) while booting through Conch's staged `ZDOTDIR`, sourcing the
    ///   user's real `~/.zprofile` and `~/.zshrc`, and running any one-shot
    ///   `CONCH_INITIAL_COMMAND` before landing cleanly in Conch's docked prompt.
    /// - For non-zsh shells with a non-empty `initialCommand`, wraps it in
    ///   `<resolvedShell> -lic <singleQuoted("<initialCommand>; exec <shellQuoted> -l")>` so
    ///   login `PATH` entries resolve cleanly and the tab drops into a live interactive shell
    ///   when the command exits or fails.
    nonisolated static func launchCommand(
        tabKind: TerminalTab.Kind,
        initialCommand: String?,
        defaultShell: String?,
        userEnvironment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String? {
        _ = tabKind
        if isZshShell(defaultShell: defaultShell, userEnvironment: userEnvironment) {
            let effectiveShell = resolvedShellPath(
                defaultShell: defaultShell,
                userEnvironment: userEnvironment
            )
            if effectiveShell.contains(where: \.isWhitespace) {
                return effectiveShell
            }
            return "\(effectiveShell) -l"
        }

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

        return defaultShell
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
