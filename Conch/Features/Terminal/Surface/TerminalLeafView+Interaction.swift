import GhosttyTerminal
import SwiftUI

extension TerminalLeafView {

    // MARK: - Boot Veil Readiness

    func armBootSafetyTimeoutIfNeeded() {
        guard !bootState.isReady, bootSafetyTask == nil else { return }
        bootSafetyTask = Task {
            try? await Task.sleep(
                for: .milliseconds(TerminalSurfaceBootState.safetyTimeoutMilliseconds)
            )
            guard !Task.isCancelled else { return }
            if bootState.safetyTimeoutFired() {
                completeInitialBoot()
            }
        }
    }

    func handleBootTrigger(_ trigger: TerminalSurfaceBootState.Trigger) {
        switch trigger {
        case .none:
            return
        case .revealImmediately:
            completeInitialBoot()
        case .scheduleReveal(let delayMilliseconds):
            bootRevealTask?.cancel()
            bootRevealTask = Task {
                try? await Task.sleep(for: .milliseconds(delayMilliseconds))
                guard !Task.isCancelled else { return }
                if bootState.revealTimerFired() {
                    completeInitialBoot()
                }
            }
        }
    }

    func completeInitialBoot() {
        pane.hasCompletedInitialBoot = true
        bootRevealTask?.cancel()
        bootRevealTask = nil
        bootSafetyTask?.cancel()
        bootSafetyTask = nil
        if !bootState.isReady {
            _ = bootState.revealTimerFired()
        }
    }

    // MARK: - Interaction Controller

    func configureInteractionController() {
        interactionController.fallbackWorkingDirectory = workingDirectory
        interactionController.externalEditor = config.externalEditor
        interactionController.isDockedInputActive = shouldShowInputBar
        interactionController.setBlockHoverSuppressed(executionVisibility.isBarHidden)
        interactionController.onHoveredPreviewChange = { preview in
            hoveredLinkPreview = preview
        }
        interactionController.onHoveredBlockChange = { target, immediate in
            handleHoveredBlockChange(target, immediate: immediate)
        }
        interactionController.onTerminalMouseDown = {
            if tab.focusedPaneID != pane.id {
                onFocusPane()
            }
            if !pane.wantsDockedInputBar && tab.focusedPaneID == pane.id {
                inputBridge.isFocused = false
            }
        }
        interactionController.onEnsureInputBarFocused = {
            if tab.focusedPaneID != pane.id {
                onFocusPane()
            }
            focusInputBarImmediately()
        }
        interactionController.onPlainClickFocusInputBar = {
            if tab.focusedPaneID != pane.id {
                onFocusPane()
            }
            focusInputBarImmediately()
        }
        interactionController.onRedirectTypingToInputBar = { event in
            if tab.focusedPaneID != pane.id {
                onFocusPane()
            }
            redirectTypingToInputBar(event)
        }
        interactionController.onRestoreFocusAfterCommandClick = {
            restoreFocusFromLiveState()
        }
        interactionController.onSurfaceNonZeroLayout = {
            handleBootTrigger(bootState.surfaceDidLayoutNonZero())
        }
        interactionController.onRawPTYInput = {
            if pane.hasCompletedInitialBoot {
                pane.markScrollbackDirty()
            }
        }
        interactionController.onSearchEvent = { event in
            handleSearchEvent(event)
        }
        interactionController.attach(to: pane.terminalState)

        // Ensure platform-view hooks attach once makeNSView has installed ConchTerminalView.
        DispatchQueue.main.async {
            interactionController.setDockedInputActive(
                pane.wantsDockedInputBar,
                on: pane.terminalState
            )
            interactionController.attachPlatformViewHooks(
                on: pane.terminalState,
                isActive: pane.terminalState.isSurfaceVisible
            )
        }
    }

    func scheduleSurfaceGeometrySync() {
        DispatchQueue.main.async {
            guard pane.terminalState.isSurfaceVisible,
                let terminalView = pane.terminalState.attachedPlatformView as? ConchTerminalView
            else {
                return
            }
            terminalView.syncSurfaceGeometry()
        }
    }

    // MARK: - Hover & Block Copy

    func handleHoveredBlockChange(_ target: HoveredBlockTarget?, immediate: Bool) {
        if let target {
            clearBlockHoverTask?.cancel()
            clearBlockHoverTask = nil
            hoveredBlockTarget = target
            return
        }

        if immediate {
            clearHoveredBlockImmediately()
            return
        }

        guard !isPillHovered else { return }
        scheduleClearHoveredBlock()
    }

    func handlePillHoverChange(_ hovering: Bool) {
        isPillHovered = hovering
        if hovering {
            clearBlockHoverTask?.cancel()
            clearBlockHoverTask = nil
        } else {
            scheduleClearHoveredBlock()
        }
    }

    func scheduleClearHoveredBlock() {
        clearBlockHoverTask?.cancel()
        clearBlockHoverTask = Task {
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled, !isPillHovered else { return }
            hoveredBlockTarget = nil
        }
    }

    func clearHoveredBlockImmediately() {
        clearBlockHoverTask?.cancel()
        clearBlockHoverTask = nil
        if isPillHovered {
            isPillHovered = false
        }
        if hoveredBlockTarget != nil {
            hoveredBlockTarget = nil
        }
    }

    func performLatestBlockCopy(mode: BlockCopyMode) {
        _ = interactionController.copyLatestBlock(mode: mode)
    }

    @discardableResult
    func performBlockCopy(block: IndexedCommandBlock, mode: BlockCopyMode) -> Bool {
        interactionController.copyBlock(block, mode: mode) != nil
    }

    // MARK: - Scrollback Persistence

    func scheduleScrollbackSnapshotSave() {
        guard persistsSession, pane.hasCompletedInitialBoot else { return }
        scrollbackSaveTask?.cancel()
        let store = sessionStore
        let paneID = pane.id
        let tabID = tab.id
        scrollbackSaveTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            let capturedGeneration = pane.scrollbackGeneration
            let hasActivity = pane.hasUserCommandActivity
            guard
                case .files(let files) = interactionController.captureScrollbackFilesForPersistence()
            else {
                return
            }

            // File reads, ANSI sanitization, and the SQLite write all run off `@MainActor`.
            let persisted = await Task.detached(priority: .utility) { () -> Bool in
                guard
                    case .captured(let content) =
                        TerminalInteractionController.readAndSanitizeScrollbackFiles(files)
                else {
                    return false
                }
                // Never wipe previously saved scrollback with an empty capture unless the user
                // actually ran commands in this pane (e.g. `clear`).
                if (content?.isEmpty ?? true) && !hasActivity {
                    return false
                }
                return await store.savePaneScrollback(content, paneID: paneID, tabID: tabID)
            }.value

            guard persisted, !Task.isCancelled else { return }
            pane.markScrollbackPersisted(generation: capturedGeneration)
        }
    }
}
