import AppKit
import CoreGraphics
import Foundation
import Testing

@testable import Conch

struct TerminalInputBarTests {
    @Test func historyNavigatesUpAndDownPreservingUnsentDraft() {
        var history = CommandHistoryRing(capacity: 5)
        #expect(history.navigateUp(currentDraft: "partial") == nil)
        #expect(history.navigateDown() == nil)

        history.append("git status")
        history.append("ls -la")
        history.append("ls -la") // consecutive duplicate ignored
        history.append("   ") // whitespace-only ignored
        #expect(history.entries == ["git status", "ls -la"])

        #expect(!history.isNavigating)
        #expect(history.navigateUp(currentDraft: "git com") == "ls -la")
        #expect(history.isNavigating)
        #expect(history.navigateUp(currentDraft: "ls -la") == "git status")
        #expect(history.isNavigating)
        #expect(history.navigateUp(currentDraft: "git status") == "git status") // clamps at oldest

        #expect(history.navigateDown() == "ls -la")
        #expect(history.isNavigating)
        #expect(history.navigateDown() == "git com") // restores unsent draft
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
        #expect(defaultZsh["CONCH_INITIAL_COMMAND"] == nil)

        let preservedUserZdotdir = ConchShellIntegration.environmentVariables(
            tabKind: .shell,
            initialCommand: "   ",
            defaultShell: "/opt/homebrew/bin/zsh",
            userEnvironment: ["SHELL": "/bin/bash", "ZDOTDIR": "/hm/dev/.config/zsh"],
            stagedDirectoryURL: staged
        )
        #expect(preservedUserZdotdir["ZDOTDIR"] == "/tmp/conch-zsh")
        #expect(preservedUserZdotdir["CONCH_USER_ZDOTDIR"] == "/hm/dev/.config/zsh")
        #expect(preservedUserZdotdir["CONCH_INITIAL_COMMAND"] == nil)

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
        #expect(idleServer["CONCH_INITIAL_COMMAND"] == nil)

        // Non-zsh shells are skipped gracefully across all tab kinds.
        #expect(
            ConchShellIntegration.environmentVariables(
                tabKind: .shell,
                initialCommand: nil,
                defaultShell: nil,
                userEnvironment: ["SHELL": "/bin/bash"],
                stagedDirectoryURL: staged
            ).isEmpty
        )
        #expect(
            ConchShellIntegration.environmentVariables(
                tabKind: .agent,
                initialCommand: "agcyolo",
                defaultShell: "/opt/homebrew/bin/fish",
                userEnvironment: ["SHELL": "/bin/zsh"],
                stagedDirectoryURL: staged
            ).isEmpty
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

        // Non-zsh shells keep `-lic '<cmd>; exec <shell> -l'` for initialCommand and raw shell when idle.
        #expect(
            ConchShellIntegration.launchCommand(
                tabKind: .server,
                initialCommand: "pnpm dev",
                defaultShell: "/bin/bash",
                userEnvironment: ["SHELL": "/bin/zsh"]
            ) == "/bin/bash -lic 'pnpm dev; exec '\\''/bin/bash'\\'' -l'"
        )
        #expect(
            ConchShellIntegration.launchCommand(
                tabKind: .agent,
                initialCommand: "echo 'hi'",
                defaultShell: "/opt/homebrew/bin/fish",
                userEnvironment: ["SHELL": "/bin/zsh"]
            ) == "/opt/homebrew/bin/fish -lic 'echo '\\''hi'\\''; exec '\\''/opt/homebrew/bin/fish'\\'' -l'"
        )
        #expect(
            ConchShellIntegration.launchCommand(
                tabKind: .shell,
                initialCommand: nil,
                defaultShell: "/bin/bash",
                userEnvironment: ["SHELL": "/bin/zsh"]
            ) == "/bin/bash"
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
}
