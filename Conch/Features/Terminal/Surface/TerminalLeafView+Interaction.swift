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
        interactionController.keybindings = config.keybindings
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
        interactionController.isSplitProvider = {
            tab.isSplit
        }
        interactionController.canMovePaneToNewTabProvider = {
            onMovePaneToNewTab != nil
        }
        interactionController.onContextMenuAction = { action in
            handleContextMenuAction(action)
        }
        let controller = interactionController
        let targetPane = pane
        pane.captureScrollbackFilesForUndo = { [weak controller, weak targetPane] in
            guard let controller,
                let targetPane,
                targetPane.hasCompletedInitialBoot,
                targetPane.hasPendingScrollbackCapture
            else {
                return .skipped
            }
            return controller.captureScrollbackFilesForPersistence()
        }
        interactionController.attach(to: pane.terminalState, platformView: pane.platformView)

        // Ensure platform-view hooks attach once PersistentTerminalSurfaceHost has installed ConchTerminalView.
        DispatchQueue.main.async {
            interactionController.setDockedInputActive(
                pane.wantsDockedInputBar,
                on: pane.terminalState,
                platformView: pane.platformView
            )
            interactionController.attachPlatformViewHooks(
                on: pane.terminalState,
                platformView: pane.platformView,
                isActive: pane.terminalState.isSurfaceVisible
            )
        }
    }

    func scheduleSurfaceGeometrySync() {
        DispatchQueue.main.async {
            guard pane.terminalState.isSurfaceVisible,
                let terminalView = pane.platformView as? ConchTerminalView
            else {
                return
            }
            terminalView.syncSurfaceGeometry()
        }
    }

    func handleSurfaceRowCountChange(_ newRows: Int?) {
        guard let currentRows = newRows, currentRows > 0 else { return }
        let previousRows = lastObservedSurfaceRows
        if previousRows <= 0 {
            lastObservedSurfaceRows = currentRows
            return
        }
        if currentRows <= previousRows {
            verticalGrowAnchorTask?.cancel()
            verticalGrowAnchorTask = nil
            lastObservedSurfaceRows = currentRows
            return
        }

        verticalGrowAnchorTask?.cancel()
        verticalGrowAnchorTask = Task {
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled else { return }
            reanchorDockedViewportAfterVerticalGrowth(
                previousRows: previousRows,
                currentRows: currentRows
            )
        }
    }

    private func reanchorDockedViewportAfterVerticalGrowth(
        previousRows: Int,
        currentRows: Int
    ) {
        defer {
            lastObservedSurfaceRows = currentRows
            verticalGrowAnchorTask = nil
        }

        guard isVisibleInTab,
            shouldShowInputBar,
            usesShellIntegration,
            pane.kind == .shell,
            bootState.isReady,
            pane.hasCompletedInitialBoot,
            !executionVisibility.isCommandInFlight,
            !executionVisibility.isBarHidden,
            !pane.terminalState.isMouseCaptured,
            !(pane.terminalState.surface?.isMouseCaptured ?? false)
        else {
            return
        }

        if let scrollbar = pane.terminalState.scrollbar,
            scrollbar.offset + scrollbar.len < scrollbar.total
        {
            return
        }

        guard let viewportLines = interactionController.readViewportLines() else { return }
        let gap = DockedBottomAnchorPolicy.scrollDownRows(
            viewportLines: viewportLines,
            previousRows: previousRows,
            currentRows: currentRows
        )
        guard gap > 0 else { return }

        for _ in 0..<gap {
            _ = pane.terminalState.performBindingAction("csi:9999~")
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

    func handleContextMenuAction(_ action: TerminalContextMenuAction) {
        switch action {
        case .copy:
            (pane.platformView as? ConchTerminalView)?.copy(nil)
        case .paste:
            pasteFromContextMenu()
        case .clearScreenAndScrollback:
            onRequestClearScrollback()
        case .find:
            onOpenSearch()
        case .splitRight:
            onSplitPane(.horizontal)
        case .splitDown:
            onSplitPane(.vertical)
        case .movePaneToNewTab:
            onMovePaneToNewTab?()
        case .close:
            onRequestCloseFocusedPane()
        }
    }

    @discardableResult
    func performBlockCopy(block: IndexedCommandBlock, mode: BlockCopyMode) -> Bool {
        interactionController.copyBlock(block, mode: mode) != nil
    }

    func performClearScrollback() {
        _ = interactionController.clearScreenAndScrollback()
        interactionController.invalidateBlockCache(clearHover: true)
        if isSearchOpen || searchState.hasQuery || !lastDispatchedSearchQuery.isEmpty {
            teardownSearchSession()
        }

        // In docked mode on an idle shell, re-anchor the cursor to the bottom row without
        // emitting a `❯ clear` header or polluting command history.
        if shouldShowInputBar,
            usesShellIntegration,
            pane.kind == .shell,
            pane.hasCompletedInitialBoot,
            !executionVisibility.isCommandInFlight,
            !executionVisibility.isBarHidden,
            !pane.terminalState.isMouseCaptured,
            !(pane.terminalState.surface?.isMouseCaptured ?? false)
        {
            _ = pane.terminalState.sendKey(.l, modifiers: .ctrl)
        }

        scrollbackSaveTask?.cancel()
        scrollbackSaveTask = nil
        let targetPane = pane
        let tabID = tab.id
        let store = sessionStore
        let shouldPersist = persistsSession
        let generation = Self.preparePaneForClearedScrollback(targetPane)
        guard shouldPersist else { return }

        scrollbackSaveTask = Task {
            let persisted = await store.savePaneScrollback(nil, paneID: targetPane.id, tabID: tabID)
            guard persisted, !Task.isCancelled else { return }
            targetPane.markScrollbackPersisted(generation: generation)
        }
    }

    /// Marks the pane dirty and clears cached restored scrollback before persisting `nil` to SQLite.
    /// Returns the `scrollbackGeneration` to pass to `markScrollbackPersisted(generation:)`.
    @discardableResult
    static func preparePaneForClearedScrollback(_ pane: TerminalPane) -> Int {
        pane.restoredScrollback = nil
        pane.cachedScrollback = nil
        pane.hasUserCommandActivity = true
        pane.markScrollbackDirty()
        return pane.scrollbackGeneration
    }

    /// Persists a cleared (`nil`) scrollback for `pane` when `persistsSession` is `true`, leaving
    /// scratch windows (`!persistsSession`) completely non-writing (LP-005 / LP-006).
    @discardableResult
    static func clearPersistedScrollback(
        for pane: TerminalPane,
        tabID: UUID,
        sessionStore: SQLiteSessionStore,
        persistsSession: Bool
    ) async -> Bool {
        let generation = preparePaneForClearedScrollback(pane)
        guard persistsSession else { return false }
        let persisted = await sessionStore.savePaneScrollback(nil, paneID: pane.id, tabID: tabID)
        if persisted {
            pane.markScrollbackPersisted(generation: generation)
        }
        return persisted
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
            let result = await Task.detached(priority: .utility) {
                () -> (captured: Bool, persisted: Bool, content: String?) in
                guard
                    case .captured(let content) =
                        TerminalInteractionController.readAndSanitizeScrollbackFiles(files)
                else {
                    return (false, false, nil)
                }
                // Never wipe previously saved scrollback with an empty capture unless the user
                // actually ran commands in this pane (e.g. `clear`).
                if (content?.isEmpty ?? true) && !hasActivity {
                    return (false, false, nil)
                }
                let saved = await store.savePaneScrollback(content, paneID: paneID, tabID: tabID)
                return (true, saved, content)
            }.value

            guard !Task.isCancelled else { return }
            if result.captured {
                pane.cachedScrollback = (result.content?.isEmpty == false) ? result.content : nil
            }
            if result.persisted {
                pane.markScrollbackPersisted(generation: capturedGeneration)
            }
        }
    }
}
