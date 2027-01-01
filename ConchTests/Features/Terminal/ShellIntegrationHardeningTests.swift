import Foundation
import Testing

@testable import Conch

struct ShellIntegrationHardeningTests {
    // MARK: - Cache Directory Permissions & Symlink Guards

    @Test func baseCacheDirectoryEnforces0700AcrossStagingModeSyncAndScrollback() throws {
        let fm = FileManager.default
        let baseDir = ConchShellIntegration.baseCacheDirectory(fileManager: fm)

        // Exercise all three cache-writing paths against the default cache hierarchy.
        let stagedZsh = ConchShellIntegration.prepareZshDirectory(
            bundle: .main,
            stagingDirectory: ConchShellIntegration.defaultStagingDirectory(for: .zsh, fileManager: fm),
            fileManager: fm
        )
        #expect(stagedZsh != nil)

        ConchShellIntegration.syncDockedModeFile(enabled: true, fileManager: fm)

        let scrollbackID = UUID()
        let scrollbackURL = ConchShellIntegration.stageRestoredScrollback(
            "conch-perm-test\n",
            for: scrollbackID,
            fileManager: fm
        )
        defer {
            if let scrollbackURL {
                try? fm.removeItem(at: scrollbackURL)
            }
        }
        #expect(scrollbackURL != nil)

        let checkedDirectories = [
            baseDir,
            baseDir.appendingPathComponent("shell-integration", isDirectory: true),
            ConchShellIntegration.defaultStagingDirectory(for: .zsh, fileManager: fm),
            ConchShellIntegration.defaultScrollbackRestoreDirectory(fileManager: fm),
        ]
        for dir in checkedDirectories {
            let attrs = try fm.attributesOfItem(atPath: dir.path)
            let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
            #expect(perms == 0o700, "Expected 0700 on \(dir.path), got \(String(perms ?? -1, radix: 8))")
        }
    }

    @Test func stagingRefusesSymlinkDirectories() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory
            .appendingPathComponent("conch-symlink-guard-\(UUID().uuidString)", isDirectory: true)
        let realTarget = root.appendingPathComponent("real-target", isDirectory: true)
        let symlinkDir = root.appendingPathComponent("symlink-dir", isDirectory: true)
        try fm.createDirectory(at: realTarget, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: symlinkDir, withDestinationURL: realTarget)
        defer { try? fm.removeItem(at: root) }

        #expect(
            ConchShellIntegration.prepareZshDirectory(
                bundle: .main,
                stagingDirectory: symlinkDir,
                fileManager: fm
            ) == nil
        )
        #expect(
            ConchShellIntegration.stageRestoredScrollback(
                "should-not-write\n",
                for: UUID(),
                stagingDirectory: symlinkDir,
                fileManager: fm
            ) == nil
        )
        let targetContents = try fm.contentsOfDirectory(atPath: realTarget.path)
        #expect(targetContents.isEmpty)
    }

    // MARK: - Whitespace Shell Paths & Nix Versioned Binaries

    @Test func supportedShellClassifiesWhitespacePathsAndNixVersionedBinaries() {
        #expect(SupportedShell.classify("/hm/dev/My Shells/zsh") == .zsh)
        #expect(SupportedShell.classify("/Applications/My Tools/bin/bash") == .bash)
        #expect(SupportedShell.classify("/opt/my nix/bin/fish") == .fish)
        #expect(SupportedShell.classify("/hm/dev/My Shells/nu") == .unsupported)
        #expect(SupportedShell.classify("/hm/dev/My - Tools/bin/zsh") == .zsh)

        // Nix store paths and versioned shell binary names.
        #expect(SupportedShell.classify("/nix/store/abc123-zsh-5.9/bin/zsh") == .zsh)
        #expect(SupportedShell.classify("/nix/store/abc123-zsh-5.9/bin/zsh-5.9") == .zsh)
        #expect(SupportedShell.classify("/nix/store/abc123-bash-5.2/bin/bash-5.2") == .bash)
        #expect(SupportedShell.classify("/nix/store/abc123-fish-3.7/bin/fish-3.7.1") == .fish)

        // Non-versioned hyphenated tools must not be misclassified as shells.
        #expect(SupportedShell.classify("/opt/homebrew/bin/zsh-completions") == .unsupported)
        #expect(SupportedShell.classify("/opt/homebrew/bin/bash-language-server") == .unsupported)
    }

    @Test func launchCommandSafelyQuotesWhitespacePathsAcrossAllShells() {
        #expect(
            ConchShellIntegration.launchCommand(
                tabKind: .shell,
                initialCommand: nil,
                defaultShell: "/hm/dev/My Shells/zsh",
                userEnvironment: [:]
            ) == "'/hm/dev/My Shells/zsh' -l"
        )

        #expect(
            ConchShellIntegration.launchCommand(
                tabKind: .shell,
                initialCommand: nil,
                defaultShell: "/Applications/My Tools/bin/bash",
                userEnvironment: [:],
                bashRcFilePath: "/tmp/conch-bash/.bashrc"
            )
                == "/bin/sh -c 'exec '\\''/Applications/My Tools/bin/bash'\\'' --rcfile /tmp/conch-bash/.bashrc -i'"
        )

        #expect(
            ConchShellIntegration.launchCommand(
                tabKind: .shell,
                initialCommand: nil,
                defaultShell: "/opt/my nix/bin/fish",
                userEnvironment: [:]
            ) == "'/opt/my nix/bin/fish' -l"
        )

        #expect(
            ConchShellIntegration.launchCommand(
                tabKind: .server,
                initialCommand: "echo hi",
                defaultShell: "/hm/dev/My Shells/nu",
                userEnvironment: [:]
            )
                == "'/hm/dev/My Shells/nu' -lic 'echo hi\nexec '\\''/hm/dev/My Shells/nu'\\'' -l'"
        )

        #expect(
            ConchShellIntegration.launchCommand(
                tabKind: .shell,
                initialCommand: nil,
                defaultShell: "/hm/dev/My Shells/nu",
                userEnvironment: [:]
            ) == "'/hm/dev/My Shells/nu'"
        )

        #expect(
            ConchShellIntegration.launchCommand(
                tabKind: .shell,
                initialCommand: nil,
                defaultShell: "/nix/store/abc-zsh-5.9/bin/zsh-5.9",
                userEnvironment: [:]
            ) == "/nix/store/abc-zsh-5.9/bin/zsh-5.9 -l"
        )
    }

    // MARK: - Zsh Real-World Dotfile Hardening

    @Test func zshIntegrationIsolatesStrictOptionsAndGuardsP10kAndNixEnv() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory
            .appendingPathComponent("conch-zsh-harden-\(UUID().uuidString)", isDirectory: true)
        let zshDir = root.appendingPathComponent("zsh", isDirectory: true)
        let userZdotdir = root.appendingPathComponent("user-zdotdir", isDirectory: true)
        try fm.createDirectory(at: userZdotdir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let prepared = ConchShellIntegration.prepareZshDirectory(
            bundle: .main,
            stagingDirectory: zshDir,
            fileManager: fm
        )
        #expect(prepared == zshDir)

        // 1. Syntax-check all staged zsh scripts.
        for name in [".zshenv", ".zprofile", ".zshrc", "conch-integration"] {
            let scriptPath = zshDir.appendingPathComponent(name).path
            let (status, _, err) = try runProcess("/bin/zsh", arguments: ["-n", scriptPath])
            #expect(status == 0, "zsh -n failed for \(name): \(err)")
        }

        // 2. Option isolation (ksh_arrays, sh_word_split, nounset, alias clear) + hook ordering.
        let integrationPath = zshDir.appendingPathComponent("conch-integration").path
        let optionIsolationScript = """
            alias clear='echo BAD_CLEAR_ALIAS'
            setopt ksh_arrays sh_word_split nounset
            _fake_starship_precmd() { PROMPT="starship> "; RPROMPT="git:main"; }
            _fake_direnv_precmd() { :; }
            precmd_functions=(_fake_starship_precmd _fake_direnv_precmd)
            PROMPT="user% "
            RPROMPT="right"
            _script="$(<"$1")"
            _script="${_script/'[[ -o interactive && -t 1 ]] || return'/':'}"
            eval "$_script"
            _conch_precmd
            print -r -- "LAST_PRECMD=${precmd_functions[-1]}"
            print -r -- "DOCKED_RPROMPT=<${RPROMPT}>"
            _conch_measure_line_lens $'hello\\n\\e[31mworld\\e[0m'
            print -r -- "LINE_LENS=${_conch_line_lens_out}"
            _conch_preexec "echo hi"
            CONCH_DOCKED_INPUT=0
            _conch_precmd
            print -r -- "CLASSIC_PROMPT=${PROMPT}"
            print -r -- "CLASSIC_RPROMPT=${RPROMPT}"
            """
        let (optStatus, optOut, optErr) = try runProcess(
            "/bin/zsh",
            arguments: ["-fc", optionIsolationScript, "zsh", integrationPath],
            environment: [
                "HOME": userZdotdir.path,
                "PATH": "/usr/bin:/bin",
                "CONCH_DOCKED_INPUT": "1",
            ]
        )
        #expect(optStatus == 0, "stderr: \(optErr)")
        #expect(optOut.contains("LAST_PRECMD=_conch_precmd"))
        #expect(optOut.contains("DOCKED_RPROMPT=<>"))
        #expect(optOut.contains("LINE_LENS=5 5 "))
        #expect(optOut.contains("CLASSIC_PROMPT=user% "))
        #expect(optOut.contains("CLASSIC_RPROMPT=right"))
        #expect(!optErr.contains("parameter not set"))

        // 3. p10k instant-prompt docked guard + Nix environment preservation in `.zshrc`.
        let fakeUserZshrc = userZdotdir.appendingPathComponent(".zshrc")
        try """
        print -r -- "IN_ZSHRC_P10K=${POWERLEVEL9K_INSTANT_PROMPT:-UNSET}"
        print -r -- "IN_ZSHRC_NIX=${NIX_PROFILES:-UNSET}|${IN_NIX_SHELL:-UNSET}|${XDG_DATA_DIRS:-UNSET}"
        """.write(to: fakeUserZshrc, atomically: true, encoding: .utf8)

        let zshrcPath = zshDir.appendingPathComponent(".zshrc").path
        let p10kProbe = """
            source "$1"
            print -r -- "POST_ZSHRC_P10K=${POWERLEVEL9K_INSTANT_PROMPT:-UNSET}"
            """
        let baseEnv = [
            "HOME": userZdotdir.path,
            "PATH": "/usr/bin:/bin",
            "CONCH_SHELL_INTEGRATION_DIR": zshDir.path,
            "CONCH_USER_ZDOTDIR": userZdotdir.path,
            "NIX_PROFILES": "/nix/var/nix/profiles/default",
            "IN_NIX_SHELL": "impure",
            "XDG_DATA_DIRS": "/nix/store/a/share:/usr/share",
        ]

        var dockedEnv = baseEnv
        dockedEnv["CONCH_DOCKED_INPUT"] = "1"
        let (dockedStatus, dockedOut, dockedErr) = try runProcess(
            "/bin/zsh",
            arguments: ["-fc", p10kProbe, "zsh", zshrcPath],
            environment: dockedEnv
        )
        #expect(dockedStatus == 0, "stderr: \(dockedErr)")
        #expect(dockedOut.contains("IN_ZSHRC_P10K=off"))
        #expect(dockedOut.contains("POST_ZSHRC_P10K=UNSET"))
        #expect(
            dockedOut.contains(
                "IN_ZSHRC_NIX=/nix/var/nix/profiles/default|impure|/nix/store/a/share:/usr/share"
            )
        )

        var classicEnv = baseEnv
        classicEnv["CONCH_DOCKED_INPUT"] = "0"
        let (classicStatus, classicOut, classicErr) = try runProcess(
            "/bin/zsh",
            arguments: ["-fc", p10kProbe, "zsh", zshrcPath],
            environment: classicEnv
        )
        #expect(classicStatus == 0, "stderr: \(classicErr)")
        #expect(classicOut.contains("IN_ZSHRC_P10K=UNSET"))
    }

    // MARK: - Bash 3.2 Real-World Dotfile Hardening

    @Test func bash32HandlesTrailingSemicolonPromptCommandDebugChainingAndClassicCtrlL() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory
            .appendingPathComponent("conch-bash-harden-\(UUID().uuidString)", isDirectory: true)
        let bashDir = root.appendingPathComponent("bash", isDirectory: true)
        let fakeHome = root.appendingPathComponent("home", isDirectory: true)
        try fm.createDirectory(at: fakeHome, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let prepared = ConchShellIntegration.prepareBashDirectory(
            bundle: .main,
            stagingDirectory: bashDir,
            fileManager: fm
        )
        #expect(prepared == bashDir)
        let integrationPath = bashDir.appendingPathComponent("conch-integration").path

        let bashScript = """
            _direnv_hook() { :; }
            _starship_precmd() { :; }
            PROMPT_COMMAND="_direnv_hook;"
            PS1="classic$ "
            trap 'printf "ORIG_DEBUG:%s\\n" "$BASH_COMMAND"' DEBUG

            _script="$(cat "$1")"
            _script="${_script/'[[ $- == *i* && -t 1 ]] || return'/':'}"
            eval "$_script"

            printf "SCALAR_PC=%s\\n" "$PROMPT_COMMAND"

            # Verify array PROMPT_COMMAND handling (Bash 5.1+ style, syntax-valid on 3.2).
            PROMPT_COMMAND=("_direnv_hook" "_starship_precmd")
            _conch_ensure_prompt_command
            printf "ARRAY_PC=%s\\n" "${PROMPT_COMMAND[*]}"

            # Restore scalar PROMPT_COMMAND for DEBUG trap test.
            PROMPT_COMMAND="_direnv_hook; _conch_precmd"
            _conch_in_prompt_command=0
            _conch_in_winch=0
            _conch_command_active=0

            # Real user command should fire both Conch OSC 133;C and chained ORIG_DEBUG trap.
            echo USER_CMD_RUN

            # Classic vs docked Ctrl+L handler & binding mode check.
            _conch_in_prompt_command=1
            printf "DOCKED_CTRL_L_MODE=%s\\n" "$_conch_ctrl_l_mode"
            _conch_precmd >/dev/null
            CONCH_DOCKED_INPUT=0
            _conch_readline_clear_anchor
            printf "CLASSIC_CTRL_L_MODE=%s\\n" "$_conch_ctrl_l_mode"
            printf "CLASSIC_PS1=%s\\n" "$PS1"
            """

        let (status, out, err) = try runProcess(
            "/bin/bash",
            arguments: ["-c", bashScript, "bash", integrationPath],
            environment: [
                "HOME": fakeHome.path,
                "PATH": "/usr/bin:/bin",
                "CONCH_DOCKED_INPUT": "1",
            ]
        )
        #expect(status == 0, "stderr: \(err)")
        #expect(out.contains("SCALAR_PC=_direnv_hook; _conch_precmd"))
        #expect(!out.contains(";;"))
        #expect(out.contains("ARRAY_PC=_direnv_hook _starship_precmd _conch_precmd"))
        #expect(out.contains("ORIG_DEBUG:echo USER_CMD_RUN"))
        #expect(out.contains("\u{1B}]133;C"))
        #expect(out.contains("DOCKED_CTRL_L_MODE=docked"))
        #expect(out.contains("CLASSIC_CTRL_L_MODE=classic"))
        #expect(out.contains("CLASSIC_PS1=classic$ "))
        #expect(out.contains("\u{1B}[H\u{1B}[2J\u{1B}[?25h"))
    }

    // MARK: - Fish Real-World Dotfile Hardening

    @Test func fishIntegrationWrapsModeAndRightPromptsAndPreservesNixXdgDataDirs() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory
            .appendingPathComponent("conch-fish-harden-\(UUID().uuidString)", isDirectory: true)
        let fishDir = root.appendingPathComponent("fish", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        let prepared = ConchShellIntegration.prepareFishDirectory(
            bundle: .main,
            stagingDirectory: fishDir,
            fileManager: fm
        )
        #expect(prepared == fishDir)
        let stagedFish = fishDir.appendingPathComponent("fish/vendor_conf.d/conch-integration.fish")
        let fishSource = try String(contentsOf: stagedFish, encoding: .utf8)

        #expect(fishSource.contains("_conch_prompt_wrapper"))
        #expect(fishSource.contains("_conch_right_prompt_wrapper"))
        #expect(fishSource.contains("_conch_mode_prompt_wrapper"))
        #expect(fishSource.contains("string split : -- $XDG_DATA_DIRS"))

        let fishCandidates = ["/opt/homebrew/bin/fish", "/usr/local/bin/fish", "/usr/bin/fish"]
        guard let fishPath = fishCandidates.first(where: { fm.isExecutableFile(atPath: $0) }) else {
            return
        }

        let (syntaxStatus, _, syntaxErr) = try runProcess(
            fishPath,
            arguments: ["--no-execute", stagedFish.path]
        )
        #expect(syntaxStatus == 0, "fish syntax error: \(syntaxErr)")

        let fishSmoke = """
            set -l _src (string replace 'status is-interactive; or return' 'true' -- (cat -- "$argv[1]" | string collect))
            eval $_src
            function fish_prompt; echo -n "STARSHIP> "; end
            function fish_right_prompt; echo -n "RIGHT_PROMPT"; end
            function fish_mode_prompt; echo -n "[I] "; end
            _conch_wrap_prompts
            echo "DOCKED_RIGHT=<"(fish_right_prompt)">"
            echo "DOCKED_MODE=<"(fish_mode_prompt)">"
            set -gx CONCH_DOCKED_INPUT 0
            echo "CLASSIC_RIGHT=<"(fish_right_prompt)">"
            echo "CLASSIC_MODE=<"(fish_mode_prompt)">"
            echo "XDG_AFTER=$XDG_DATA_DIRS"
            """
        let (smokeStatus, smokeOut, smokeErr) = try runProcess(
            fishPath,
            arguments: ["--no-config", "-c", fishSmoke, stagedFish.path],
            environment: [
                "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin",
                "CONCH_FISH_XDG_DIR": fishDir.path,
                "XDG_DATA_DIRS": "\(fishDir.path):/nix/store/a/share:/opt/homebrew/share:/usr/share",
                "CONCH_DOCKED_INPUT": "1",
            ]
        )
        #expect(smokeStatus == 0, "fish smoke stderr: \(smokeErr)")
        #expect(smokeOut.contains("DOCKED_RIGHT=<>"))
        #expect(smokeOut.contains("DOCKED_MODE=<>"))
        #expect(smokeOut.contains("CLASSIC_RIGHT=<RIGHT_PROMPT>"))
        #expect(smokeOut.contains("CLASSIC_MODE=<[I] >"))
        #expect(smokeOut.contains("XDG_AFTER=/nix/store/a/share:/opt/homebrew/share:/usr/share"))
    }

    @MainActor @Test func allThreeShellsBindPrivateReanchorDownSequenceAndExcludeBashDebugTrap()
        throws
    {
        let zshDir = try #require(
            ConchShellIntegration.preparedStagingDirectory(defaultShell: "/bin/zsh", bundle: .main)
        )
        let zshSource = try String(
            contentsOf: zshDir.appendingPathComponent("conch-integration"),
            encoding: .utf8
        )
        #expect(zshSource.contains("function _conch_zle_reanchor_down"))
        #expect(zshSource.contains("bindkey '\\e[9999~' _conch_zle_reanchor_down"))
        #expect(zshSource.contains("bindkey -M emacs '\\e[9999~' _conch_zle_reanchor_down"))
        #expect(zshSource.contains("bindkey -M viins '\\e[9999~' _conch_zle_reanchor_down"))
        #expect(zshSource.contains("bindkey -M vicmd '\\e[9999~' _conch_zle_reanchor_down"))

        let bashDir = try #require(
            ConchShellIntegration.preparedStagingDirectory(defaultShell: "/bin/bash", bundle: .main)
        )
        let bashSource = try String(
            contentsOf: bashDir.appendingPathComponent("conch-integration"),
            encoding: .utf8
        )
        #expect(bashSource.contains("_conch_readline_reanchor_down()"))
        #expect(bashSource.contains("bind -x '\"\\e[9999~\": _conch_readline_reanchor_down'"))
        #expect(bashSource.contains("\"$_conch_cmd\" == \"_conch_readline_reanchor_down\""))

        let fishDir = try #require(
            ConchShellIntegration.preparedStagingDirectory(
                defaultShell: "/opt/homebrew/bin/fish",
                bundle: .main
            )
        )
        let fishSource = try String(
            contentsOf: fishDir.appendingPathComponent(
                "fish/vendor_conf.d/conch-integration.fish"
            ),
            encoding: .utf8
        )
        #expect(fishSource.contains("function _conch_reanchor_down"))
        #expect(fishSource.contains("bind \\e\\[9999~ _conch_reanchor_down"))
        #expect(fishSource.contains("bind -M insert \\e\\[9999~ _conch_reanchor_down"))
        #expect(fishSource.contains("bind -M default \\e\\[9999~ _conch_reanchor_down"))
    }

    // MARK: - Subprocess Helper

    private func runProcess(
        _ executablePath: String,
        arguments: [String],
        environment: [String: String]? = nil
    ) throws -> (status: Int32, stdout: String, stderr: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        if let environment {
            process.environment = environment
        }
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        try process.run()

        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        return (
            process.terminationStatus,
            String(decoding: outData, as: UTF8.self),
            String(decoding: errData, as: UTF8.self)
        )
    }
}
