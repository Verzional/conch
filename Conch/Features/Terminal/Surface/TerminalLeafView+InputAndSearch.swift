import AppKit
import GhosttyTerminal
import SwiftUI

extension TerminalLeafView {

    // MARK: - Input Bar & PTY Handoff

    func handleSubmitCommand(_ command: String) {
        dismissAutocomplete(reset: true)
        guard let sanitized = TerminalInputBarPolicy.sanitizedSubmission(command) else {
            return
        }
        commandHistory.append(sanitized)
        pane.commandHistory = commandHistory.entries
        pane.hasUserCommandActivity = true
        pane.markScrollbackDirty()
        handleBootTrigger(bootState.userSubmittedCommand())

        // Intercept native `conch spawn [preset]` without forwarding to zsh.
        if case .spawn(let presetName) = ConchSpawnCommandParser.parse(sanitized) {
            onSpawnPreset(presetName)
            return
        }

        lastSubmittedCommand = sanitized

        if persistsSession {
            let store = sessionStore
            let wsID = workspaceID
            let tabID = tab.id
            let cwdPath = effectiveWorkingDirectoryURL.path
            Task.detached(priority: .utility) {
                await store.recordCommand(
                    workspaceID: wsID,
                    tabID: tabID,
                    command: sanitized,
                    cwd: cwdPath
                )
            }
        }

        interactionController.invalidateBlockCache(clearHover: true)
        _ = pane.terminalState.paste(text: sanitized)
        _ = pane.terminalState.sendKey(.enter)

        hideBarGraceTask?.cancel()
        hideBarGraceTask = nil

        switch executionVisibility.beginCommand(sanitized) {
        case .none:
            break
        case .hideImmediately:
            pane.isCommandRunning = executionVisibility.isCommandInFlight
            interactionController.setDockedInputActive(
                false,
                on: pane.terminalState,
                platformView: pane.platformView
            )
            if isFocused {
                inputBridge.isVisible = false
                inputBridge.isFocused = false
                pane.requestTerminalFocus()
            }
        case .startGraceTimer:
            pane.isCommandRunning = executionVisibility.isCommandInFlight
            hideBarGraceTask = Task {
                try? await Task.sleep(
                    for: .milliseconds(CommandExecutionVisibilityState.graceDelayMilliseconds)
                )
                guard !Task.isCancelled else { return }
                if executionVisibility.graceTimerFired() {
                    interactionController.setDockedInputActive(
                        false,
                        on: pane.terminalState,
                        platformView: pane.platformView
                    )
                    if tab.focusedPaneID == pane.id && pane.terminalState.isSurfaceVisible {
                        inputBridge.isVisible = false
                        inputBridge.isFocused = false
                        if !inputBridge.isOverlayActive {
                            pane.requestTerminalFocus()
                        }
                    }
                }
            }
        }
    }

    func handleCommandFinished() {
        if pane.hasCompletedInitialBoot {
            pane.hasUserCommandActivity = true
        }
        pane.markScrollbackDirty()
        interactionController.invalidateBlockCache(clearHover: false)
        hideBarGraceTask?.cancel()
        hideBarGraceTask = nil
        let didRestoreBar = executionVisibility.commandFinished()
        pane.isCommandRunning = executionVisibility.isCommandInFlight
        interactionController.setDockedInputActive(
            shouldShowInputBar,
            on: pane.terminalState,
            platformView: pane.platformView
        )
        interactionController.attachPlatformViewHooks(
            on: pane.terminalState,
            platformView: pane.platformView,
            isActive: isVisibleInTab
        )
        if isFocused {
            syncInputBridge()
            if didRestoreBar {
                syncFocus()
            }
        }
        scheduleScrollbackSnapshotSave()
    }

    func forwardCtrlCToPTY() {
        _ = pane.terminalState.sendKey(.c, modifiers: .ctrl)
    }

    func syncInputBridge() {
        guard isFocused else { return }
        inputBridge.activePaneID = pane.id
        inputBridge.isVisible = shouldShowInputBar
        inputBridge.folderName = activeFolderName
        inputBridge.folderFullPath = activeFolderFullPath
        if inputBridge.draft != inputDraft {
            inputBridge.draft = inputDraft
        }
        syncAutocompleteBridgeState(autocompleteState)
        syncHistorySearchBridgeState(historySearchState)
        inputBridge.historySearchFocusRequest = historySearchFocusRequest
        inputBridge.onDraftChange = { newDraft in
            if inputDraft != newDraft {
                inputDraft = newDraft
            }
        }
        inputBridge.onUserEdit = {
            commandHistory.resetNavigation()
        }
        inputBridge.onSubmit = handleSubmitCommand
        inputBridge.onForwardCtrlC = forwardCtrlCToPTY
        inputBridge.hasTerminalSelection = {
            (pane.platformView as? ConchTerminalView)?.selectionRegion != nil
        }
        inputBridge.onCopyTerminalSelection = {
            (pane.platformView as? ConchTerminalView)?.copy(nil)
        }
        inputBridge.onAutocompleteTab = handleAutocompleteTab
        inputBridge.onAutocompleteMoveUp = { autocompleteState.moveUp() }
        inputBridge.onAutocompleteMoveDown = { autocompleteState.moveDown() }
        inputBridge.onAutocompleteEnter = handleAutocompleteEnter
        inputBridge.onAutocompleteEscape = handleAutocompleteEscape
        inputBridge.onDismissAutocomplete = { dismissAutocomplete(reset: true) }
        inputBridge.onAcceptAutocompleteItem = acceptCompletion
        inputBridge.onHistoryUp = {
            dismissAutocomplete(reset: true)
            return commandHistory.navigateUp(currentDraft: inputDraft)
        }
        inputBridge.onHistoryDown = {
            dismissAutocomplete(reset: true)
            return commandHistory.navigateDown()
        }
        inputBridge.onResetHistoryNavigation = { commandHistory.resetNavigation() }
        inputBridge.onOpenHistorySearch = openHistorySearch
        inputBridge.onHistorySearchQueryChange = updateHistorySearchQuery
        inputBridge.onHistorySearchScopeChange = changeHistorySearchScope
        inputBridge.onHistorySearchMoveUp = { historySearchState.moveUp() }
        inputBridge.onHistorySearchMoveDown = { historySearchState.moveDown() }
        inputBridge.onHistorySearchStepNext = { historySearchState.stepNext() }
        inputBridge.onHistorySearchAccept = acceptHistorySearchResult
        inputBridge.onHistorySearchAcceptSelected = acceptSelectedHistorySearchResult
        inputBridge.onHistorySearchCancel = cancelHistorySearch
    }

    func syncAutocompleteBridgeState(_ newState: AutocompletePopoverState) {
        if inputBridge.isAutocompleteVisible != newState.isVisible {
            inputBridge.isAutocompleteVisible = newState.isVisible
        }
        if inputBridge.autocompleteItems != newState.items {
            inputBridge.autocompleteItems = newState.items
        }
        if inputBridge.autocompleteSelectedIndex != newState.selectedIndex {
            inputBridge.autocompleteSelectedIndex = newState.selectedIndex
        }
    }

    func syncHistorySearchBridgeState(_ newState: HistorySearchState) {
        if inputBridge.isHistorySearchOpen != newState.isOpen {
            inputBridge.isHistorySearchOpen = newState.isOpen
        }
        if inputBridge.historySearchQuery != newState.query {
            inputBridge.historySearchQuery = newState.query
        }
        if inputBridge.historySearchScope != newState.scope {
            inputBridge.historySearchScope = newState.scope
        }
        if inputBridge.historySearchResults != newState.results {
            inputBridge.historySearchResults = newState.results
        }
        if inputBridge.historySearchSelectedIndex != newState.selectedIndex {
            inputBridge.historySearchSelectedIndex = newState.selectedIndex
        }
    }

    // MARK: - Focus Sync

    func focusInputBarImmediately() {
        guard pane.terminalState.isSurfaceVisible,
            tab.focusedPaneID == pane.id,
            inputBridge.activePaneID == pane.id,
            !inputBridge.isOverlayActive,
            !historySearchState.isOpen,
            pane.wantsDockedInputBar
        else {
            return
        }
        inputBridge.isFocused = true
        inputBridge.focusProxy.focusImmediately()
    }

    func redirectTypingToInputBar(_ event: NSEvent) {
        guard pane.terminalState.isSurfaceVisible,
            tab.focusedPaneID == pane.id,
            inputBridge.activePaneID == pane.id,
            !inputBridge.isOverlayActive,
            !historySearchState.isOpen,
            pane.wantsDockedInputBar
        else {
            return
        }
        inputBridge.isFocused = true
        inputBridge.focusProxy.focusAndHandleKeyEvent(event)
    }

    func pasteFromContextMenu() {
        if pane.wantsDockedInputBar {
            if tab.focusedPaneID != pane.id {
                onFocusPane()
            }
            guard pane.terminalState.isSurfaceVisible,
                !inputBridge.isOverlayActive,
                !historySearchState.isOpen
            else {
                return
            }
            inputBridge.isFocused = true
            inputBridge.focusProxy.focusAndPaste()
        } else {
            if let terminalView = pane.platformView as? ConchTerminalView {
                terminalView.paste(nil)
            } else if let text = NSPasteboard.general.string(forType: .string), !text.isEmpty {
                _ = pane.terminalState.paste(text: text)
            }
        }
    }

    func restoreFocusFromLiveState() {
        guard tab.focusedPaneID == pane.id,
            pane.terminalState.isSurfaceVisible,
            !inputBridge.isOverlayActive,
            !historySearchState.isOpen
        else {
            if tab.focusedPaneID == pane.id && pane.terminalState.isSurfaceVisible {
                inputBridge.isFocused = false
            }
            return
        }

        if TerminalInputBarPolicy.shouldFocusBar(
            isActive: true,
            isOverlayActive: inputBridge.isOverlayActive,
            isBarVisible: pane.wantsDockedInputBar
        ) {
            guard inputBridge.activePaneID == pane.id else { return }
            pane.pendingProgrammaticFocus = false
            inputBridge.isFocused = true
            inputBridge.focusProxy.focusImmediately()
        } else {
            inputBridge.isFocused = false
            pane.requestTerminalFocus()
        }
    }

    /// Live docked ↔ classic handoff. `shouldShowInputBar` flips on its own (hiding the persistent
    /// bar via `inputBridge.isVisible` per LP-002 and handing focus/`⌃R` back to Ghostty).
    /// Docked → Classic nudges idle zsh tabs with one Return so `_conch_precmd` immediately restores
    /// the user's real prompt; Classic → Docked never injects input (a half-typed raw command must
    /// not execute) and lets the next `precmd` resume suppression. Busy tabs stay untouched.
    func handleDockedInputBarToggle(wasDocked: Bool, isDocked: Bool) {
        guard wasDocked, !isDocked else { return }
        guard usesShellIntegration,
            pane.hasCompletedInitialBoot,
            !executionVisibility.isBarHidden,
            !pane.terminalState.isMouseCaptured
        else {
            return
        }
        _ = pane.terminalState.sendKey(.enter)
    }

    func syncFocus() {
        guard isFocused && !isOverlayActive && !historySearchState.isOpen else {
            if isFocused {
                inputBridge.isFocused = false
            }
            return
        }

        if TerminalInputBarPolicy.shouldFocusBar(
            isActive: isFocused,
            isOverlayActive: isOverlayActive,
            isBarVisible: shouldShowInputBar
        ) {
            pane.pendingProgrammaticFocus = false
            DispatchQueue.main.async {
                if !historySearchState.isOpen,
                    !inputBridge.isOverlayActive,
                    tab.focusedPaneID == pane.id,
                    pane.terminalState.isSurfaceVisible,
                    TerminalInputBarPolicy.shouldFocusBar(
                        isActive: true,
                        isOverlayActive: inputBridge.isOverlayActive,
                        isBarVisible: pane.wantsDockedInputBar
                    )
                {
                    inputBridge.isFocused = true
                    inputBridge.focusProxy.focusImmediately()
                }
            }
        } else {
            inputBridge.isFocused = false
            pane.requestTerminalFocus()
        }
    }

    // MARK: - Autocomplete

    func handleDraftChange(_ newDraft: String) {
        if historySearchState.isOpen {
            return
        }
        if newDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || newDraft.contains("\n")
        {
            dismissAutocomplete(reset: true)
            return
        }
        if commandHistory.isNavigating {
            dismissAutocomplete(reset: true)
            return
        }
        if autocompleteState.dismissedForDraft == newDraft {
            return
        }
        autocompleteState.clearDismissal()
        scheduleAutocompleteQuery(for: newDraft, debounceMilliseconds: 25)
    }

    func scheduleAutocompleteQuery(
        for draft: String,
        debounceMilliseconds: Int,
        autoAcceptSingle: Bool = false
    ) {
        autocompleteTask?.cancel()
        autocompleteTask = nil

        guard isFocused,
            shouldShowInputBar,
            !isOverlayActive,
            !historySearchState.isOpen,
            !pane.terminalState.isMouseCaptured,
            !commandHistory.isNavigating,
            !draft.contains("\n"),
            !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            autocompleteState.reset()
            return
        }

        let snapshotDraft = draft
        let cwd = effectiveWorkingDirectoryURL
        let sessionEntries = commandHistory.entries
        let store = sessionStore
        let wsID = workspaceID
        let shell = activeShell

        autocompleteTask = Task {
            if debounceMilliseconds > 0 {
                try? await Task.sleep(for: .milliseconds(debounceMilliseconds))
            }
            guard !Task.isCancelled else { return }

            let workspaceFrequencies = await store.workspaceCommandFrequencies(
                workspaceID: wsID,
                limit: 100
            )
            guard !Task.isCancelled else { return }

            let results = await CompletionEngine.shared.suggest(
                for: snapshotDraft,
                workingDirectory: cwd,
                sessionHistory: sessionEntries,
                workspaceCommandFrequencies: workspaceFrequencies,
                shell: shell
            )

            guard !Task.isCancelled,
                inputDraft == snapshotDraft,
                tab.focusedPaneID == pane.id,
                pane.terminalState.isSurfaceVisible,
                pane.wantsDockedInputBar,
                !inputBridge.isOverlayActive,
                !pane.terminalState.isMouseCaptured
            else {
                return
            }

            if autoAcceptSingle, results.count == 1, let only = results.first {
                acceptCompletion(only)
            } else {
                autocompleteState.update(items: results, forDraft: snapshotDraft)
            }
        }
    }

    func handleAutocompleteTab() {
        if autocompleteState.isVisible, let item = autocompleteState.selectedItem {
            acceptCompletion(item)
            return
        }
        guard !inputDraft.contains("\n"),
            !inputDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            return
        }
        commandHistory.resetNavigation()
        autocompleteState.clearDismissal()
        scheduleAutocompleteQuery(for: inputDraft, debounceMilliseconds: 0, autoAcceptSingle: true)
    }

    func handleAutocompleteEnter() -> Bool {
        guard autocompleteState.shouldAcceptOnEnter, let item = autocompleteState.selectedItem
        else {
            dismissAutocomplete(reset: true)
            return false
        }
        acceptCompletion(item)
        return true
    }

    func handleAutocompleteEscape() -> Bool {
        guard autocompleteState.isVisible else { return false }
        autocompleteTask?.cancel()
        autocompleteTask = nil
        autocompleteState.dismiss(forDraft: inputDraft)
        return true
    }

    func acceptCompletion(_ item: CompletionItem) {
        let updated = CommandTokenizer.applying(item, to: inputDraft)
        autocompleteTask?.cancel()
        autocompleteTask = nil
        autocompleteState.reset()
        inputDraft = updated
        if isFocused && inputBridge.activePaneID == pane.id {
            inputBridge.draft = updated
            inputBridge.isAutocompleteVisible = false
            inputBridge.autocompleteItems = []
            inputBridge.autocompleteSelectedIndex = 0
            inputBridge.isFocused = true
        }

        if !item.replacesEntireLine {
            scheduleAutocompleteQuery(for: updated, debounceMilliseconds: 0)
        }
    }

    func dismissAutocomplete(reset: Bool) {
        autocompleteTask?.cancel()
        autocompleteTask = nil
        if reset {
            autocompleteState.reset()
        } else {
            autocompleteState.dismiss(forDraft: inputDraft)
        }
    }

    // MARK: - Reverse Fuzzy History Search (⌃R)

    func openHistorySearch() {
        guard isFocused, shouldShowInputBar, !isOverlayActive else { return }
        if historySearchState.isOpen {
            historySearchState.stepNext()
            return
        }
        dismissAutocomplete(reset: true)
        clearHoveredBlockImmediately()
        inputBridge.isFocused = false
        historySearchState.open(currentDraft: inputDraft)
        historySearchFocusRequest = HistorySearchFocusRequest(selectAll: true)
        scheduleHistorySearchQuery(debounceMilliseconds: 0)
    }

    func updateHistorySearchQuery(_ rawQuery: String) {
        let previous = historySearchState.query
        historySearchState.updateQuery(rawQuery)
        guard historySearchState.query != previous else { return }
        scheduleHistorySearchQuery(debounceMilliseconds: 25)
    }

    func changeHistorySearchScope(_ newScope: HistorySearchScope) {
        historySearchState.setScope(newScope)
        historySearchFocusRequest = HistorySearchFocusRequest(selectAll: false)
        scheduleHistorySearchQuery(debounceMilliseconds: 0)
    }

    func scheduleHistorySearchQuery(debounceMilliseconds: Int) {
        historySearchTask?.cancel()
        historySearchTask = nil

        guard historySearchState.isOpen, isFocused, shouldShowInputBar, !isOverlayActive else {
            return
        }

        let snapshotQuery = historySearchState.query
        let snapshotScope = historySearchState.scope
        let sessionEntries = commandHistory.entries
        let store = sessionStore
        let wsID = workspaceID
        let shell = activeShell

        historySearchTask = Task {
            if debounceMilliseconds > 0 {
                try? await Task.sleep(for: .milliseconds(debounceMilliseconds))
            }
            guard !Task.isCancelled else { return }

            let sqlHistory = await store.allCommandHistoryFrequencies(
                activeWorkspaceID: wsID,
                limit: 500
            )
            guard !Task.isCancelled else { return }

            let results = await CompletionEngine.shared.searchHistory(
                query: snapshotQuery,
                scope: snapshotScope,
                sessionHistory: sessionEntries,
                sqlHistory: sqlHistory,
                shell: shell,
                limit: 50
            )

            guard !Task.isCancelled,
                historySearchState.isOpen,
                historySearchState.query == snapshotQuery,
                historySearchState.scope == snapshotScope,
                tab.focusedPaneID == pane.id,
                pane.terminalState.isSurfaceVisible,
                pane.wantsDockedInputBar,
                !inputBridge.isOverlayActive
            else {
                return
            }

            historySearchState.applyResults(results)
        }
    }

    func acceptHistorySearchResult(_ result: HistorySearchResult) {
        historySearchTask?.cancel()
        historySearchTask = nil
        historySearchState.close()
        commandHistory.resetNavigation()
        autocompleteState.dismiss(forDraft: result.command)
        inputDraft = result.command
        if isFocused && inputBridge.activePaneID == pane.id {
            inputBridge.draft = result.command
            inputBridge.isFocused = true
        }
        DispatchQueue.main.async {
            if tab.focusedPaneID == pane.id && pane.terminalState.isSurfaceVisible
                && pane.wantsDockedInputBar
                && !inputBridge.isOverlayActive && !historySearchState.isOpen
            {
                inputBridge.focusProxy.focusAtEnd()
            }
        }
    }

    func acceptSelectedHistorySearchResult() {
        if let selected = historySearchState.selectedResult {
            acceptHistorySearchResult(selected)
        } else {
            cancelHistorySearch()
        }
    }

    func cancelHistorySearch() {
        let restored = historySearchState.savedDraft
        historySearchTask?.cancel()
        historySearchTask = nil
        historySearchState.close()
        autocompleteState.dismiss(forDraft: restored)
        if inputDraft != restored {
            inputDraft = restored
        }
        if isFocused && inputBridge.activePaneID == pane.id {
            if inputBridge.draft != restored {
                inputBridge.draft = restored
            }
            inputBridge.isFocused = true
        }
        DispatchQueue.main.async {
            if tab.focusedPaneID == pane.id && pane.terminalState.isSurfaceVisible
                && pane.wantsDockedInputBar
                && !inputBridge.isOverlayActive && !historySearchState.isOpen
            {
                inputBridge.focusProxy.focusAtEnd()
            }
        }
    }

    func dismissHistorySearchSilently() {
        guard historySearchState.isOpen else { return }
        let restored = historySearchState.savedDraft
        historySearchTask?.cancel()
        historySearchTask = nil
        historySearchState.close()
        if inputDraft != restored {
            inputDraft = restored
        }
        if inputBridge.activePaneID == pane.id {
            if inputBridge.draft != restored {
                inputBridge.draft = restored
            }
            syncHistorySearchBridgeState(historySearchState)
        }
    }

    func seedTabHistoryIfNeeded() {
        guard !hasLoadedTabHistory else { return }
        hasLoadedTabHistory = true
        let store = sessionStore
        let tabID = tab.id
        let wsID = workspaceID
        seedHistoryTask?.cancel()
        seedHistoryTask = Task {
            var persisted = await store.tabHistory(tabID: tabID, limit: commandHistory.capacity)
            guard !Task.isCancelled else { return }
            if persisted.isEmpty {
                // New tabs (`⌘T`) and `conch spawn` tabs inherit the workspace's recent commands.
                persisted = await store.workspaceHistory(
                    workspaceID: wsID,
                    limit: commandHistory.capacity
                )
            }
            guard !Task.isCancelled, !persisted.isEmpty else { return }
            let existing = commandHistory.entries
            var merged = CommandHistoryRing(capacity: commandHistory.capacity)
            for entry in persisted {
                merged.append(entry)
            }
            for entry in existing {
                merged.append(entry)
            }
            commandHistory = merged
            pane.commandHistory = merged.entries
        }
    }

    // MARK: - Scrollback Search

    func handleSearchCommand(_ request: AppState.SearchCommandRequest) {
        switch request.action {
        case .open:
            searchFocusRequestID = request.id
        case .next:
            guard isSearchOpen else { return }
            navigateSearch(.down)
        case .previous:
            guard isSearchOpen else { return }
            navigateSearch(.up)
        }
    }

    func updateSearchQuery(_ rawQuery: String) {
        searchState.updateQuery(rawQuery)
        searchDebounceTask?.cancel()
        searchDebounceTask = nil

        let query = searchState.query
        guard !query.isEmpty else {
            if !lastDispatchedSearchQuery.isEmpty {
                lastDispatchedSearchQuery = ""
                interactionController.endSearch()
            }
            return
        }

        searchDebounceTask = Task {
            try? await Task.sleep(for: .milliseconds(35))
            guard !Task.isCancelled, isSearchOpen, searchState.query == query else { return }
            lastDispatchedSearchQuery = query
            interactionController.performSearch(query: query)
        }
    }

    func navigateSearch(_ direction: TerminalSearchDirection) {
        let query = searchState.query
        guard !query.isEmpty else { return }
        if lastDispatchedSearchQuery != query {
            searchDebounceTask?.cancel()
            searchDebounceTask = nil
            lastDispatchedSearchQuery = query
            interactionController.performSearch(query: query)
        }
        interactionController.navigateSearch(direction)
    }

    func dismissSearch() {
        teardownSearchSession()
        onCloseSearch()
    }

    func teardownSearchSession() {
        searchDebounceTask?.cancel()
        searchDebounceTask = nil
        lastDispatchedSearchQuery = ""
        interactionController.endSearch()
        searchState.reset()
    }

    func handleSearchEvent(_ event: TerminalSearchEvent) {
        // NOTE: This closure is installed once in `onAppear`, so never read value-captured
        // `isSearchOpen` here; read/mutate through `@State` (`searchState`) which stays live.
        switch event {
        case .started(let needle):
            if let needle, !needle.isEmpty, searchState.query != needle {
                searchState.updateQuery(needle)
                lastDispatchedSearchQuery = searchState.query
            }
        case .ended:
            searchState.applyTotal(nil)
            searchState.applySelected(nil)
        case .total(let total):
            searchState.applyTotal(total)
        case .selected(let selected):
            searchState.applySelected(selected)
        }
    }
}
