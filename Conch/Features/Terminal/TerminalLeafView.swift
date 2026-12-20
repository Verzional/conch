import Combine
import GhosttyTerminal
import SwiftUI

@MainActor
struct TerminalLeafView: View {
    let pane: TerminalPane
    let tab: TerminalTab
    let workspaceID: UUID
    let workspaceName: String
    let workingDirectory: URL
    let isVisibleInTab: Bool
    let isFocused: Bool
    let isSplit: Bool
    let config: ConchConfig
    let isOverlayActive: Bool
    let isSearchOpen: Bool
    let searchCommandRequest: AppState.SearchCommandRequest?
    let sessionStore: SQLiteSessionStore
    let persistsSession: Bool
    let inputBridge: ActiveTerminalInputBridge
    let blockCopyRequest: AppState.BlockCopyRequest?
    let onFocusPane: () -> Void
    let onCloseSearch: () -> Void
    let onSpawnPreset: (String?) -> Void
    let onWorkingDirectoryChange: (URL) -> Void
    let onNotify: (TerminalNotificationPayload, Bool) -> Void

    @ObservedObject private var state: TerminalViewState
    @State private var interactionController = TerminalInteractionController()
    @State private var hoveredLinkPreview: String?
    @State private var hoveredBlockTarget: HoveredBlockTarget?
    @State private var isPillHovered = false
    @State private var clearBlockHoverTask: Task<Void, Never>?

    @State private var inputDraft = ""
    @State private var commandHistory = CommandHistoryRing()
    @State private var hasLoadedTabHistory = false
    @State private var seedHistoryTask: Task<Void, Never>?
    @State private var executionVisibility: CommandExecutionVisibilityState
    @State private var hasReconciledInitialCommand = false
    @State private var hideBarGraceTask: Task<Void, Never>?
    @State private var bootState: TerminalSurfaceBootState
    @State private var bootRevealTask: Task<Void, Never>?
    @State private var bootSafetyTask: Task<Void, Never>?
    @State private var autocompleteState = AutocompletePopoverState()
    @State private var autocompleteTask: Task<Void, Never>?
    @State private var historySearchState = HistorySearchState()
    @State private var historySearchTask: Task<Void, Never>?
    @State private var historySearchFocusRequest = HistorySearchFocusRequest(selectAll: true)
    @State private var scrollbackSaveTask: Task<Void, Never>?
    @State private var searchState = TerminalSearchState()
    @State private var searchDebounceTask: Task<Void, Never>?
    @State private var searchFocusRequestID = UUID()
    @State private var lastDispatchedSearchQuery = ""
    @State private var lastSubmittedCommand: String?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.conchPalette) private var palette

    init(
        pane: TerminalPane,
        tab: TerminalTab,
        workspaceID: UUID,
        workspaceName: String = "",
        workingDirectory: URL,
        isVisibleInTab: Bool,
        isFocused: Bool,
        isSplit: Bool = false,
        config: ConchConfig,
        isOverlayActive: Bool,
        isSearchOpen: Bool = false,
        searchCommandRequest: AppState.SearchCommandRequest? = nil,
        sessionStore: SQLiteSessionStore,
        persistsSession: Bool = true,
        inputBridge: ActiveTerminalInputBridge,
        blockCopyRequest: AppState.BlockCopyRequest? = nil,
        onFocusPane: @escaping () -> Void = {},
        onCloseSearch: @escaping () -> Void = {},
        onSpawnPreset: @escaping (String?) -> Void = { _ in },
        onWorkingDirectoryChange: @escaping (URL) -> Void = { _ in },
        onNotify: @escaping (TerminalNotificationPayload, Bool) -> Void = { _, _ in }
    ) {
        self.pane = pane
        self.tab = tab
        self.workspaceID = workspaceID
        self.workspaceName = workspaceName
        self.workingDirectory = workingDirectory
        self.isVisibleInTab = isVisibleInTab
        self.isFocused = isFocused
        self.isSplit = isSplit
        self.config = config
        self.isOverlayActive = isOverlayActive
        self.isSearchOpen = isSearchOpen
        self.searchCommandRequest = searchCommandRequest
        self.sessionStore = sessionStore
        self.persistsSession = persistsSession
        self.inputBridge = inputBridge
        self.blockCopyRequest = blockCopyRequest
        self.onFocusPane = onFocusPane
        self.onCloseSearch = onCloseSearch
        self.onSpawnPreset = onSpawnPreset
        self.onWorkingDirectoryChange = onWorkingDirectoryChange
        self.onNotify = onNotify
        self._state = ObservedObject(wrappedValue: pane.terminalState)
        let sanitizedInitialCommand =
            TerminalInputBarPolicy.sanitizedSubmission(pane.initialCommand ?? "")
        let hasInitialCommand = sanitizedInitialCommand != nil
        self._lastSubmittedCommand = State(initialValue: sanitizedInitialCommand)
        let initialCommandAlreadyFinished =
            pane.terminalState.lastCommandDurationNanos != nil
            || pane.terminalState.lastCommandExitCode != nil
        self._executionVisibility = State(
            initialValue: CommandExecutionVisibilityState(
                initiallyRunningCommand: hasInitialCommand && !initialCommandAlreadyFinished
            )
        )
        let usesShellIntegration =
            !hasInitialCommand
            && ConchShellIntegration.isIntegrationAvailable(
                defaultShell: config.normalizedDefaultShell,
                userEnvironment: ProcessInfo.processInfo.environment
            )
        self._bootState = State(
            initialValue: TerminalSurfaceBootState(
                usesShellIntegration: usesShellIntegration,
                initiallyReady: pane.hasCompletedInitialBoot
            )
        )
    }

    private var activeShell: SupportedShell {
        ConchShellIntegration.classify(
            defaultShell: config.normalizedDefaultShell,
            userEnvironment: ProcessInfo.processInfo.environment
        )
    }

    private var shouldShowInputBar: Bool {
        TerminalInputBarPolicy.shouldShowBar(
            tabKind: pane.kind,
            isCommandHidden: executionVisibility.isBarHidden,
            isMouseCaptured: state.isMouseCaptured,
            isDockedInputEnabled: config.dockedInputBar,
            supportsShellIntegration: usesShellIntegration
        )
    }

    /// Whether this tab's shell runs Conch's shell integration (and therefore reads the live mode file).
    private var usesShellIntegration: Bool {
        ConchShellIntegration.isIntegrationAvailable(
            defaultShell: config.normalizedDefaultShell,
            userEnvironment: ProcessInfo.processInfo.environment
        )
    }

    private var activeFolderName: String {
        TerminalInputBarPolicy.displayFolderName(
            liveWorkingDirectory: state.workingDirectory,
            fallbackWorkingDirectory: workingDirectory
        )
    }

    private var activeFolderFullPath: String {
        TerminalInputBarPolicy.displayFullPath(
            liveWorkingDirectory: state.workingDirectory,
            fallbackWorkingDirectory: workingDirectory
        )
    }

    private var effectiveWorkingDirectoryURL: URL {
        if let raw = state.workingDirectory?.trimmingCharacters(in: .whitespacesAndNewlines),
            !raw.isEmpty
        {
            if raw.lowercased().hasPrefix("file://"), let url = URL(string: raw), url.isFileURL {
                return url.standardizedFileURL
            }
            return URL(fileURLWithPath: raw, isDirectory: true).standardizedFileURL
        }
        return workingDirectory.standardizedFileURL
    }

    var body: some View {
        ZStack {
            TerminalSurfaceView(context: state)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .opacity(isVisibleInTab ? 1 : 0)
                .animation(nil, value: isVisibleInTab)
                .allowsHitTesting(isVisibleInTab)

            if isVisibleInTab && !bootState.isReady {
                TerminalConfigAdapter.backgroundColor(for: config)
                    .allowsHitTesting(false)
                    .transaction { $0.animation = nil }
            }

            if isSplit && isVisibleInTab && !isFocused {
                palette.unfocusedPaneScrim
                    .allowsHitTesting(false)
                    .transaction { $0.animation = nil }
            }

            if isVisibleInTab {
                terminalOverlays
            }
        }
        .onAppear {
            TerminalSurfaceBootstrapper.configureIfNeeded(
                pane: pane,
                tab: tab,
                workingDirectory: workingDirectory,
                config: config,
                isActive: isVisibleInTab
            )
            pane.wantsDockedInputBar = shouldShowInputBar
            pane.isCommandRunning = executionVisibility.isCommandInFlight
            configureInteractionController()
            let controller = interactionController
            let targetPane = pane
            pane.needsConfirmClose = { [weak controller, weak targetPane] in
                guard let targetPane else { return false }
                return controller?.needsConfirmClose(paneIsCommandRunning: targetPane.isCommandRunning)
                    ?? targetPane.isCommandRunning
            }
            if persistsSession {
                pane.captureScrollbackForPersistence = { [weak controller] in
                    controller?.captureScrollbackForPersistence() ?? .skipped
                }
            }
            if !hasReconciledInitialCommand {
                hasReconciledInitialCommand = true
                if executionVisibility.isBarHidden,
                    state.lastCommandDurationNanos != nil || state.lastCommandExitCode != nil
                {
                    pane.hasError = (state.lastCommandExitCode ?? 0) != 0
                    handleCommandFinished()
                }
            }
            if state.isSurfaceVisible != isVisibleInTab {
                state.isSurfaceVisible = isVisibleInTab
            }
            seedTabHistoryIfNeeded()
            armBootSafetyTimeoutIfNeeded()
            if isFocused {
                syncInputBridge()
                syncFocus()
            }
        }
        .onChange(of: isVisibleInTab) { _, visible in
            state.isSurfaceVisible = visible
            interactionController.invalidateBlockCache(clearHover: true)
            interactionController.setDockedInputActive(shouldShowInputBar, on: state)
            interactionController.setBlockHoverSuppressed(executionVisibility.isBarHidden)
            interactionController.attachPlatformViewHooks(on: state, isActive: visible)
            if visible {
                if pane.hasCompletedInitialBoot && !bootState.isReady {
                    completeInitialBoot()
                } else {
                    armBootSafetyTimeoutIfNeeded()
                }
                scheduleSurfaceGeometrySync()
            } else {
                hoveredLinkPreview = nil
                clearHoveredBlockImmediately()
            }
        }
        .onChange(of: isFocused) { _, focused in
            if focused {
                syncInputBridge()
                scheduleSurfaceGeometrySync()
                syncFocus()
            } else {
                clearHoveredBlockImmediately()
                dismissAutocomplete(reset: true)
                dismissHistorySearchSilently()
                if searchState.hasQuery || !lastDispatchedSearchQuery.isEmpty {
                    teardownSearchSession()
                }
                inputBridge.clearActiveOwnerIfNeeded(paneID: pane.id)
            }
        }
        .onChange(of: isOverlayActive) { _, overlayActive in
            if overlayActive {
                if isFocused {
                    inputBridge.isFocused = false
                }
                clearHoveredBlockImmediately()
                dismissAutocomplete(reset: true)
                dismissHistorySearchSilently()
            } else if isFocused {
                syncFocus()
            }
        }
        .onChange(of: inputDraft) { _, newDraft in
            handleDraftChange(newDraft)
        }
        .onChange(of: activeFolderName) { _, newFolder in
            if isFocused && inputBridge.activePaneID == pane.id
                && inputBridge.folderName != newFolder
            {
                inputBridge.folderName = newFolder
            }
        }
        .onChange(of: activeFolderFullPath) { _, newPath in
            if isFocused && inputBridge.activePaneID == pane.id
                && inputBridge.folderFullPath != newPath
            {
                inputBridge.folderFullPath = newPath
            }
        }
        .onChange(of: autocompleteState) { _, newState in
            guard isFocused && inputBridge.activePaneID == pane.id else { return }
            syncAutocompleteBridgeState(newState)
        }
        .onChange(of: historySearchState) { _, newState in
            guard isFocused && inputBridge.activePaneID == pane.id else { return }
            syncHistorySearchBridgeState(newState)
        }
        .onChange(of: historySearchFocusRequest) { _, newRequest in
            guard isFocused && inputBridge.activePaneID == pane.id else { return }
            inputBridge.historySearchFocusRequest = newRequest
        }
        .onChange(of: shouldShowInputBar) { _, visible in
            pane.wantsDockedInputBar = visible
            interactionController.setDockedInputActive(visible, on: state)
            if !visible {
                dismissAutocomplete(reset: true)
                dismissHistorySearchSilently()
            }
            if isFocused {
                syncInputBridge()
                scheduleSurfaceGeometrySync()
                syncFocus()
            }
        }
        .onChange(of: executionVisibility.isCommandInFlight) { _, running in
            pane.isCommandRunning = running
        }
        .onChange(of: executionVisibility.isBarHidden) { _, hidden in
            interactionController.setBlockHoverSuppressed(hidden || historySearchState.isOpen)
            if hidden {
                clearHoveredBlockImmediately()
            }
        }
        .onChange(of: historySearchState.isOpen) { _, open in
            interactionController.setBlockHoverSuppressed(executionVisibility.isBarHidden || open)
            if open {
                clearHoveredBlockImmediately()
            }
        }
        .onChange(of: state.isMouseCaptured) { _, captured in
            if captured {
                clearHoveredBlockImmediately()
                dismissAutocomplete(reset: true)
            }
        }
        .onChange(of: config.dockedInputBar) { wasDocked, isDocked in
            handleDockedInputBarToggle(wasDocked: wasDocked, isDocked: isDocked)
        }
        .onChange(of: config) { _, newConfig in
            interactionController.externalEditor = newConfig.externalEditor
            TerminalSurfaceBootstrapper.applyAppearance(config: newConfig, to: pane)
        }
        .onReceive(state.$workingDirectory.dropFirst()) { pwd in
            guard let pwd, !pwd.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return
            }
            handleBootTrigger(bootState.receivedShellReadySignal())
            if pane.hasCompletedInitialBoot {
                pane.markScrollbackDirty()
            }
            let resolvedURL: URL
            if pwd.lowercased().hasPrefix("file://"), let url = URL(string: pwd), url.isFileURL {
                resolvedURL = url.standardizedFileURL
            } else {
                resolvedURL = URL(fileURLWithPath: pwd, isDirectory: true).standardizedFileURL
            }
            onWorkingDirectoryChange(resolvedURL)
        }
        .onReceive(state.$lastCommandDurationNanos.dropFirst()) { durationNanos in
            guard let durationNanos else { return }
            let exitCode = state.lastCommandExitCode
            let submitted = lastSubmittedCommand
            lastSubmittedCommand = nil
            pane.hasError = (exitCode ?? 0) != 0

            if TerminalNotificationPolicy.shouldNotifyCommandCompletion(
                durationNanos: durationNanos,
                thresholdSeconds: config.notificationThresholdSeconds,
                hasCompletedInitialBoot: pane.hasCompletedInitialBoot
            ),
                TerminalNotificationPolicy.shouldDeliver(
                    notificationsEnabled: config.notificationsEnabled,
                    isAppActive: NSApp.isActive,
                    isTabActive: isFrontmostTab
                )
            {
                let payload = TerminalNotificationPolicy.makeCommandCompletionPayload(
                    workspaceName: workspaceName,
                    tabName: tab.name,
                    command: submitted,
                    exitCode: exitCode,
                    durationNanos: durationNanos
                )
                onNotify(payload, false)
            }
            handleCommandFinished()
        }
        .onReceive(state.$lastDesktopNotificationAt.dropFirst()) { timestamp in
            guard timestamp != nil,
                pane.hasCompletedInitialBoot,
                TerminalNotificationPolicy.shouldDeliver(
                    notificationsEnabled: config.notificationsEnabled,
                    isAppActive: NSApp.isActive,
                    isTabActive: isFrontmostTab
                )
            else {
                return
            }
            let payload = TerminalNotificationPolicy.makeTerminalMessagePayload(
                workspaceName: workspaceName,
                tabName: tab.name,
                title: state.lastDesktopNotificationTitle,
                body: state.lastDesktopNotificationBody,
                isAgentSession: isAgentNotificationSession
            )
            onNotify(payload, false)
        }
        .onReceive(state.$bellCount.dropFirst()) { count in
            guard count > 0,
                pane.hasCompletedInitialBoot,
                TerminalNotificationPolicy.shouldDeliver(
                    notificationsEnabled: config.notificationsEnabled,
                    isAppActive: NSApp.isActive,
                    isTabActive: isFrontmostTab
                )
            else {
                return
            }
            let payload = TerminalNotificationPolicy.makeTerminalMessagePayload(
                workspaceName: workspaceName,
                tabName: tab.name,
                title: nil,
                body: nil,
                isAgentSession: isAgentNotificationSession
            )
            onNotify(payload, true)
        }
        .onChange(of: state.title) { _, _ in
            if pane.hasCompletedInitialBoot {
                pane.markScrollbackDirty()
            }
            interactionController.invalidateBlockCache(clearHover: false)
        }
        .onChange(of: blockCopyRequest) { _, request in
            guard isFocused, let request else { return }
            performLatestBlockCopy(mode: request.mode)
        }
        .onChange(of: isSearchOpen) { _, open in
            if open {
                searchFocusRequestID = UUID()
                clearHoveredBlockImmediately()
                dismissAutocomplete(reset: true)
            } else {
                teardownSearchSession()
            }
        }
        .onChange(of: searchCommandRequest) { _, request in
            guard isFocused, let request else { return }
            handleSearchCommand(request)
        }
        .onDisappear {
            inputBridge.clearActiveOwnerIfNeeded(paneID: pane.id)
            pane.captureScrollbackForPersistence = nil
            pane.needsConfirmClose = nil
            interactionController.cancelPendingHoverCapture()
            clearBlockHoverTask?.cancel()
            hideBarGraceTask?.cancel()
            bootRevealTask?.cancel()
            bootSafetyTask?.cancel()
            autocompleteTask?.cancel()
            historySearchTask?.cancel()
            historySearchTask = nil
            historySearchState.close()
            seedHistoryTask?.cancel()
            seedHistoryTask = nil
            scrollbackSaveTask?.cancel()
            if searchState.hasQuery || !lastDispatchedSearchQuery.isEmpty {
                teardownSearchSession()
            } else {
                searchDebounceTask?.cancel()
                searchDebounceTask = nil
            }
        }
    }

    private var terminalOverlays: some View {
        ZStack(alignment: .topTrailing) {
            // Block-anchored floating 3-icon clipboard pill
            if let target = hoveredBlockTarget, !executionVisibility.isBarHidden, !isOverlayActive,
                !historySearchState.isOpen
            {
                BlockCopyPill(
                    block: target.block,
                    onCopy: { mode in performBlockCopy(block: target.block, mode: mode) },
                    onHoverChange: handlePillHoverChange
                )
                .padding(.top, target.anchorY)
                .padding(.trailing, 10)
                .transition(.opacity)
                .animation(
                    reduceMotion ? nil : .snappy(duration: 0.15, extraBounce: 0),
                    value: target.anchorY
                )
            }

            // Floating zero-reflow scrollback search pill (`⌘F` / `⌘G` / `⌘⇧G`)
            if isSearchOpen {
                TerminalSearchBar(
                    query: Binding(
                        get: { searchState.query },
                        set: { updateSearchQuery($0) }
                    ),
                    counterLabel: searchState.counterLabel,
                    isNoMatch: searchState.isNoMatch,
                    canNavigate: searchState.hasNavigableMatches,
                    focusRequestID: searchFocusRequestID,
                    onPrevious: { navigateSearch(.up) },
                    onNext: { navigateSearch(.down) },
                    onDismiss: dismissSearch
                )
                .padding(.top, 10)
                .padding(.trailing, 10)
            }

            // Calm bottom-left Cmd-hover link/file preview pill
            if let preview = hoveredLinkPreview {
                VStack {
                    Spacer()
                    HStack {
                        Text(preview)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(palette.sidebar)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .strokeBorder(palette.hairline, lineWidth: 1)
                            )
                        Spacer()
                    }
                }
                .padding(10)
                .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hoveredBlockTarget != nil)
    }

    // MARK: - Input Bar & PTY Handoff

    private func handleSubmitCommand(_ command: String) {
        dismissAutocomplete(reset: true)
        guard let sanitized = TerminalInputBarPolicy.sanitizedSubmission(command) else {
            return
        }
        commandHistory.append(sanitized)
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
        _ = state.paste(text: sanitized)
        _ = state.sendKey(.enter)

        hideBarGraceTask?.cancel()
        hideBarGraceTask = nil

        switch executionVisibility.beginCommand(sanitized) {
        case .none:
            break
        case .hideImmediately:
            pane.isCommandRunning = executionVisibility.isCommandInFlight
            interactionController.setDockedInputActive(false, on: state)
            if isFocused {
                inputBridge.isVisible = false
                inputBridge.isFocused = false
                state.requestFocus()
            }
        case .startGraceTimer:
            pane.isCommandRunning = executionVisibility.isCommandInFlight
            hideBarGraceTask = Task {
                try? await Task.sleep(
                    for: .milliseconds(CommandExecutionVisibilityState.graceDelayMilliseconds)
                )
                guard !Task.isCancelled else { return }
                if executionVisibility.graceTimerFired() {
                    interactionController.setDockedInputActive(false, on: state)
                    if tab.focusedPaneID == pane.id && state.isSurfaceVisible {
                        inputBridge.isVisible = false
                        inputBridge.isFocused = false
                        state.requestFocus()
                    }
                }
            }
        }
    }

    private func handleCommandFinished() {
        if pane.hasCompletedInitialBoot {
            pane.hasUserCommandActivity = true
        }
        pane.markScrollbackDirty()
        interactionController.invalidateBlockCache(clearHover: false)
        hideBarGraceTask?.cancel()
        hideBarGraceTask = nil
        let didRestoreBar = executionVisibility.commandFinished()
        pane.isCommandRunning = executionVisibility.isCommandInFlight
        interactionController.setDockedInputActive(shouldShowInputBar, on: state)
        interactionController.attachPlatformViewHooks(on: state, isActive: isVisibleInTab)
        if isFocused {
            syncInputBridge()
            if didRestoreBar {
                syncFocus()
            }
        }
        scheduleScrollbackSnapshotSave()
    }

    private func scheduleScrollbackSnapshotSave() {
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

    private func forwardCtrlCToPTY() {
        _ = state.sendKey(.c, modifiers: .ctrl)
    }

    private func syncInputBridge() {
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
            (state.attachedPlatformView as? ConchTerminalView)?.selectionRegion != nil
        }
        inputBridge.onCopyTerminalSelection = {
            (state.attachedPlatformView as? ConchTerminalView)?.copy(nil)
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

    private func syncAutocompleteBridgeState(_ newState: AutocompletePopoverState) {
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

    private func syncHistorySearchBridgeState(_ newState: HistorySearchState) {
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

    private var isFrontmostTab: Bool {
        isVisibleInTab && (state.attachedPlatformView?.window?.isKeyWindow ?? true)
    }

    private var isAgentNotificationSession: Bool {
        tab.kind == .agent
            || ((lastSubmittedCommand ?? pane.initialCommand)
                .map(TerminalInputBarPolicy.isAgentCommand) ?? false)
    }

    private func focusInputBarImmediately() {
        guard state.isSurfaceVisible,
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

    private func redirectTypingToInputBar(_ event: NSEvent) {
        guard state.isSurfaceVisible,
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

    private func restoreFocusFromLiveState() {
        guard tab.focusedPaneID == pane.id,
            state.isSurfaceVisible,
            !inputBridge.isOverlayActive,
            !historySearchState.isOpen
        else {
            if tab.focusedPaneID == pane.id && state.isSurfaceVisible {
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
            inputBridge.isFocused = true
            inputBridge.focusProxy.focusImmediately()
        } else {
            inputBridge.isFocused = false
            state.requestFocus()
        }
    }

    /// Live docked ↔ classic handoff. `shouldShowInputBar` flips on its own (hiding the persistent
    /// bar via `inputBridge.isVisible` per LP-002 and handing focus/`⌃R` back to Ghostty).
    /// Docked → Classic nudges idle zsh tabs with one Return so `_conch_precmd` immediately restores
    /// the user's real prompt; Classic → Docked never injects input (a half-typed raw command must
    /// not execute) and lets the next `precmd` resume suppression. Busy tabs stay untouched.
    private func handleDockedInputBarToggle(wasDocked: Bool, isDocked: Bool) {
        guard wasDocked, !isDocked else { return }
        guard usesShellIntegration,
            pane.hasCompletedInitialBoot,
            !executionVisibility.isBarHidden,
            !state.isMouseCaptured
        else {
            return
        }
        _ = state.sendKey(.enter)
    }

    private func syncFocus() {
        guard isFocused && !isOverlayActive && !inputBridge.isOverlayActive
            && !historySearchState.isOpen
        else {
            if isFocused {
                inputBridge.isFocused = false
            }
            return
        }

        if TerminalInputBarPolicy.shouldFocusBar(
            isActive: isFocused,
            isOverlayActive: isOverlayActive || inputBridge.isOverlayActive,
            isBarVisible: shouldShowInputBar
        ) {
            DispatchQueue.main.async {
                if !historySearchState.isOpen,
                    !inputBridge.isOverlayActive,
                    tab.focusedPaneID == pane.id,
                    state.isSurfaceVisible,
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
            state.requestFocus()
        }
    }

    // MARK: - Autocomplete

    private func handleDraftChange(_ newDraft: String) {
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

    private func scheduleAutocompleteQuery(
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
            !state.isMouseCaptured,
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
                state.isSurfaceVisible,
                pane.wantsDockedInputBar,
                !inputBridge.isOverlayActive,
                !state.isMouseCaptured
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

    private func handleAutocompleteTab() {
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

    private func handleAutocompleteEnter() -> Bool {
        guard autocompleteState.shouldAcceptOnEnter, let item = autocompleteState.selectedItem
        else {
            dismissAutocomplete(reset: true)
            return false
        }
        acceptCompletion(item)
        return true
    }

    private func handleAutocompleteEscape() -> Bool {
        guard autocompleteState.isVisible else { return false }
        autocompleteTask?.cancel()
        autocompleteTask = nil
        autocompleteState.dismiss(forDraft: inputDraft)
        return true
    }

    private func acceptCompletion(_ item: CompletionItem) {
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

    private func dismissAutocomplete(reset: Bool) {
        autocompleteTask?.cancel()
        autocompleteTask = nil
        if reset {
            autocompleteState.reset()
        } else {
            autocompleteState.dismiss(forDraft: inputDraft)
        }
    }

    // MARK: - Reverse Fuzzy History Search (⌃R)

    private func openHistorySearch() {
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

    private func updateHistorySearchQuery(_ rawQuery: String) {
        let previous = historySearchState.query
        historySearchState.updateQuery(rawQuery)
        guard historySearchState.query != previous else { return }
        scheduleHistorySearchQuery(debounceMilliseconds: 25)
    }

    private func changeHistorySearchScope(_ newScope: HistorySearchScope) {
        historySearchState.setScope(newScope)
        historySearchFocusRequest = HistorySearchFocusRequest(selectAll: false)
        scheduleHistorySearchQuery(debounceMilliseconds: 0)
    }

    private func scheduleHistorySearchQuery(debounceMilliseconds: Int) {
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
                state.isSurfaceVisible,
                pane.wantsDockedInputBar,
                !inputBridge.isOverlayActive
            else {
                return
            }

            historySearchState.applyResults(results)
        }
    }

    private func acceptHistorySearchResult(_ result: HistorySearchResult) {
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
            if tab.focusedPaneID == pane.id && state.isSurfaceVisible && pane.wantsDockedInputBar
                && !inputBridge.isOverlayActive && !historySearchState.isOpen
            {
                inputBridge.focusProxy.focusAtEnd()
            }
        }
    }

    private func acceptSelectedHistorySearchResult() {
        if let selected = historySearchState.selectedResult {
            acceptHistorySearchResult(selected)
        } else {
            cancelHistorySearch()
        }
    }

    private func cancelHistorySearch() {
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
            if tab.focusedPaneID == pane.id && state.isSurfaceVisible && pane.wantsDockedInputBar
                && !inputBridge.isOverlayActive && !historySearchState.isOpen
            {
                inputBridge.focusProxy.focusAtEnd()
            }
        }
    }

    private func dismissHistorySearchSilently() {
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

    private func seedTabHistoryIfNeeded() {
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
        }
    }

    // MARK: - Boot Veil Readiness

    private func armBootSafetyTimeoutIfNeeded() {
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

    private func handleBootTrigger(_ trigger: TerminalSurfaceBootState.Trigger) {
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

    private func completeInitialBoot() {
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

    private func configureInteractionController() {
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
        interactionController.attach(to: state)

        // Ensure platform-view hooks attach once makeNSView has installed ConchTerminalView.
        DispatchQueue.main.async {
            interactionController.setDockedInputActive(pane.wantsDockedInputBar, on: state)
            interactionController.attachPlatformViewHooks(on: state, isActive: state.isSurfaceVisible)
        }
    }

    private func scheduleSurfaceGeometrySync() {
        DispatchQueue.main.async {
            guard state.isSurfaceVisible,
                let terminalView = state.attachedPlatformView as? ConchTerminalView
            else {
                return
            }
            terminalView.syncSurfaceGeometry()
        }
    }

    private func handleHoveredBlockChange(_ target: HoveredBlockTarget?, immediate: Bool) {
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

    private func handlePillHoverChange(_ hovering: Bool) {
        isPillHovered = hovering
        if hovering {
            clearBlockHoverTask?.cancel()
            clearBlockHoverTask = nil
        } else {
            scheduleClearHoveredBlock()
        }
    }

    private func scheduleClearHoveredBlock() {
        clearBlockHoverTask?.cancel()
        clearBlockHoverTask = Task {
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled, !isPillHovered else { return }
            hoveredBlockTarget = nil
        }
    }

    private func clearHoveredBlockImmediately() {
        clearBlockHoverTask?.cancel()
        clearBlockHoverTask = nil
        if isPillHovered {
            isPillHovered = false
        }
        if hoveredBlockTarget != nil {
            hoveredBlockTarget = nil
        }
    }

    private func performLatestBlockCopy(mode: BlockCopyMode) {
        _ = interactionController.copyLatestBlock(mode: mode)
    }

    @discardableResult
    private func performBlockCopy(block: IndexedCommandBlock, mode: BlockCopyMode) -> Bool {
        interactionController.copyBlock(block, mode: mode) != nil
    }

    // MARK: - Scrollback Search

    private func handleSearchCommand(_ request: AppState.SearchCommandRequest) {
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

    private func updateSearchQuery(_ rawQuery: String) {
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

    private func navigateSearch(_ direction: TerminalSearchDirection) {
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

    private func dismissSearch() {
        teardownSearchSession()
        onCloseSearch()
    }

    private func teardownSearchSession() {
        searchDebounceTask?.cancel()
        searchDebounceTask = nil
        lastDispatchedSearchQuery = ""
        interactionController.endSearch()
        searchState.reset()
    }

    private func handleSearchEvent(_ event: TerminalSearchEvent) {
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

@MainActor
private struct BlockCopyPill: View {
    let block: IndexedCommandBlock
    let onCopy: (BlockCopyMode) -> Bool
    let onHoverChange: (Bool) -> Void

    @State private var hoveredButton: BlockCopyMode?
    @State private var copiedMode: BlockCopyMode?
    @State private var copiedResetTask: Task<Void, Never>?
    @Namespace private var hoverSegmentNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.conchPalette) private var palette

    private var motionAnimation: Animation? {
        reduceMotion ? nil : ConchTheme.tabAnimation
    }

    var body: some View {
        HStack(spacing: 4) {
            iconButton(
                symbol: "pencil.and.list.clipboard",
                mode: .command,
                label: "Copy Command",
                help: "Copy Command"
            )

            palette.hairline.frame(width: 1, height: 11)

            iconButton(
                symbol: "list.clipboard",
                mode: .output,
                label: "Copy Output",
                help: "Copy Output"
            )

            palette.hairline.frame(width: 1, height: 11)

            iconButton(
                symbol: "document.on.clipboard",
                mode: .all,
                label: "Copy Command & Output",
                help: "Copy Command & Output (⌘⇧C)"
            )
        }
        .padding(3)
        .frame(height: 28)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(palette.elevated)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(palette.hairlineElevated, lineWidth: 1)
        )
        .shadow(color: .black.opacity(palette.popoverShadowOpacity), radius: 8, y: 2)
        .contentShape(Rectangle())
        .animation(motionAnimation, value: hoveredButton)
        .animation(reduceMotion ? nil : .snappy(duration: 0.12, extraBounce: 0), value: copiedMode)
        .onHover { hovering in
            if !hovering {
                hoveredButton = nil
            }
            onHoverChange(hovering)
        }
        .onChange(of: block) { _, _ in
            clearCopiedFeedback()
        }
        .onDisappear {
            clearCopiedFeedback()
        }
    }

    private func iconButton(
        symbol: String,
        mode: BlockCopyMode,
        label: String,
        help: String
    ) -> some View {
        let isHovered = hoveredButton == mode
        let isCopied = copiedMode == mode

        return Button {
            guard onCopy(mode) else { return }
            triggerCopiedFeedback(for: mode)
        } label: {
            Image(systemName: isCopied ? "checkmark" : symbol)
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(
                    (isHovered || isCopied) ? palette.textPrimary : palette.textSecondary
                )
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .frame(width: 26, height: 22)
                .background {
                    if isHovered {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(palette.activeRow)
                            .overlay(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .strokeBorder(palette.hairline, lineWidth: 1)
                            )
                            .matchedGeometryEffect(
                                id: "blockCopyHoverSegment", in: hoverSegmentNamespace)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(label)
        .onHover { hovering in
            if hovering {
                hoveredButton = mode
            } else if hoveredButton == mode {
                hoveredButton = nil
            }
        }
    }

    private func triggerCopiedFeedback(for mode: BlockCopyMode) {
        copiedResetTask?.cancel()
        copiedMode = mode
        copiedResetTask = Task {
            try? await Task.sleep(for: .milliseconds(550))
            guard !Task.isCancelled else { return }
            copiedMode = nil
        }
    }

    private func clearCopiedFeedback() {
        copiedResetTask?.cancel()
        copiedResetTask = nil
        copiedMode = nil
    }
}
