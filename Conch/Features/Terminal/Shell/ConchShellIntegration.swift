import Darwin
import Foundation
import GhosttyTerminal

// MARK: - Shell Integration

/// Zero-config bundled shell integration for Conch tabs (`Shell`, `Agent`, and `Server`).
///
/// Supports first-class integration for `zsh`, `bash` (3.2 & 5.x), and `fish`, staging bundled
/// bootstrap scripts into `~/Library/Caches/com.Verzional.Conch/shell-integration/<shell>/` so
/// Xcode always bundles them reliably and the user's `$HOME` dotfiles are never modified.
enum ConchShellIntegration {
    private struct StagedFile {
        let resourceName: String
        let resourceExtension: String
        let stagedRelativePath: String
    }

    private nonisolated static let zshStagedFiles: [StagedFile] = [
        StagedFile(resourceName: "conch-zshenv", resourceExtension: "zsh", stagedRelativePath: ".zshenv"),
        StagedFile(resourceName: "conch-zprofile", resourceExtension: "zsh", stagedRelativePath: ".zprofile"),
        StagedFile(resourceName: "conch-zshrc", resourceExtension: "zsh", stagedRelativePath: ".zshrc"),
        StagedFile(
            resourceName: "conch-integration", resourceExtension: "zsh", stagedRelativePath: "conch-integration"),
    ]

    private nonisolated static let bashStagedFiles: [StagedFile] = [
        StagedFile(resourceName: "conch-bashrc", resourceExtension: "bash", stagedRelativePath: ".bashrc"),
        StagedFile(
            resourceName: "conch-integration", resourceExtension: "bash", stagedRelativePath: "conch-integration"),
    ]

    private nonisolated static let fishStagedFiles: [StagedFile] = [
        StagedFile(
            resourceName: "conch-integration",
            resourceExtension: "fish",
            stagedRelativePath: "fish/vendor_conf.d/conch-integration.fish"
        )
    ]

    private static var cachedStagedZshDirectory: URL?
    private static var cachedStagedBashDirectory: URL?
    private static var cachedStagedFishDirectory: URL?

    // MARK: - Shell Classification

    nonisolated static func classify(
        defaultShell: String?,
        userEnvironment: [String: String] = ProcessInfo.processInfo.environment
    ) -> SupportedShell {
        let effectiveShell = resolvedShellPath(
            defaultShell: defaultShell,
            userEnvironment: userEnvironment
        )
        return SupportedShell.classify(effectiveShell)
    }

    /// Returns `true` only when `defaultShell` is a supported shell AND its bundled integration
    /// scripts were successfully staged from `bundle` to disk.
    static func isIntegrationAvailable(
        defaultShell: String?,
        userEnvironment: [String: String] = ProcessInfo.processInfo.environment,
        bundle: Bundle = .main
    ) -> Bool {
        preparedStagingDirectory(
            defaultShell: defaultShell,
            userEnvironment: userEnvironment,
            bundle: bundle
        ) != nil
    }

    /// Stages (or returns the cached staging directory for) the resolved shell if supported.
    static func preparedStagingDirectory(
        defaultShell: String?,
        userEnvironment: [String: String] = ProcessInfo.processInfo.environment,
        bundle: Bundle = .main
    ) -> URL? {
        let shell = classify(defaultShell: defaultShell, userEnvironment: userEnvironment)
        guard shell.supportsIntegration else { return nil }
        return defaultPreparedDirectory(for: shell, bundle: bundle)
    }

    // MARK: - Environment Variables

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
        let shell = classify(defaultShell: defaultShell, userEnvironment: userEnvironment)
        guard shell.supportsIntegration else {
            return [:]
        }

        guard let stagedDirectory = defaultPreparedDirectory(for: shell) else {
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

    /// Pure, testable environment-variable builder for Conch's shell integration.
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
        let shell = classify(defaultShell: defaultShell, userEnvironment: userEnvironment)
        guard shell.supportsIntegration, let stagedDirectoryURL else {
            return [:]
        }

        var env: [String: String] = [
            "CONCH_DOCKED_INPUT": dockedInputBar ? "1" : "0"
        ]

        switch shell {
        case .zsh:
            env["ZDOTDIR"] = stagedDirectoryURL.path
            env["CONCH_SHELL_INTEGRATION_DIR"] = stagedDirectoryURL.path
            if let existingZdotdir = userEnvironment["ZDOTDIR"]?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                !existingZdotdir.isEmpty,
                existingZdotdir != stagedDirectoryURL.path
            {
                env["CONCH_USER_ZDOTDIR"] = existingZdotdir
            }

        case .bash:
            env["CONCH_SHELL_INTEGRATION_DIR"] = stagedDirectoryURL.path
            env["BASH_SILENCE_DEPRECATION_WARNING"] = "1"

        case .fish:
            env["CONCH_FISH_XDG_DIR"] = stagedDirectoryURL.path
            let existingXdg = userEnvironment["XDG_DATA_DIRS"]?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let existingXdg, !existingXdg.isEmpty {
                let parts = existingXdg.split(separator: ":").map(String.init)
                if parts.first == stagedDirectoryURL.path {
                    env["XDG_DATA_DIRS"] = existingXdg
                } else {
                    env["XDG_DATA_DIRS"] = "\(stagedDirectoryURL.path):\(existingXdg)"
                }
            } else {
                env["XDG_DATA_DIRS"] = "\(stagedDirectoryURL.path):/usr/local/share:/usr/share"
            }

        case .unsupported:
            return [:]
        }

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

        if let rawInitial = initialCommand?.trimmingCharacters(in: .whitespacesAndNewlines),
            !rawInitial.isEmpty
        {
            env["CONCH_INITIAL_COMMAND"] = rawInitial
        } else {
            env["CONCH_INITIAL_COMMAND"] = ""
        }

        if let scrollbackPath = restoredScrollbackFilePath?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !scrollbackPath.isEmpty
        {
            env["CONCH_RESTORE_SCROLLBACK_FILE"] = scrollbackPath
        } else {
            env["CONCH_RESTORE_SCROLLBACK_FILE"] = ""
        }

        return env
    }

    // MARK: - Live Docked Mode File

    nonisolated static func baseCacheDirectory(fileManager: FileManager = .default) -> URL {
        let cachesRoot =
            fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches", isDirectory: true)
        return cachesRoot.appendingPathComponent("com.Verzional.Conch", isDirectory: true)
    }

    /// Shared live mode file read by every Conch shell hook (`1` = docked input bar, `0` = classic).
    nonisolated static func defaultDockedModeFileURL(fileManager: FileManager = .default) -> URL {
        baseCacheDirectory(fileManager: fileManager)
            .appendingPathComponent("shell-integration", isDirectory: true)
            .appendingPathComponent("docked-mode", isDirectory: false)
    }

    /// Atomically writes the live docked/classic mode so running shells switch on their next prompt.
    nonisolated static func syncDockedModeFile(
        enabled: Bool,
        url: URL? = nil,
        fileManager: FileManager = .default
    ) {
        let target = url ?? defaultDockedModeFileURL(fileManager: fileManager)
        let payload = Data((enabled ? "1\n" : "0\n").utf8)
        do {
            try ensurePrivateDirectoryHierarchy(
                to: target.deletingLastPathComponent(),
                fileManager: fileManager
            )
            if !isSymbolicLink(atPath: target.path),
                let existing = try? Data(contentsOf: target),
                existing == payload
            {
                try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
                return
            }
            try writePrivateFile(payload, to: target, fileManager: fileManager)
        } catch {
            // Shells fall back to `CONCH_DOCKED_INPUT` when the mode file is unavailable.
        }
    }

    // MARK: - Scrollback Restore Staging

    nonisolated static func defaultScrollbackRestoreDirectory(
        fileManager: FileManager = .default
    ) -> URL {
        baseCacheDirectory(fileManager: fileManager)
            .appendingPathComponent("scrollback-restore", isDirectory: true)
    }

    /// Stages a tab's persisted ANSI scrollback into a one-shot temp file consumed and deleted
    /// by Conch's shell integration during initial shell boot.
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
            try ensurePrivateDirectoryHierarchy(to: directory, fileManager: fileManager)
            let fileURL = directory.appendingPathComponent("\(tabID.uuidString).ansi", isDirectory: false)
            try writePrivateFile(Data(content.utf8), to: fileURL, fileManager: fileManager)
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

    /// Removes temporary files staged by `GhosttyTerminal` for drag-and-drop / pasteboard handoffs.
    static func cleanupTemporaryFileStaging() {
        TerminalFileStaging.removeAllFiles()
    }

    // MARK: - Launch Command

    /// Returns the launch command for `TerminalSurfaceOptions.command`.
    ///
    /// - `.zsh`: `<zsh> -l` (boots through Conch's staged `ZDOTDIR`).
    /// - `.bash`: `/bin/sh -c 'exec <bash> --rcfile <stagedBashrcPath> -i'` so `libghostty`'s
    ///   macOS `exec -l` wrapper does not prepend `-` to `bash`'s `argv[0]` (which otherwise makes
    ///   Bash enter login-shell mode and silently ignore `--rcfile`).
    /// - `.fish`: `<fish> -l` (loads Conch's `vendor_conf.d/conch-integration.fish` via `XDG_DATA_DIRS`).
    /// - `.unsupported` (or `useShellIntegration == false` when staging failed): raw `defaultShell`
    ///   (or `<shell> -lic '<cmd>; exec <shell> -l'` when `initialCommand` is present).
    nonisolated static func launchCommand(
        tabKind: TerminalTab.Kind,
        initialCommand: String?,
        defaultShell: String?,
        userEnvironment: [String: String] = ProcessInfo.processInfo.environment,
        bashRcFilePath: String? = nil,
        useShellIntegration: Bool = true
    ) -> String? {
        _ = tabKind
        let shell = classify(defaultShell: defaultShell, userEnvironment: userEnvironment)
        let effectiveShell = resolvedShellPath(
            defaultShell: defaultShell,
            userEnvironment: userEnvironment
        )

        guard useShellIntegration else {
            return fallbackLaunchCommand(
                initialCommand: initialCommand,
                defaultShell: defaultShell,
                effectiveShell: effectiveShell
            )
        }

        let (executable, arguments) = SupportedShell.splitExecutableAndArguments(effectiveShell)

        switch shell {
        case .zsh, .fish:
            if let arguments {
                return "\(shellToken(executable)) \(arguments)"
            }
            return "\(shellToken(executable)) -l"

        case .bash:
            if let arguments {
                return "\(shellToken(executable)) \(arguments)"
            }
            let rcPath =
                bashRcFilePath
                ?? defaultStagingDirectory(for: .bash)
                .appendingPathComponent(".bashrc", isDirectory: false)
                .path
            let bashInvocation = "\(shellToken(executable)) --rcfile \(shellToken(rcPath)) -i"
            return "/bin/sh -c \(singleQuoted("exec \(bashInvocation)"))"

        case .unsupported:
            return fallbackLaunchCommand(
                initialCommand: initialCommand,
                defaultShell: defaultShell,
                effectiveShell: effectiveShell
            )
        }
    }

    private nonisolated static func fallbackLaunchCommand(
        initialCommand: String?,
        defaultShell: String?,
        effectiveShell: String
    ) -> String? {
        let (executable, arguments) = SupportedShell.splitExecutableAndArguments(effectiveShell)
        let shellExecutable = executable.isEmpty ? "/bin/zsh" : executable

        if let rawInitial = initialCommand?.trimmingCharacters(in: .whitespacesAndNewlines),
            !rawInitial.isEmpty
        {
            let wrappedCommand = "\(rawInitial)\nexec \(shellToken(shellExecutable)) -l"
            return "\(shellToken(shellExecutable)) -lic \(singleQuoted(wrappedCommand))"
        }
        guard let configured = defaultShell?.trimmingCharacters(in: .whitespacesAndNewlines),
            !configured.isEmpty
        else {
            return defaultShell
        }
        if let arguments {
            return "\(shellToken(shellExecutable)) \(arguments)"
        }
        return shellToken(shellExecutable)
    }

    nonisolated static func shellToken(_ argument: String) -> String {
        guard !argument.isEmpty else { return "''" }
        let isSimple = argument.utf8.allSatisfy { byte in
            switch byte {
            case UInt8(ascii: "a")...UInt8(ascii: "z"),
                UInt8(ascii: "A")...UInt8(ascii: "Z"),
                UInt8(ascii: "0")...UInt8(ascii: "9"),
                UInt8(ascii: "/"), UInt8(ascii: "."), UInt8(ascii: "_"),
                UInt8(ascii: "-"), UInt8(ascii: "+"), UInt8(ascii: ":"),
                UInt8(ascii: "@"), UInt8(ascii: ","):
                true
            default:
                false
            }
        }
        return isSimple ? argument : singleQuoted(argument)
    }

    nonisolated static func singleQuoted(_ command: String) -> String {
        "'\(command.replacingOccurrences(of: "'", with: "'\\''"))'"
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

    // MARK: - Bundled Script Staging

    nonisolated static func defaultStagingDirectory(
        for shell: SupportedShell,
        fileManager: FileManager = .default
    ) -> URL {
        baseCacheDirectory(fileManager: fileManager)
            .appendingPathComponent("shell-integration", isDirectory: true)
            .appendingPathComponent(shell.rawValue, isDirectory: true)
    }

    /// Materializes bundled `.zsh` resources into a `ZDOTDIR` directory containing dotfiles.
    nonisolated static func prepareZshDirectory(
        bundle: Bundle = .main,
        stagingDirectory: URL,
        fileManager: FileManager = .default
    ) -> URL? {
        stageFiles(
            zshStagedFiles,
            bundle: bundle,
            stagingDirectory: stagingDirectory,
            fileManager: fileManager
        )
    }

    /// Materializes bundled `.bash` resources (`.bashrc` + `conch-integration`) into a staging directory.
    nonisolated static func prepareBashDirectory(
        bundle: Bundle = .main,
        stagingDirectory: URL,
        fileManager: FileManager = .default
    ) -> URL? {
        stageFiles(
            bashStagedFiles,
            bundle: bundle,
            stagingDirectory: stagingDirectory,
            fileManager: fileManager
        )
    }

    /// Materializes bundled `.fish` resource into `<stagingDirectory>/fish/vendor_conf.d/conch-integration.fish`.
    nonisolated static func prepareFishDirectory(
        bundle: Bundle = .main,
        stagingDirectory: URL,
        fileManager: FileManager = .default
    ) -> URL? {
        stageFiles(
            fishStagedFiles,
            bundle: bundle,
            stagingDirectory: stagingDirectory,
            fileManager: fileManager
        )
    }

    private nonisolated static func stageFiles(
        _ files: [StagedFile],
        bundle: Bundle,
        stagingDirectory: URL,
        fileManager: FileManager
    ) -> URL? {
        do {
            try ensurePrivateDirectoryHierarchy(to: stagingDirectory, fileManager: fileManager)

            for file in files {
                guard
                    let sourceURL = resourceURL(
                        named: file.resourceName,
                        extension: file.resourceExtension,
                        in: bundle
                    )
                else {
                    return nil
                }
                let data = try Data(contentsOf: sourceURL)
                let destinationURL = stagingDirectory.appendingPathComponent(
                    file.stagedRelativePath,
                    isDirectory: false
                )
                try ensurePrivateDirectoryHierarchy(
                    to: destinationURL.deletingLastPathComponent(),
                    fileManager: fileManager
                )

                if !isSymbolicLink(atPath: destinationURL.path),
                    let existingData = try? Data(contentsOf: destinationURL),
                    existingData == data
                {
                    try? fileManager.setAttributes(
                        [.posixPermissions: 0o600],
                        ofItemAtPath: destinationURL.path
                    )
                    continue
                }
                try writePrivateFile(data, to: destinationURL, fileManager: fileManager)
            }

            return stagingDirectory
        } catch {
            return nil
        }
    }

    private nonisolated static func ensurePrivateDirectoryHierarchy(
        to directory: URL,
        fileManager: FileManager
    ) throws {
        let base = baseCacheDirectory(fileManager: fileManager).standardizedFileURL
        let target = directory.standardizedFileURL
        let basePath = base.path
        let targetPath = target.path

        if targetPath == basePath || targetPath.hasPrefix(basePath + "/") {
            try ensurePrivateDirectory(base, fileManager: fileManager)
            if targetPath != basePath {
                let relative = String(targetPath.dropFirst(basePath.count + 1))
                var current = base
                for component in relative.split(separator: "/") {
                    current = current.appendingPathComponent(String(component), isDirectory: true)
                    try ensurePrivateDirectory(current, fileManager: fileManager)
                }
            }
        } else {
            try ensurePrivateDirectory(target, fileManager: fileManager)
        }
    }

    private nonisolated static func ensurePrivateDirectory(
        _ directory: URL,
        fileManager: FileManager
    ) throws {
        if isSymbolicLink(atPath: directory.path) {
            throw CocoaError(.fileWriteNoPermission)
        }
        try fileManager.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        if isSymbolicLink(atPath: directory.path) {
            throw CocoaError(.fileWriteNoPermission)
        }
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
    }

    private nonisolated static func isSymbolicLink(atPath path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFLNK
    }

    private nonisolated static func writePrivateFile(
        _ data: Data,
        to destinationURL: URL,
        fileManager: FileManager
    ) throws {
        if isSymbolicLink(atPath: destinationURL.path) {
            try fileManager.removeItem(at: destinationURL)
        }
        try data.write(to: destinationURL, options: .atomic)
        try fileManager.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: destinationURL.path
        )
    }

    private static func defaultPreparedDirectory(
        for shell: SupportedShell,
        bundle: Bundle = .main
    ) -> URL? {
        let isMainBundle = (bundle == .main)
        switch shell {
        case .zsh:
            if isMainBundle,
                let cached = cachedStagedZshDirectory,
                FileManager.default.fileExists(
                    atPath: cached.appendingPathComponent(".zshrc").path
                )
            {
                return cached
            }
            let dir = defaultStagingDirectory(for: .zsh)
            let prepared = prepareZshDirectory(bundle: bundle, stagingDirectory: dir)
            if isMainBundle { cachedStagedZshDirectory = prepared }
            return prepared

        case .bash:
            if isMainBundle,
                let cached = cachedStagedBashDirectory,
                FileManager.default.fileExists(
                    atPath: cached.appendingPathComponent(".bashrc").path
                )
            {
                return cached
            }
            let dir = defaultStagingDirectory(for: .bash)
            let prepared = prepareBashDirectory(bundle: bundle, stagingDirectory: dir)
            if isMainBundle { cachedStagedBashDirectory = prepared }
            return prepared

        case .fish:
            if isMainBundle,
                let cached = cachedStagedFishDirectory,
                FileManager.default.fileExists(
                    atPath:
                        cached
                        .appendingPathComponent("fish/vendor_conf.d/conch-integration.fish").path
                )
            {
                return cached
            }
            let dir = defaultStagingDirectory(for: .fish)
            let prepared = prepareFishDirectory(bundle: bundle, stagingDirectory: dir)
            if isMainBundle { cachedStagedFishDirectory = prepared }
            return prepared

        case .unsupported:
            return nil
        }
    }

    private nonisolated static func resourceURL(
        named name: String,
        extension ext: String,
        in bundle: Bundle
    ) -> URL? {
        bundle.url(forResource: name, withExtension: ext, subdirectory: "ShellIntegration")
            ?? bundle.url(
                forResource: name,
                withExtension: ext,
                subdirectory: "Resources/ShellIntegration"
            )
            ?? bundle.url(forResource: name, withExtension: ext)
    }
}
