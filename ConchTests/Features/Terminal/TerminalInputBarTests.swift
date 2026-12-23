import AppKit
import CoreGraphics
import Foundation
import GhosttyTerminal
import Testing

@testable import Conch

struct TerminalInputBarTests {
    @Test func historyNavigatesUpAndDownPreservingUnsentDraft() {
        var history = CommandHistoryRing(capacity: 5)
        #expect(history.navigateUp(currentDraft: "partial") == nil)
        #expect(history.navigateDown() == nil)

        history.append("git status")
        history.append("ls -la")
        history.append("ls -la")  // consecutive duplicate ignored
        history.append("   ")  // whitespace-only ignored
        #expect(history.entries == ["git status", "ls -la"])

        #expect(!history.isNavigating)
        #expect(history.navigateUp(currentDraft: "git com") == "ls -la")
        #expect(history.isNavigating)
        #expect(history.navigateUp(currentDraft: "ls -la") == "git status")
        #expect(history.isNavigating)
        #expect(history.navigateUp(currentDraft: "git status") == "git status")  // clamps at oldest

        #expect(history.navigateDown() == "ls -la")
        #expect(history.isNavigating)
        #expect(history.navigateDown() == "git com")  // restores unsent draft
        #expect(!history.isNavigating)
        #expect(history.navigateDown() == nil)
    }

    @Test func historyEnforcesCapacityBound() {
        var history = CommandHistoryRing(capacity: 2)
        history.append("one")
        history.append("two")
        history.append("three")
        #expect(history.entries == ["two", "three"])
    }

    @Test func barVisibilityAllowsAllIdleTabKindsAndEnforcesRawPTYHandoff() {
        for kind in [TerminalTab.Kind.shell, .agent, .server] {
            #expect(
                TerminalInputBarPolicy.shouldShowBar(
                    tabKind: kind,
                    isCommandHidden: false,
                    isMouseCaptured: false
                )
            )
            #expect(
                !TerminalInputBarPolicy.shouldShowBar(
                    tabKind: kind,
                    isCommandHidden: true,
                    isMouseCaptured: false
                )
            )
            #expect(
                !TerminalInputBarPolicy.shouldShowBar(
                    tabKind: kind,
                    isCommandHidden: false,
                    isMouseCaptured: true
                )
            )
        }
    }

    @Test func classicModeHidesBarAndReservesNoBottomHeight() {
        for kind in [TerminalTab.Kind.shell, .agent, .server] {
            #expect(
                !TerminalInputBarPolicy.shouldShowBar(
                    tabKind: kind,
                    isCommandHidden: false,
                    isMouseCaptured: false,
                    isDockedInputEnabled: false
                )
            )
            #expect(
                TerminalInputBarPolicy.shouldShowBar(
                    tabKind: kind,
                    isCommandHidden: false,
                    isMouseCaptured: false,
                    isDockedInputEnabled: true
                )
            )
        }

        let classicVisible = TerminalInputBarPolicy.shouldShowBar(
            tabKind: .shell,
            isCommandHidden: false,
            isMouseCaptured: false,
            isDockedInputEnabled: false
        )
        for isActive in [true, false] {
            #expect(
                TerminalInputDockLayout.reservedBottomHeight(
                    shouldShowInputBar: classicVisible,
                    isActive: isActive,
                    activeBarHeight: 96
                ) == 0
            )
        }
        #expect(TerminalInputBarPolicy.terminalAcceptsFirstResponder(isDockedInputActive: classicVisible))
    }

    @Test func barFocusRespectsActiveOverlayAndVisibility() {
        #expect(
            TerminalInputBarPolicy.shouldFocusBar(
                isActive: true,
                isOverlayActive: false,
                isBarVisible: true
            )
        )
        #expect(
            !TerminalInputBarPolicy.shouldFocusBar(
                isActive: false,
                isOverlayActive: false,
                isBarVisible: true
            )
        )
        #expect(
            !TerminalInputBarPolicy.shouldFocusBar(
                isActive: true,
                isOverlayActive: true,
                isBarVisible: true
            )
        )
        #expect(
            !TerminalInputBarPolicy.shouldFocusBar(
                isActive: true,
                isOverlayActive: false,
                isBarVisible: false
            )
        )
    }

    @Test func sanitizedSubmissionRejectsBlankDraftsAndTrimsValidCommands() {
        #expect(TerminalInputBarPolicy.sanitizedSubmission("") == nil)
        #expect(TerminalInputBarPolicy.sanitizedSubmission("   ") == nil)
        #expect(TerminalInputBarPolicy.sanitizedSubmission("\n\t ") == nil)
        #expect(TerminalInputBarPolicy.sanitizedSubmission("  git status\n") == "git status")
        #expect(TerminalInputBarPolicy.sanitizedSubmission("ls -la") == "ls -la")
    }

    @Test func dockedFocusPolicyAndCopyTargetRouting() {
        #expect(!TerminalInputBarPolicy.terminalAcceptsFirstResponder(isDockedInputActive: true))
        #expect(TerminalInputBarPolicy.terminalAcceptsFirstResponder(isDockedInputActive: false))

        #expect(TerminalInputBarPolicy.copyTarget(inputSelectionLength: 0) == .terminalSelection)
        #expect(TerminalInputBarPolicy.copyTarget(inputSelectionLength: 1) == .inputBar)
        #expect(TerminalInputBarPolicy.copyTarget(inputSelectionLength: 12) == .inputBar)

        #expect(
            TerminalInputBarPolicy.shouldAllowPassiveBlockHover(
                isCommandHidden: false,
                isMouseCaptured: false
            )
        )
        #expect(
            !TerminalInputBarPolicy.shouldAllowPassiveBlockHover(
                isCommandHidden: true,
                isMouseCaptured: false
            )
        )
        #expect(
            !TerminalInputBarPolicy.shouldAllowPassiveBlockHover(
                isCommandHidden: false,
                isMouseCaptured: true
            )
        )
    }

    @Test @MainActor func conchTerminalViewRefusesFirstResponderWhileDocked() {
        let view = ConchTerminalView(
            frame: NSRect(x: 0, y: 0, width: 400, height: 300),
            backgroundColor: TerminalConfigAdapter.backgroundCGColor(for: .default),
            isDockedInputActive: true
        )
        #expect(!view.acceptsFirstResponder)
        #expect(!view.becomeFirstResponder())

        view.isDockedInputActive = false
        #expect(view.acceptsFirstResponder)
    }

    @Test @MainActor func conchTerminalViewDefersLayoutCallbacksAndGatesTrackingAreaOnInteraction() {
        let view = ConchTerminalView(
            frame: .zero,
            backgroundColor: TerminalConfigAdapter.backgroundCGColor(for: .default),
            isDockedInputActive: true
        )

        var layoutCallbackFiredSynchronously = false
        var invalidationFiredSynchronously = false
        view.onNonZeroLayout = { layoutCallbackFiredSynchronously = true }
        view.onContentInvalidated = { invalidationFiredSynchronously = true }

        // setFrameSize must never mutate SwiftUI state synchronously during AppKit layout.
        view.setFrameSize(NSSize(width: 480, height: 320))
        #expect(!layoutCallbackFiredSynchronously)
        #expect(!invalidationFiredSynchronously)

        // Inactive tabs must not install Conch's passive hover tracking area.
        view.isInteractionEnabled = false
        view.updateTrackingAreas()
        #expect(!view.hasHoverTrackingArea)

        // When attached to a window and active, hover tracking area installs and tears down cleanly.
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 320),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = view
        #expect(!view.hasHoverTrackingArea)

        view.isInteractionEnabled = true
        #expect(view.hasHoverTrackingArea)

        view.isInteractionEnabled = false
        #expect(!view.hasHoverTrackingArea)
    }

    @Test func detectsInteractiveCommandsIncludingEnvAndWrappers() {
        #expect(TerminalInputBarPolicy.isInteractiveCommand("vim README.md"))
        #expect(TerminalInputBarPolicy.isInteractiveCommand("EDITOR=vim sudo /usr/bin/htop"))
        #expect(TerminalInputBarPolicy.isInteractiveCommand("antigravity"))
        #expect(TerminalInputBarPolicy.isInteractiveCommand("ssh prod"))
        #expect(TerminalInputBarPolicy.isInteractiveCommand("fzf"))
        #expect(!TerminalInputBarPolicy.isInteractiveCommand("git status"))
        #expect(!TerminalInputBarPolicy.isInteractiveCommand("ls -la"))
        #expect(!TerminalInputBarPolicy.isInteractiveCommand("pnpm dev"))
        #expect(!TerminalInputBarPolicy.isInteractiveCommand("   "))
    }

    @Test func detectsAgentCommandsIncludingPathsEnvAndWrappers() {
        #expect(TerminalInputBarPolicy.isAgentCommand("agy"))
        #expect(TerminalInputBarPolicy.isAgentCommand("antigravity --resume"))
        #expect(TerminalInputBarPolicy.isAgentCommand("claude"))
        #expect(TerminalInputBarPolicy.isAgentCommand("codex"))
        #expect(TerminalInputBarPolicy.isAgentCommand("/usr/local/bin/claude --model sonnet"))
        #expect(TerminalInputBarPolicy.isAgentCommand("ANTHROPIC_API_KEY=abc /opt/homebrew/bin/agy"))
        #expect(TerminalInputBarPolicy.isAgentCommand("FOO=1 env sudo codex"))
        #expect(TerminalInputBarPolicy.isAgentCommand("CLAUDE"))
        #expect(!TerminalInputBarPolicy.isAgentCommand("vim README.md"))
        #expect(!TerminalInputBarPolicy.isAgentCommand("git status"))
        #expect(!TerminalInputBarPolicy.isAgentCommand("pnpm dev"))
        #expect(!TerminalInputBarPolicy.isAgentCommand("   "))
        #expect(!TerminalInputBarPolicy.isAgentCommand("FOO=1 BAR=2"))
    }

    @Test func resolvesDisplayFolderNameFromLiveOrFallbackPWD() {
        let home = URL(fileURLWithPath: "/hm/dev", isDirectory: true)
        let fallback = URL(fileURLWithPath: "/hm/dev/Conch", isDirectory: true)

        #expect(
            TerminalInputBarPolicy.displayFolderName(
                liveWorkingDirectory: "/hm/dev/Conch/src",
                fallbackWorkingDirectory: fallback,
                homeDirectory: home
            ) == "src"
        )
        #expect(
            TerminalInputBarPolicy.displayFolderName(
                liveWorkingDirectory: "/hm/dev",
                fallbackWorkingDirectory: fallback,
                homeDirectory: home
            ) == "~"
        )
        #expect(
            TerminalInputBarPolicy.displayFolderName(
                liveWorkingDirectory: nil,
                fallbackWorkingDirectory: fallback,
                homeDirectory: home
            ) == "Conch"
        )
    }

    @Test func resolvesDisplayFullPathWithTildeAbbreviation() {
        let home = URL(fileURLWithPath: "/hm/dev", isDirectory: true)
        let fallback = URL(fileURLWithPath: "/hm/dev/Conch", isDirectory: true)

        #expect(
            TerminalInputBarPolicy.displayFullPath(
                liveWorkingDirectory: "/hm/dev",
                fallbackWorkingDirectory: fallback,
                homeDirectory: home
            ) == "~"
        )
        #expect(
            TerminalInputBarPolicy.displayFullPath(
                liveWorkingDirectory: "/hm/dev/Conch/src",
                fallbackWorkingDirectory: fallback,
                homeDirectory: home
            ) == "~/Conch/src"
        )
        #expect(
            TerminalInputBarPolicy.displayFullPath(
                liveWorkingDirectory: "/opt/tools/bin",
                fallbackWorkingDirectory: fallback,
                homeDirectory: home
            ) == "/opt/tools/bin"
        )
        #expect(
            TerminalInputBarPolicy.displayFullPath(
                liveWorkingDirectory: "file:///hm/dev/Projects/Conch",
                fallbackWorkingDirectory: fallback,
                homeDirectory: home
            ) == "~/Projects/Conch"
        )
        #expect(
            TerminalInputBarPolicy.displayFullPath(
                liveWorkingDirectory: nil,
                fallbackWorkingDirectory: fallback,
                homeDirectory: home
            ) == "~/Conch"
        )
        #expect(
            TerminalInputBarPolicy.displayFullPath(
                liveWorkingDirectory: "/",
                fallbackWorkingDirectory: fallback,
                homeDirectory: home
            ) == "/"
        )
    }

    @Test func graceStateMachineKeepsBarVisibleForFastCommands() {
        var state = CommandExecutionVisibilityState()
        #expect(CommandExecutionVisibilityState.graceDelayMilliseconds == 150)

        let submitAction = state.beginCommand("ls -la")
        #expect(submitAction == .startGraceTimer)
        #expect(!state.isBarHidden)
        #expect(state.isCommandInFlight)

        // OSC 133 completion arrives before 150ms grace timer fires: zero flicker.
        let didRestoreFromHidden = state.commandFinished()
        #expect(!didRestoreFromHidden)
        #expect(state.phase == .idle)
        #expect(!state.isBarHidden)

        let didHideAfterCompletion = state.graceTimerFired()
        #expect(!didHideAfterCompletion)
    }

    @Test func graceStateMachineHidesLongRunningCommandAndRestoresOnCompletion() {
        var state = CommandExecutionVisibilityState()

        let submitAction = state.beginCommand("pnpm dev")
        #expect(submitAction == .startGraceTimer)
        #expect(!state.isBarHidden)

        // 150ms grace expires while command is still running -> hide bar and hand off to PTY.
        let didHideOnGrace = state.graceTimerFired()
        #expect(didHideOnGrace)
        #expect(state.isBarHidden)
        #expect(state.phase == .hiddenForRunningCommand)

        // OSC 133 completion arrives -> restore bar and signal focus restore.
        let didRestore = state.commandFinished()
        #expect(didRestore)
        #expect(!state.isBarHidden)
        #expect(state.phase == .idle)
    }

    @Test func graceStateMachineHidesInteractiveCommandImmediatelyAndIgnoresBlankSubmit() {
        var state = CommandExecutionVisibilityState()

        let blankAction = state.beginCommand("   ")
        #expect(blankAction == .none)
        #expect(state.phase == .idle)

        let interactiveAction = state.beginCommand("agy")
        #expect(interactiveAction == .hideImmediately)
        #expect(state.isBarHidden)

        let didRestore = state.commandFinished()
        #expect(didRestore)
        #expect(!state.isBarHidden)
    }

    @Test func graceStateMachineHandlesRepeatedZeroExitCompletionsWithoutStickingHidden() {
        var state = CommandExecutionVisibilityState()

        // Repeated fast zero-exit commands (`ls`, `pwd`, `git status`) must never hide the bar.
        for command in ["ls", "pwd", "echo hi", "git status"] {
            let action = state.beginCommand(command)
            #expect(action == .startGraceTimer)
            #expect(!state.isBarHidden)

            let didRestore = state.commandFinished()
            #expect(!didRestore)
            #expect(!state.isBarHidden)
            #expect(state.phase == .idle)
        }

        // Repeated long-running zero-exit commands must hide after grace and always restore.
        for command in ["sleep 2", "pnpm dev", "sleep 1"] {
            let action = state.beginCommand(command)
            #expect(action == .startGraceTimer)

            let didHide = state.graceTimerFired()
            #expect(didHide)
            #expect(state.isBarHidden)

            let didRestore = state.commandFinished()
            #expect(didRestore)
            #expect(!state.isBarHidden)
            #expect(state.phase == .idle)
        }
    }

    @Test func graceStateMachineStartsHiddenForSpawnedInitialCommandAndRestoresOnExit() {
        var state = CommandExecutionVisibilityState(initiallyRunningCommand: true)
        #expect(state.phase == .hiddenForRunningCommand)
        #expect(state.isBarHidden)
        #expect(state.isCommandInFlight)

        let didRestore = state.commandFinished()
        #expect(didRestore)
        #expect(state.phase == .idle)
        #expect(!state.isBarHidden)
        #expect(!state.isCommandInFlight)
    }

    @Test func shellIntegrationInjectsZdotdirAndInitialCommandForAllZshTabKinds() {
        let staged = URL(fileURLWithPath: "/tmp/conch-zsh", isDirectory: true)

        let defaultZsh = ConchShellIntegration.environmentVariables(
            tabKind: .shell,
            initialCommand: nil,
            defaultShell: nil,
            ghosttyResourcesPath: "/tmp/ghostty-res",
            userEnvironment: ["SHELL": "/bin/zsh"],
            stagedDirectoryURL: staged
        )
        #expect(defaultZsh["ZDOTDIR"] == "/tmp/conch-zsh")
        #expect(defaultZsh["CONCH_SHELL_INTEGRATION_DIR"] == "/tmp/conch-zsh")
        #expect(defaultZsh["CONCH_GHOSTTY_RESOURCES_DIR"] == "/tmp/ghostty-res")
        #expect(defaultZsh["CONCH_USER_ZDOTDIR"] == nil)
        #expect(defaultZsh["CONCH_INITIAL_COMMAND"] == "")
        #expect(defaultZsh["CONCH_RESTORE_SCROLLBACK_FILE"] == "")

        let preservedUserZdotdir = ConchShellIntegration.environmentVariables(
            tabKind: .shell,
            initialCommand: "   ",
            defaultShell: "/opt/homebrew/bin/zsh",
            userEnvironment: ["SHELL": "/bin/bash", "ZDOTDIR": "/hm/dev/.config/zsh"],
            stagedDirectoryURL: staged
        )
        #expect(preservedUserZdotdir["ZDOTDIR"] == "/tmp/conch-zsh")
        #expect(preservedUserZdotdir["CONCH_USER_ZDOTDIR"] == "/hm/dev/.config/zsh")
        #expect(preservedUserZdotdir["CONCH_INITIAL_COMMAND"] == "")
        #expect(preservedUserZdotdir["CONCH_RESTORE_SCROLLBACK_FILE"] == "")

        // Agent and Server zsh tabs receive full ZDOTDIR integration + optional CONCH_INITIAL_COMMAND.
        let agentWithCommand = ConchShellIntegration.environmentVariables(
            tabKind: .agent,
            initialCommand: "  agcyolo  ",
            defaultShell: "/bin/zsh",
            ghosttyResourcesPath: "/tmp/ghostty-res",
            userEnvironment: ["SHELL": "/bin/zsh"],
            stagedDirectoryURL: staged
        )
        #expect(agentWithCommand["ZDOTDIR"] == "/tmp/conch-zsh")
        #expect(agentWithCommand["CONCH_SHELL_INTEGRATION_DIR"] == "/tmp/conch-zsh")
        #expect(agentWithCommand["CONCH_GHOSTTY_RESOURCES_DIR"] == "/tmp/ghostty-res")
        #expect(agentWithCommand["CONCH_INITIAL_COMMAND"] == "agcyolo")

        let serverWithCommand = ConchShellIntegration.environmentVariables(
            tabKind: .server,
            initialCommand: "pnpm dev",
            defaultShell: "/bin/zsh",
            userEnvironment: ["SHELL": "/bin/zsh"],
            stagedDirectoryURL: staged
        )
        #expect(serverWithCommand["ZDOTDIR"] == "/tmp/conch-zsh")
        #expect(serverWithCommand["CONCH_INITIAL_COMMAND"] == "pnpm dev")

        let idleServer = ConchShellIntegration.environmentVariables(
            tabKind: .server,
            initialCommand: nil,
            defaultShell: "/bin/zsh",
            userEnvironment: ["SHELL": "/bin/zsh"],
            stagedDirectoryURL: staged
        )
        #expect(idleServer["ZDOTDIR"] == "/tmp/conch-zsh")
        #expect(idleServer["CONCH_INITIAL_COMMAND"] == "")
        #expect(idleServer["CONCH_RESTORE_SCROLLBACK_FILE"] == "")

        // Unsupported shells are skipped gracefully across all tab kinds.
        #expect(
            ConchShellIntegration.environmentVariables(
                tabKind: .shell,
                initialCommand: nil,
                defaultShell: nil,
                userEnvironment: ["SHELL": "/opt/homebrew/bin/nu"],
                stagedDirectoryURL: staged
            ).isEmpty
        )
        #expect(
            ConchShellIntegration.environmentVariables(
                tabKind: .agent,
                initialCommand: "agcyolo",
                defaultShell: "/bin/tcsh",
                userEnvironment: ["SHELL": "/bin/zsh"],
                stagedDirectoryURL: staged
            ).isEmpty
        )
    }

    @Test func supportedShellClassifierCoversZshBashFishUnsupportedAndEnvFallback() {
        #expect(
            ConchShellIntegration.classify(defaultShell: "/bin/zsh", userEnvironment: [:]) == .zsh
        )
        #expect(
            ConchShellIntegration.classify(defaultShell: "-zsh", userEnvironment: [:]) == .zsh
        )
        #expect(
            ConchShellIntegration.classify(defaultShell: "/bin/bash", userEnvironment: [:]) == .bash
        )
        #expect(
            ConchShellIntegration.classify(
                defaultShell: "/opt/homebrew/bin/bash --noprofile",
                userEnvironment: [:]
            ) == .bash
        )
        #expect(
            ConchShellIntegration.classify(
                defaultShell: "/opt/homebrew/bin/fish",
                userEnvironment: [:]
            ) == .fish
        )
        #expect(
            ConchShellIntegration.classify(
                defaultShell: "/opt/homebrew/bin/nu",
                userEnvironment: [:]
            ) == .unsupported
        )
        #expect(
            ConchShellIntegration.classify(defaultShell: "/bin/tcsh", userEnvironment: [:])
                == .unsupported
        )
        #expect(
            ConchShellIntegration.classify(
                defaultShell: nil,
                userEnvironment: ["SHELL": "/opt/homebrew/bin/fish"]
            ) == .fish
        )
        #expect(
            ConchShellIntegration.classify(defaultShell: "  ", userEnvironment: [:]) == .zsh
        )

        #expect(SupportedShell.zsh.supportsIntegration)
        #expect(SupportedShell.bash.supportsIntegration)
        #expect(SupportedShell.fish.supportsIntegration)
        #expect(!SupportedShell.unsupported.supportsIntegration)
    }

    @Test func shellIntegrationConfiguresBashAndFishEnvironments() {
        let bashStaged = URL(fileURLWithPath: "/tmp/conch-bash", isDirectory: true)
        let bashEnv = ConchShellIntegration.environmentVariables(
            tabKind: .shell,
            initialCommand: "pnpm dev",
            defaultShell: "/bin/bash",
            ghosttyResourcesPath: "/tmp/ghostty-res",
            restoredScrollbackFilePath: "/tmp/restore.ansi",
            dockedInputBar: true,
            dockedModeFilePath: "/tmp/docked-mode",
            userEnvironment: ["SHELL": "/bin/zsh"],
            stagedDirectoryURL: bashStaged
        )
        #expect(bashEnv["CONCH_SHELL_INTEGRATION_DIR"] == "/tmp/conch-bash")
        #expect(bashEnv["BASH_SILENCE_DEPRECATION_WARNING"] == "1")
        #expect(bashEnv["CONCH_GHOSTTY_RESOURCES_DIR"] == "/tmp/ghostty-res")
        #expect(bashEnv["CONCH_DOCKED_INPUT"] == "1")
        #expect(bashEnv["CONCH_DOCKED_MODE_FILE"] == "/tmp/docked-mode")
        #expect(bashEnv["CONCH_INITIAL_COMMAND"] == "pnpm dev")
        #expect(bashEnv["CONCH_RESTORE_SCROLLBACK_FILE"] == "/tmp/restore.ansi")
        #expect(bashEnv["ZDOTDIR"] == nil)
        #expect(bashEnv["XDG_DATA_DIRS"] == nil)

        let fishStaged = URL(fileURLWithPath: "/tmp/conch-fish", isDirectory: true)
        let fishDefaultXdg = ConchShellIntegration.environmentVariables(
            tabKind: .shell,
            initialCommand: nil,
            defaultShell: "/opt/homebrew/bin/fish",
            ghosttyResourcesPath: "/tmp/ghostty-res",
            restoredScrollbackFilePath: "/tmp/restore.ansi",
            dockedInputBar: false,
            dockedModeFilePath: "/tmp/docked-mode",
            userEnvironment: [:],
            stagedDirectoryURL: fishStaged
        )
        #expect(fishDefaultXdg["CONCH_FISH_XDG_DIR"] == "/tmp/conch-fish")
        #expect(fishDefaultXdg["XDG_DATA_DIRS"] == "/tmp/conch-fish:/usr/local/share:/usr/share")
        #expect(fishDefaultXdg["CONCH_DOCKED_INPUT"] == "0")
        #expect(fishDefaultXdg["CONCH_DOCKED_MODE_FILE"] == "/tmp/docked-mode")
        #expect(fishDefaultXdg["CONCH_GHOSTTY_RESOURCES_DIR"] == "/tmp/ghostty-res")
        #expect(fishDefaultXdg["CONCH_RESTORE_SCROLLBACK_FILE"] == "/tmp/restore.ansi")

        let fishCustomXdg = ConchShellIntegration.environmentVariables(
            tabKind: .agent,
            initialCommand: "agcyolo",
            defaultShell: "/opt/homebrew/bin/fish",
            userEnvironment: ["XDG_DATA_DIRS": "/opt/homebrew/share:/usr/share"],
            stagedDirectoryURL: fishStaged
        )
        #expect(
            fishCustomXdg["XDG_DATA_DIRS"] == "/tmp/conch-fish:/opt/homebrew/share:/usr/share"
        )
        #expect(fishCustomXdg["CONCH_INITIAL_COMMAND"] == "agcyolo")
    }

    @Test @MainActor func shellIntegrationStagesBashAndFishScriptsAndPassesSubprocessSmokeChecks() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("conch-multish-test-\(UUID().uuidString)", isDirectory: true)
        let bashDir = root.appendingPathComponent("bash", isDirectory: true)
        let fishDir = root.appendingPathComponent("fish", isDirectory: true)
        let fakeHome = root.appendingPathComponent("home", isDirectory: true)
        try FileManager.default.createDirectory(at: fakeHome, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let preparedBash = ConchShellIntegration.prepareBashDirectory(
            bundle: .main,
            stagingDirectory: bashDir
        )
        #expect(preparedBash == bashDir)
        let stagedBashrc = bashDir.appendingPathComponent(".bashrc")
        let stagedBashIntegration = bashDir.appendingPathComponent("conch-integration")
        #expect(FileManager.default.fileExists(atPath: stagedBashrc.path))
        #expect(FileManager.default.fileExists(atPath: stagedBashIntegration.path))

        // Syntax-check both staged bash scripts with macOS /bin/bash 3.2.
        for scriptURL in [stagedBashrc, stagedBashIntegration] {
            let syntaxProc = Process()
            syntaxProc.executableURL = URL(fileURLWithPath: "/bin/bash")
            syntaxProc.arguments = ["-n", scriptURL.path]
            let errPipe = Pipe()
            syntaxProc.standardError = errPipe
            try syntaxProc.run()
            syntaxProc.waitUntilExit()
            let errText = String(
                decoding: errPipe.fileHandleForReading.readDataToEndOfFile(),
                as: UTF8.self
            )
            #expect(syntaxProc.terminationStatus == 0, "Bash 3.2 syntax error: \(errText)")
        }

        // Interactive rcfile smoke test against macOS /bin/bash 3.2.
        let smokeProc = Process()
        smokeProc.executableURL = URL(fileURLWithPath: "/bin/bash")
        smokeProc.arguments = ["--rcfile", stagedBashrc.path, "-i"]
        smokeProc.environment = [
            "HOME": fakeHome.path,
            "PATH": "/usr/bin:/bin",
            "TERM": "xterm-256color",
            "CONCH_SHELL_INTEGRATION_DIR": bashDir.path,
            "CONCH_DOCKED_INPUT": "1",
        ]
        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        smokeProc.standardInput = inPipe
        smokeProc.standardOutput = outPipe
        smokeProc.standardError = errPipe
        try smokeProc.run()
        inPipe.fileHandleForWriting.write(Data("echo CONCH_BASH_OK\nexit 0\n".utf8))
        inPipe.fileHandleForWriting.closeFile()
        smokeProc.waitUntilExit()
        let stdoutText = String(
            decoding: outPipe.fileHandleForReading.readDataToEndOfFile(),
            as: UTF8.self
        )
        let stderrText = String(
            decoding: errPipe.fileHandleForReading.readDataToEndOfFile(),
            as: UTF8.self
        )
        #expect(smokeProc.terminationStatus == 0)
        #expect(stdoutText.contains("CONCH_BASH_OK"))
        #expect(!stderrText.lowercased().contains("syntax error"))

        // Stage via Bundle.main default staging directories and verify availability check.
        #expect(
            ConchShellIntegration.isIntegrationAvailable(
                defaultShell: "/bin/zsh",
                userEnvironment: [:],
                bundle: .main
            )
        )
        #expect(
            ConchShellIntegration.isIntegrationAvailable(
                defaultShell: "/bin/bash",
                userEnvironment: [:],
                bundle: .main
            )
        )
        #expect(
            ConchShellIntegration.isIntegrationAvailable(
                defaultShell: "/opt/homebrew/bin/fish",
                userEnvironment: [:],
                bundle: .main
            )
        )
        #expect(
            !ConchShellIntegration.isIntegrationAvailable(
                defaultShell: "/opt/homebrew/bin/nu",
                userEnvironment: [:],
                bundle: .main
            )
        )

        // When a bundle lacks integration scripts, isIntegrationAvailable falls back to false.
        let emptyBundleDir = root.appendingPathComponent("Empty.bundle", isDirectory: true)
        try FileManager.default.createDirectory(at: emptyBundleDir, withIntermediateDirectories: true)
        let emptyBundle = try #require(Bundle(url: emptyBundleDir))
        #expect(
            !ConchShellIntegration.isIntegrationAvailable(
                defaultShell: "/bin/bash",
                userEnvironment: [:],
                bundle: emptyBundle
            )
        )

        // Stage fish vendor_conf.d script and syntax-check if fish is installed.
        let preparedFish = ConchShellIntegration.prepareFishDirectory(
            bundle: .main,
            stagingDirectory: fishDir
        )
        #expect(preparedFish == fishDir)
        let stagedFish = fishDir.appendingPathComponent("fish/vendor_conf.d/conch-integration.fish")
        #expect(FileManager.default.fileExists(atPath: stagedFish.path))

        let fishCandidates = ["/opt/homebrew/bin/fish", "/usr/local/bin/fish", "/usr/bin/fish"]
        if let fishPath = fishCandidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            let fishCheck = Process()
            fishCheck.executableURL = URL(fileURLWithPath: fishPath)
            fishCheck.arguments = ["--no-execute", stagedFish.path]
            let fishErr = Pipe()
            fishCheck.standardError = fishErr
            try fishCheck.run()
            fishCheck.waitUntilExit()
            let errText = String(
                decoding: fishErr.fileHandleForReading.readDataToEndOfFile(),
                as: UTF8.self
            )
            #expect(fishCheck.terminationStatus == 0, "Fish syntax error: \(errText)")
        }
    }

    @Test func unsupportedShellHidesDockedBarAndReservesZeroBottomHeight() {
        let visible = TerminalInputBarPolicy.shouldShowBar(
            tabKind: .shell,
            isCommandHidden: false,
            isMouseCaptured: false,
            isDockedInputEnabled: true,
            supportsShellIntegration: false
        )
        #expect(!visible)
        #expect(
            TerminalInputDockLayout.reservedBottomHeight(
                shouldShowInputBar: visible,
                isActive: true,
                activeBarHeight: 45
            ) == 0
        )
    }

    @Test func shellIntegrationStagesBundledZshScriptsIntoZdotdir() throws {
        let stagingDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("conch-shell-integration-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: stagingDir) }

        let prepared = ConchShellIntegration.prepareZshDirectory(
            bundle: .main,
            stagingDirectory: stagingDir
        )
        #expect(prepared == stagingDir)

        for expectedFile in [".zshenv", ".zprofile", ".zshrc", "conch-integration"] {
            let fileURL = stagingDir.appendingPathComponent(expectedFile)
            #expect(FileManager.default.fileExists(atPath: fileURL.path))
        }
    }

    @Test func shellIntegrationLaunchCommandUsesLoginZshForAllZshTabsAndWrapsNonZshInitialCommands() {
        // Zsh tabs always launch `<zsh> -l` (with or without initialCommand, across all tab kinds).
        #expect(
            ConchShellIntegration.launchCommand(
                tabKind: .shell,
                initialCommand: nil,
                defaultShell: nil,
                userEnvironment: ["SHELL": "/bin/zsh"]
            ) == "/bin/zsh -l"
        )
        #expect(
            ConchShellIntegration.launchCommand(
                tabKind: .agent,
                initialCommand: "agcyolo",
                defaultShell: nil,
                userEnvironment: ["SHELL": "/bin/zsh"]
            ) == "/bin/zsh -l"
        )
        #expect(
            ConchShellIntegration.launchCommand(
                tabKind: .server,
                initialCommand: "pnpm dev",
                defaultShell: "/opt/homebrew/bin/zsh",
                userEnvironment: ["SHELL": "/bin/bash"]
            ) == "/opt/homebrew/bin/zsh -l"
        )
        #expect(
            ConchShellIntegration.launchCommand(
                tabKind: .agent,
                initialCommand: nil,
                defaultShell: nil,
                userEnvironment: ["SHELL": "/bin/zsh"]
            ) == "/bin/zsh -l"
        )

        // Bash launches via `/bin/sh -c 'exec <bash> --rcfile <rcPath> -i'` so libghostty's
        // macOS `exec -l` wrapper does not prepend `-` to bash's argv[0] (which makes bash
        // enter login-shell mode and ignore `--rcfile`).
        #expect(
            ConchShellIntegration.launchCommand(
                tabKind: .server,
                initialCommand: "pnpm dev",
                defaultShell: "/bin/bash",
                userEnvironment: ["SHELL": "/bin/zsh"],
                bashRcFilePath: "/tmp/conch-bash/.bashrc"
            ) == "/bin/sh -c 'exec /bin/bash --rcfile /tmp/conch-bash/.bashrc -i'"
        )
        #expect(
            ConchShellIntegration.launchCommand(
                tabKind: .shell,
                initialCommand: nil,
                defaultShell: "/opt/homebrew/bin/bash",
                userEnvironment: ["SHELL": "/bin/zsh"],
                bashRcFilePath: "/tmp/conch bash/.bashrc"
            ) == "/bin/sh -c 'exec /opt/homebrew/bin/bash --rcfile '\\''/tmp/conch bash/.bashrc'\\'' -i'"
        )
        // If staging failed (`useShellIntegration: false`), bash falls back to raw/wrapped launch.
        #expect(
            ConchShellIntegration.launchCommand(
                tabKind: .shell,
                initialCommand: nil,
                defaultShell: "/bin/bash",
                userEnvironment: ["SHELL": "/bin/zsh"],
                useShellIntegration: false
            ) == "/bin/bash"
        )

        // Fish launches as `<fish> -l` (initialCommand delivered via CONCH_INITIAL_COMMAND).
        #expect(
            ConchShellIntegration.launchCommand(
                tabKind: .agent,
                initialCommand: "echo 'hi'",
                defaultShell: "/opt/homebrew/bin/fish",
                userEnvironment: ["SHELL": "/bin/zsh"]
            ) == "/opt/homebrew/bin/fish -l"
        )

        // Unsupported shells keep `-lic '<cmd>\nexec <shell> -l'` for initialCommand and raw shell when idle.
        #expect(
            ConchShellIntegration.launchCommand(
                tabKind: .server,
                initialCommand: "pnpm dev # trailing comment",
                defaultShell: "/opt/homebrew/bin/nu",
                userEnvironment: ["SHELL": "/bin/zsh"]
            ) == "/opt/homebrew/bin/nu -lic 'pnpm dev # trailing comment\nexec /opt/homebrew/bin/nu -l'"
        )
        #expect(
            ConchShellIntegration.launchCommand(
                tabKind: .shell,
                initialCommand: nil,
                defaultShell: "/bin/tcsh",
                userEnvironment: ["SHELL": "/bin/zsh"]
            ) == "/bin/tcsh"
        )
    }

    @Test func continuationDetectorHandlesHeredocsQuotesAndTrailingBackslash() {
        // Plain complete commands never request continuation.
        #expect(!CommandContinuationDetector.needsContinuation(""))
        #expect(!CommandContinuationDetector.needsContinuation("   "))
        #expect(!CommandContinuationDetector.needsContinuation("ls -la"))
        #expect(!CommandContinuationDetector.needsContinuation("cat <<< 'here string'"))

        // Trailing unescaped backslash vs escaped backslash.
        #expect(CommandContinuationDetector.needsContinuation("echo foo \\"))
        #expect(!CommandContinuationDetector.needsContinuation("echo foo \\\\"))

        // Unbalanced vs balanced single and double quotes.
        #expect(CommandContinuationDetector.needsContinuation("echo 'unclosed"))
        #expect(CommandContinuationDetector.needsContinuation(#"echo "unclosed"#))
        #expect(!CommandContinuationDetector.needsContinuation("echo 'closed'"))
        #expect(!CommandContinuationDetector.needsContinuation(#"echo "escaped \" quote""#))

        // Unclosed heredocs (`<<EOF`, `<<'EOF'`, `<<"EOF"`, `<<-EOF`).
        #expect(CommandContinuationDetector.needsContinuation("cat <<EOF"))
        #expect(CommandContinuationDetector.needsContinuation("cat <<'EOF'\nline 1\nline 2"))
        #expect(CommandContinuationDetector.needsContinuation("cat <<\"END\"\nhello"))
        #expect(CommandContinuationDetector.needsContinuation("cat <<-EOF\n\tindented body"))
        #expect(CommandContinuationDetector.needsContinuation("cat <<EOF\n\tEOF"))

        // Completed heredocs (including apostrophe in body and tab-indented closer for `<<-`).
        #expect(!CommandContinuationDetector.needsContinuation("cat <<EOF\nwhat's up\nEOF"))
        #expect(!CommandContinuationDetector.needsContinuation("cat <<'EOF'\nhello\n\nworld\nEOF"))
        #expect(!CommandContinuationDetector.needsContinuation("cat <<-EOF\n\tbody\n\t\tEOF"))
    }

    @Test func inputBarLayoutStays44ptForOneLineAndClampsAtEightVisibleLines() {
        let lineHeight: CGFloat = 16
        #expect(TerminalInputBarLayout.maxVisibleLines == 8)
        #expect(TerminalInputBarLayout.minBarHeight == 44)

        // 1 line stays at exact 44pt resting height.
        let oneLineBar = TerminalInputBarLayout.barHeight(
            contentHeight: lineHeight,
            lineHeight: lineHeight
        )
        #expect(oneLineBar == 44)

        // 2 lines grows by exactly 1 line height.
        let twoLineBar = TerminalInputBarLayout.barHeight(
            contentHeight: lineHeight * 2,
            lineHeight: lineHeight
        )
        #expect(twoLineBar == 44 + lineHeight)

        // 8 lines hits the cap cleanly.
        let eightLineBar = TerminalInputBarLayout.barHeight(
            contentHeight: lineHeight * 8,
            lineHeight: lineHeight
        )
        #expect(eightLineBar == 44 + lineHeight * 7)

        // 12 lines clamps identically to 8 lines so vertical scrolling takes over.
        let twelveLineBar = TerminalInputBarLayout.barHeight(
            contentHeight: lineHeight * 12,
            lineHeight: lineHeight
        )
        #expect(twelveLineBar == eightLineBar)
        #expect(
            TerminalInputBarLayout.editorHeight(contentHeight: lineHeight * 12, lineHeight: lineHeight)
                == lineHeight * 8
        )

        // Small pane or large font clamps to 40% of availablePaneHeight (preserving >= 60% canvas).
        let largeFontLineHeight: CGFloat = 32
        let minWindowPaneHeight: CGFloat = 468
        let cappedBar = TerminalInputBarLayout.barHeight(
            contentHeight: largeFontLineHeight * 8,
            lineHeight: largeFontLineHeight,
            availablePaneHeight: minWindowPaneHeight
        )
        #expect(cappedBar == floor(minWindowPaneHeight * 0.40))
        #expect(cappedBar <= minWindowPaneHeight * 0.40)

        // Very short pane still respects minBarHeight (44pt).
        let tinyPaneBar = TerminalInputBarLayout.barHeight(
            contentHeight: lineHeight * 8,
            lineHeight: lineHeight,
            availablePaneHeight: 90
        )
        #expect(tinyPaneBar == TerminalInputBarLayout.minBarHeight)
    }

    @Test func focusAttemptGuardBlocksModalsSheetsAndInactiveWindows() {
        #expect(
            TerminalInputBarPolicy.canAttemptFocus(
                isWindowVisible: true,
                isWindowKey: true,
                hasAttachedSheet: false,
                hasModalWindow: false,
                isHiddenOrHasHiddenAncestor: false
            )
        )

        #expect(
            !TerminalInputBarPolicy.canAttemptFocus(
                isWindowVisible: false,
                isWindowKey: true,
                hasAttachedSheet: false,
                hasModalWindow: false,
                isHiddenOrHasHiddenAncestor: false
            )
        )

        #expect(
            !TerminalInputBarPolicy.canAttemptFocus(
                isWindowVisible: true,
                isWindowKey: false,
                hasAttachedSheet: false,
                hasModalWindow: false,
                isHiddenOrHasHiddenAncestor: false
            )
        )

        #expect(
            !TerminalInputBarPolicy.canAttemptFocus(
                isWindowVisible: true,
                isWindowKey: true,
                hasAttachedSheet: true,
                hasModalWindow: false,
                isHiddenOrHasHiddenAncestor: false
            )
        )

        #expect(
            !TerminalInputBarPolicy.canAttemptFocus(
                isWindowVisible: true,
                isWindowKey: true,
                hasAttachedSheet: false,
                hasModalWindow: true,
                isHiddenOrHasHiddenAncestor: false
            )
        )

        #expect(
            !TerminalInputBarPolicy.canAttemptFocus(
                isWindowVisible: true,
                isWindowKey: true,
                hasAttachedSheet: false,
                hasModalWindow: false,
                isHiddenOrHasHiddenAncestor: true
            )
        )
    }

    @Test func persistentInputDockLayoutReservesZeroWhenHiddenLocksInactiveHeightAndAvoidsKeystrokeRestyling() {
        #expect(
            TerminalInputDockLayout.reservedBottomHeight(
                shouldShowInputBar: false,
                isActive: true,
                activeBarHeight: 96
            ) == 0
        )
        #expect(
            TerminalInputDockLayout.reservedBottomHeight(
                shouldShowInputBar: false,
                isActive: false,
                activeBarHeight: 96
            ) == 0
        )
        #expect(
            TerminalInputDockLayout.reservedBottomHeight(
                shouldShowInputBar: true,
                isActive: true,
                activeBarHeight: 96
            ) == 96
        )
        // Inactive idle tabs stay pinned at resting height to avoid PTY SIGWINCH on tab switches.
        #expect(
            TerminalInputDockLayout.reservedBottomHeight(
                shouldShowInputBar: true,
                isActive: false,
                activeBarHeight: 96
            ) == TerminalInputDockLayout.restingReservedHeight
        )
        #expect(
            TerminalInputDockLayout.reservedBottomHeight(
                shouldShowInputBar: true,
                isActive: true,
                activeBarHeight: 12
            ) == TerminalInputDockLayout.restingReservedHeight
        )

        #expect(!TerminalInputDockLayout.shouldReapplyStyling(fontChanged: false, colorChanged: false))
        #expect(TerminalInputDockLayout.shouldReapplyStyling(fontChanged: true, colorChanged: false))
        #expect(TerminalInputDockLayout.shouldReapplyStyling(fontChanged: false, colorChanged: true))
    }

    @Test @MainActor func activeTerminalInputBridgePreservesWindowOverlayFlagAcrossOwnerClear() {
        let bridge = ActiveTerminalInputBridge()
        let paneID = UUID()

        #expect(!bridge.isOverlayActive)
        bridge.activePaneID = paneID
        bridge.isVisible = true
        bridge.isFocused = true
        bridge.isOverlayActive = true

        bridge.clearActiveOwnerIfNeeded(paneID: paneID)
        #expect(bridge.activePaneID == nil)
        #expect(!bridge.isVisible)
        #expect(!bridge.isFocused)
        #expect(bridge.isOverlayActive)
    }

    @Test @MainActor func bootstrapperApplyAppearanceRespectsInitialCommandAndShellIntegrationForUnmountedPanes()
        throws
    {
        var dockedZshConfig = ConchConfig.default
        dockedZshConfig.defaultShell = "/bin/zsh"
        dockedZshConfig.dockedInputBar = true

        // Idle shell pane with supported shell -> docked input active.
        let idlePane = TerminalPane(kind: .shell, initialCommand: nil)
        TerminalSurfaceBootstrapper.applyAppearance(config: dockedZshConfig, to: idlePane)
        #expect(idlePane.wantsDockedInputBar)
        let idleView = try #require(idlePane.terminalState.makePlatformView?() as? ConchTerminalView)
        #expect(idleView.isDockedInputActive)

        // Pane with an initial command -> docked input suppressed until command finishes.
        let commandPane = TerminalPane(kind: .agent, initialCommand: "claude")
        TerminalSurfaceBootstrapper.applyAppearance(config: dockedZshConfig, to: commandPane)
        #expect(!commandPane.wantsDockedInputBar)
        let commandView = try #require(
            commandPane.terminalState.makePlatformView?() as? ConchTerminalView
        )
        #expect(!commandView.isDockedInputActive)

        // Unsupported shell -> docked input disabled even when `dockedInputBar` is true.
        var unsupportedShellConfig = dockedZshConfig
        unsupportedShellConfig.defaultShell = "/bin/csh"
        TerminalSurfaceBootstrapper.applyAppearance(config: unsupportedShellConfig, to: idlePane)
        #expect(!idlePane.wantsDockedInputBar)
        let unsupportedView = try #require(
            idlePane.terminalState.makePlatformView?() as? ConchTerminalView
        )
        #expect(!unsupportedView.isDockedInputActive)

        // Classic mode (`dockedInputBar == false`) -> docked input disabled.
        var classicConfig = dockedZshConfig
        classicConfig.dockedInputBar = false
        TerminalSurfaceBootstrapper.applyAppearance(config: classicConfig, to: idlePane)
        #expect(!idlePane.wantsDockedInputBar)
        let classicView = try #require(
            idlePane.terminalState.makePlatformView?() as? ConchTerminalView
        )
        #expect(!classicView.isDockedInputActive)
    }

    @Test func overlayEscapeKeyPolicyMatchesBareEscapeOnly() {
        #expect(OverlayEscapeKeyPolicy.shouldDismiss(keyCode: 53, modifierFlags: []))
        #expect(OverlayEscapeKeyPolicy.shouldDismiss(keyCode: 53, modifierFlags: [.capsLock]))
        #expect(!OverlayEscapeKeyPolicy.shouldDismiss(keyCode: 53, modifierFlags: [.command]))
        #expect(!OverlayEscapeKeyPolicy.shouldDismiss(keyCode: 53, modifierFlags: [.option]))
        #expect(!OverlayEscapeKeyPolicy.shouldDismiss(keyCode: 53, modifierFlags: [.control]))
        #expect(!OverlayEscapeKeyPolicy.shouldDismiss(keyCode: 53, modifierFlags: [.shift]))
        #expect(!OverlayEscapeKeyPolicy.shouldDismiss(keyCode: 36, modifierFlags: []))
        #expect(!OverlayEscapeKeyPolicy.shouldDismiss(keyCode: 0, modifierFlags: []))
    }

    @Test func sanitizedSubmissionStripsDisallowedControlScalarsWhilePreservingNewlineAndTab() {
        #expect(
            TerminalInputBarPolicy.sanitizedSubmission("echo \u{0000}hi\u{0003}\u{001B}[31m\u{007F}")
                == "echo hi[31m"
        )
        #expect(
            TerminalInputBarPolicy.sanitizedSubmission("echo one\n\techo two")
                == "echo one\n\techo two"
        )
        #expect(
            TerminalInputBarPolicy.sanitizedSubmission("  \u{0000}\u{0003}\u{001B}\u{007F}  ") == nil
        )
    }

    @Test @MainActor func bashDebugTrapIgnoresReadlineClearAnchor() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("conch-bash-clear-trap-\(UUID().uuidString)", isDirectory: true)
        let bashDir = root.appendingPathComponent("bash", isDirectory: true)
        let fakeHome = root.appendingPathComponent("home", isDirectory: true)
        try FileManager.default.createDirectory(at: fakeHome, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let prepared = ConchShellIntegration.prepareBashDirectory(
            bundle: .main,
            stagingDirectory: bashDir
        )
        #expect(prepared == bashDir)
        let stagedIntegration = bashDir.appendingPathComponent("conch-integration")

        // Trigger the real macOS /bin/bash 3.2 DEBUG trap for `_conch_readline_clear_anchor`
        // (matching what `bind -x '"\C-l": _conch_readline_clear_anchor'` invokes).
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/bash")
        proc.arguments = [
            "-c",
            """
            # Bypass interactive TTY guard for non-TTY unit test sourcing.
            _script="$(cat "$1")"
            _script="${_script/'[[ $- == *i* && -t 1 ]] || return'/':'}"
            eval "$_script"
            trap - DEBUG
            _conch_in_prompt_command=0
            _conch_in_winch=0
            _conch_command_active=0
            trap '_conch_debug_trap; printf "ACTIVE=%s\\n" "$_conch_command_active"; trap - DEBUG' DEBUG
            _conch_readline_clear_anchor
            """,
            "bash",
            stagedIntegration.path,
        ]
        proc.environment = [
            "HOME": fakeHome.path,
            "PATH": "/usr/bin:/bin",
            "CONCH_DOCKED_INPUT": "1",
        ]
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        try proc.run()
        proc.waitUntilExit()

        let stdoutText = String(
            decoding: outPipe.fileHandleForReading.readDataToEndOfFile(),
            as: UTF8.self
        )
        let stderrText = String(
            decoding: errPipe.fileHandleForReading.readDataToEndOfFile(),
            as: UTF8.self
        )
        #expect(proc.terminationStatus == 0, "stderr: \(stderrText)")
        #expect(stdoutText.contains("ACTIVE=0"))
        #expect(!stdoutText.contains("_conch_readline_clear_anchor"))
        #expect(!stdoutText.contains("\u{1B}]133;C"))
    }
}
