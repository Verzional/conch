import Combine
import GhosttyTerminal
import SwiftUI

@MainActor
struct TerminalLeafView: View {
    let tab: TerminalTab
    let workspaceID: UUID
    let workspaceName: String
    let workingDirectory: URL
    let isActive: Bool
    let config: ConchConfig
    let isOverlayActive: Bool
    let isSearchOpen: Bool
    let searchCommandRequest: AppState.SearchCommandRequest?
    let sessionStore: SQLiteSessionStore
    let persistsSession: Bool
    let inputBridge: ActiveTerminalInputBridge
    let blockCopyRequest: AppState.BlockCopyRequest?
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
        tab: TerminalTab,
        workspaceID: UUID,
        workspaceName: String = "",
        workingDirectory: URL,
        isActive: Bool,
        config: ConchConfig,
        isOverlayActive: Bool,
        isSearchOpen: Bool = false,
        searchCommandRequest: AppState.SearchCommandRequest? = nil,
        sessionStore: SQLiteSessionStore,
        persistsSession: Bool = true,
        inputBridge: ActiveTerminalInputBridge,
        blockCopyRequest: AppState.BlockCopyRequest? = nil,
        onCloseSearch: @escaping () -> Void = {},
        onSpawnPreset: @escaping (String?) -> Void = { _ in },
        onWorkingDirectoryChange: @escaping (URL) -> Void = { _ in },
        onNotify: @escaping (TerminalNotificationPayload, Bool) -> Void = { _, _ in }
    ) {
        self.tab = tab
        self.workspaceID = workspaceID
        self.workspaceName = workspaceName
        self.workingDirectory = workingDirectory
        self.isActive = isActive
        self.config = config
        self.isOverlayActive = isOverlayActive
        self.isSearchOpen = isSearchOpen
        self.searchCommandRequest = searchCommandRequest
        self.sessionStore = sessionStore
        self.persistsSession = persistsSession
        self.inputBridge = inputBridge
        self.blockCopyRequest = blockCopyRequest
        self.onCloseSearch = onCloseSearch
        self.onSpawnPreset = onSpawnPreset
        self.onWorkingDirectoryChange = onWorkingDirectoryChange
        self.onNotify = onNotify
        self._state = ObservedObject(wrappedValue: tab.terminalState)
        let sanitizedInitialCommand =
            TerminalInputBarPolicy.sanitizedSubmission(tab.initialCommand ?? "")
        let hasInitialCommand = sanitizedInitialCommand != nil
        self._lastSubmittedCommand = State(initialValue: sanitizedInitialCommand)
        let initialCommandAlreadyFinished =
            tab.terminalState.lastCommandDurationNanos != nil
            || tab.terminalState.lastCommandExitCode != nil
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
                initiallyReady: tab.hasCompletedInitialBoot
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
            tabKind: tab.kind,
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

    private var autocompleteFont: Font {
        let clamped = min(13.0, max(11.5, ConchConfig.clampedFontSize(config.fontSize) - 0.5))
        return TerminalConfigAdapter.monospacedFont(for: config, size: CGFloat(clamped))
    }

    private var autocompleteLeadingInset: CGFloat {
        let base = TerminalConfigAdapter.windowPaddingX
        let width = inputBridge.prefixWidth
        guard width > 0 else { return base }
        return min(base + width + 8, 220)
    }

    private var reservedInputBarHeight: CGFloat {
        let activeBarHeight =
            isActive ? inputBridge.barHeight : TerminalInputDockLayout.restingReservedHeight
        return TerminalInputDockLayout.reservedBottomHeight(
            shouldShowInputBar: shouldShowInputBar,
            isActive: isActive,
            activeBarHeight: activeBarHeight
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                TerminalSurfaceView(context: state)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    .opacity(isActive ? 1 : 0)
                    .animation(nil, value: isActive)
                    .allowsHitTesting(isActive)

                if isActive && !bootState.isReady {
                    TerminalConfigAdapter.backgroundColor(for: config)
                        .allowsHitTesting(false)
                        .transaction { $0.animation = nil }
                }

                if isActive {
                    terminalOverlays
                }

                if isActive && shouldShowInputBar && !isOverlayActive && !historySearchState.isOpen
                    && autocompleteState.isVisible
                {
                    AutocompletePopoverView(
                        items: autocompleteState.items,
                        selectedIndex: autocompleteState.selectedIndex,
                        font: autocompleteFont,
                        onAccept: acceptCompletion
                    )
                    .padding(.leading, autocompleteLeadingInset)
                    .padding(.bottom, 6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .transition(.opacity)
                }

                if isActive && shouldShowInputBar && !isOverlayActive && historySearchState.isOpen {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture {
                            cancelHistorySearch()
                        }

                    HistorySearchPopoverView(
                        query: Binding(
                            get: { historySearchState.query },
                            set: { updateHistorySearchQuery($0) }
                        ),
                        scope: historySearchState.scope,
                        results: historySearchState.results,
                        selectedIndex: historySearchState.selectedIndex,
                        font: autocompleteFont,
                        focusRequest: historySearchFocusRequest,
                        onScopeChange: changeHistorySearchScope,
                        onMoveUp: { historySearchState.moveUp() },
                        onMoveDown: { historySearchState.moveDown() },
                        onStepNext: { historySearchState.stepNext() },
                        onAccept: acceptHistorySearchResult,
                        onAcceptSelected: acceptSelectedHistorySearchResult,
                        onCancel: cancelHistorySearch
                    )
                    .padding(.leading, TerminalConfigAdapter.windowPaddingX)
                    .padding(.trailing, TerminalConfigAdapter.windowPaddingX)
                    .padding(.bottom, 6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .transition(.opacity)
                }
            }

            if reservedInputBarHeight > 0 {
                // Lightweight spacer reserves exact space beneath TerminalSurfaceView for the
                // window's single persistent TerminalInputBar (keeping inactive tabs pinned at
                // resting height for zero PTY SIGWINCH on tab switch).
                Color.clear
                    .frame(height: reservedInputBarHeight)
                    .allowsHitTesting(false)
            }
        }
        .onAppear {
            TerminalSurfaceBootstrapper.configureIfNeeded(
                tab: tab,
                workingDirectory: workingDirectory,
                config: config,
                isActive: isActive
            )
            configureInteractionController()
            if persistsSession {
                let controller = interactionController
                tab.captureScrollbackForPersistence = { [weak controller] in
                    controller?.captureScrollbackForPersistence() ?? .skipped
                }
            }
            if !hasReconciledInitialCommand {
                hasReconciledInitialCommand = true
                if executionVisibility.isBarHidden,
                    state.lastCommandDurationNanos != nil || state.lastCommandExitCode != nil
                {
                    tab.hasError = (state.lastCommandExitCode ?? 0) != 0
                    handleCommandFinished()
                }
            }
            if state.isSurfaceVisible != isActive {
                state.isSurfaceVisible = isActive
            }
            seedTabHistoryIfNeeded()
            armBootSafetyTimeoutIfNeeded()
            if isActive {
                syncInputBridge()
            }
            syncFocus()
        }
        .onChange(of: isActive) { _, active in
            state.isSurfaceVisible = active
            interactionController.invalidateBlockCache(clearHover: true)
            interactionController.setDockedInputActive(shouldShowInputBar, on: state)
            interactionController.setBlockHoverSuppressed(executionVisibility.isBarHidden)
            interactionController.attachPlatformViewHooks(on: state, isActive: active)
            if active {
                if tab.hasCompletedInitialBoot && !bootState.isReady {
                    completeInitialBoot()
                } else {
                    armBootSafetyTimeoutIfNeeded()
                }
                syncInputBridge()
                scheduleSurfaceGeometrySync()
                syncFocus()
            } else {
                hoveredLinkPreview = nil
                clearHoveredBlockImmediately()
                dismissAutocomplete(reset: true)
                dismissHistorySearchSilently()
                if searchState.hasQuery || !lastDispatchedSearchQuery.isEmpty {
                    teardownSearchSession()
                }
            }
        }
        .onChange(of: isOverlayActive) { _, overlayActive in
            if overlayActive {
                if isActive {
                    inputBridge.isFocused = false
                }
                clearHoveredBlockImmediately()
                dismissAutocomplete(reset: true)
                dismissHistorySearchSilently()
            } else if isActive {
                syncFocus()
            }
        }
        .onChange(of: inputDraft) { _, newDraft in
            handleDraftChange(newDraft)
        }
        .onChange(of: activeFolderName) { _, newFolder in
            if isActive && inputBridge.activeTabID == tab.id && inputBridge.folderName != newFolder
            {
                inputBridge.folderName = newFolder
            }
        }
        .onChange(of: autocompleteState.isVisible) { _, visible in
            if isActive && inputBridge.activeTabID == tab.id
                && inputBridge.isAutocompleteVisible != visible
            {
                inputBridge.isAutocompleteVisible = visible
            }
        }
        .onChange(of: shouldShowInputBar) { _, visible in
            interactionController.setDockedInputActive(visible, on: state)
            if !visible {
                dismissAutocomplete(reset: true)
                dismissHistorySearchSilently()
            }
            if isActive {
                syncInputBridge()
                scheduleSurfaceGeometrySync()
                syncFocus()
            }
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
            TerminalSurfaceBootstrapper.applyAppearance(config: newConfig, to: tab)
        }
        .onReceive(state.$workingDirectory.dropFirst()) { pwd in
            guard let pwd, !pwd.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return
            }
            handleBootTrigger(bootState.receivedShellReadySignal())
            if tab.hasCompletedInitialBoot {
                tab.markScrollbackDirty()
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
            tab.hasError = (exitCode ?? 0) != 0

            if TerminalNotificationPolicy.shouldNotifyCommandCompletion(
                durationNanos: durationNanos,
                thresholdSeconds: config.notificationThresholdSeconds,
                hasCompletedInitialBoot: tab.hasCompletedInitialBoot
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
                tab.hasCompletedInitialBoot,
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
                body: state.lastDesktopNotificationBody
            )
            onNotify(payload, false)
        }
        .onReceive(state.$bellCount.dropFirst()) { count in
            guard count > 0,
                tab.hasCompletedInitialBoot,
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
                body: nil
            )
            onNotify(payload, true)
        }
        .onChange(of: state.title) { _, _ in
            if tab.hasCompletedInitialBoot {
                tab.markScrollbackDirty()
            }
            interactionController.invalidateBlockCache(clearHover: false)
        }
        .onChange(of: blockCopyRequest) { _, request in
            guard isActive, let request else { return }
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
            guard isActive, let request else { return }
            handleSearchCommand(request)
        }
        .onDisappear {
            inputBridge.clearActiveOwnerIfNeeded(tabID: tab.id)
            tab.captureScrollbackForPersistence = nil
            clearBlockHoverTask?.cancel()
            hideBarGraceTask?.cancel()
            bootRevealTask?.cancel()
            bootSafetyTask?.cancel()
            autocompleteTask?.cancel()
            historySearchTask?.cancel()
            historySearchTask = nil
            historySearchState.close()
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
        tab.hasUserCommandActivity = true
        tab.markScrollbackDirty()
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
            interactionController.setDockedInputActive(false, on: state)
            if isActive {
                inputBridge.isVisible = false
                inputBridge.isFocused = false
            }
            state.requestFocus()
        case .startGraceTimer:
            hideBarGraceTask = Task {
                try? await Task.sleep(
                    for: .milliseconds(CommandExecutionVisibilityState.graceDelayMilliseconds)
                )
                guard !Task.isCancelled else { return }
                if executionVisibility.graceTimerFired() {
                    interactionController.setDockedInputActive(false, on: state)
                    if isActive {
                        inputBridge.isVisible = false
                        inputBridge.isFocused = false
                    }
                    state.requestFocus()
                }
            }
        }
    }

    private func handleCommandFinished() {
        if tab.hasCompletedInitialBoot {
            tab.hasUserCommandActivity = true
        }
        tab.markScrollbackDirty()
        interactionController.invalidateBlockCache(clearHover: false)
        hideBarGraceTask?.cancel()
        hideBarGraceTask = nil
        let didRestoreBar = executionVisibility.commandFinished()
        interactionController.setDockedInputActive(shouldShowInputBar, on: state)
        interactionController.attachPlatformViewHooks(on: state, isActive: isActive)
        if isActive {
            syncInputBridge()
        }
        if didRestoreBar {
            syncFocus()
        }
        scheduleScrollbackSnapshotSave()
    }

    private func scheduleScrollbackSnapshotSave() {
        guard persistsSession, tab.hasCompletedInitialBoot else { return }
        scrollbackSaveTask?.cancel()
        let store = sessionStore
        let tabID = tab.id
        scrollbackSaveTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            let capturedGeneration = tab.scrollbackGeneration
            let hasActivity = tab.hasUserCommandActivity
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
                // actually ran commands in this tab (e.g. `clear`).
                if (content?.isEmpty ?? true) && !hasActivity {
                    return false
                }
                return await store.saveTabScrollback(content, for: tabID)
            }.value

            guard persisted, !Task.isCancelled else { return }
            tab.markScrollbackPersisted(generation: capturedGeneration)
        }
    }

    private func forwardCtrlCToPTY() {
        _ = state.sendKey(.c, modifiers: .ctrl)
    }

    private func syncInputBridge() {
        guard isActive else { return }
        inputBridge.activeTabID = tab.id
        inputBridge.isVisible = shouldShowInputBar
        inputBridge.folderName = activeFolderName
        if inputBridge.draft != inputDraft {
            inputBridge.draft = inputDraft
        }
        inputBridge.isAutocompleteVisible = autocompleteState.isVisible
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
    }

    private var isFrontmostTab: Bool {
        isActive && (state.attachedPlatformView?.window?.isKeyWindow ?? true)
    }

    private func focusInputBarImmediately() {
        guard isActive, !isOverlayActive, !historySearchState.isOpen, shouldShowInputBar else {
            return
        }
        inputBridge.isFocused = true
        inputBridge.focusProxy.focusImmediately()
    }

    private func redirectTypingToInputBar(_ event: NSEvent) {
        guard isActive, !isOverlayActive, !historySearchState.isOpen, shouldShowInputBar else {
            return
        }
        inputBridge.isFocused = true
        inputBridge.focusProxy.focusAndHandleKeyEvent(event)
    }

    /// Live docked ↔ classic handoff. `shouldShowInputBar` flips on its own (hiding the persistent
    /// bar via `inputBridge.isVisible` per LP-002 and handing focus/`⌃R` back to Ghostty).
    /// Docked → Classic nudges idle zsh tabs with one Return so `_conch_precmd` immediately restores
    /// the user's real prompt; Classic → Docked never injects input (a half-typed raw command must
    /// not execute) and lets the next `precmd` resume suppression. Busy tabs stay untouched.
    private func handleDockedInputBarToggle(wasDocked: Bool, isDocked: Bool) {
        guard wasDocked, !isDocked else { return }
        guard usesShellIntegration,
            tab.hasCompletedInitialBoot,
            !executionVisibility.isBarHidden,
            !state.isMouseCaptured
        else {
            return
        }
        _ = state.sendKey(.enter)
    }

    private func syncFocus() {
        guard isActive && !isOverlayActive && !historySearchState.isOpen else {
            if isActive {
                inputBridge.isFocused = false
            }
            return
        }

        if TerminalInputBarPolicy.shouldFocusBar(
            isActive: isActive,
            isOverlayActive: isOverlayActive,
            isBarVisible: shouldShowInputBar
        ) {
            DispatchQueue.main.async {
                if !historySearchState.isOpen,
                    TerminalInputBarPolicy.shouldFocusBar(
                        isActive: isActive,
                        isOverlayActive: isOverlayActive,
                        isBarVisible: shouldShowInputBar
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

        guard isActive,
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
                isActive,
                shouldShowInputBar,
                !isOverlayActive,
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
        if isActive && inputBridge.activeTabID == tab.id {
            inputBridge.draft = updated
            inputBridge.isAutocompleteVisible = false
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
        guard isActive, shouldShowInputBar, !isOverlayActive else { return }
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

        guard historySearchState.isOpen, isActive, shouldShowInputBar, !isOverlayActive else {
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
                isActive,
                shouldShowInputBar,
                !isOverlayActive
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
        if isActive && inputBridge.activeTabID == tab.id {
            inputBridge.draft = result.command
            inputBridge.isFocused = true
        }
        DispatchQueue.main.async {
            if isActive && shouldShowInputBar && !isOverlayActive && !historySearchState.isOpen {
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
        if isActive && inputBridge.activeTabID == tab.id {
            if inputBridge.draft != restored {
                inputBridge.draft = restored
            }
            inputBridge.isFocused = true
        }
        DispatchQueue.main.async {
            if isActive && shouldShowInputBar && !isOverlayActive && !historySearchState.isOpen {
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
        if isActive && inputBridge.activeTabID == tab.id && inputBridge.draft != restored {
            inputBridge.draft = restored
        }
    }

    private func seedTabHistoryIfNeeded() {
        guard !hasLoadedTabHistory else { return }
        hasLoadedTabHistory = true
        let store = sessionStore
        let tabID = tab.id
        let wsID = workspaceID
        Task {
            var persisted = await store.tabHistory(tabID: tabID, limit: commandHistory.capacity)
            if persisted.isEmpty {
                // New tabs (`⌘T`) and `conch spawn` tabs inherit the workspace's recent commands.
                persisted = await store.workspaceHistory(
                    workspaceID: wsID,
                    limit: commandHistory.capacity
                )
            }
            guard !persisted.isEmpty else { return }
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
        tab.hasCompletedInitialBoot = true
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
            if !shouldShowInputBar && isActive {
                inputBridge.isFocused = false
            }
        }
        interactionController.onEnsureInputBarFocused = {
            focusInputBarImmediately()
        }
        interactionController.onPlainClickFocusInputBar = {
            focusInputBarImmediately()
        }
        interactionController.onRedirectTypingToInputBar = { event in
            redirectTypingToInputBar(event)
        }
        interactionController.onRestoreFocusAfterCommandClick = {
            syncFocus()
        }
        interactionController.onSurfaceNonZeroLayout = {
            handleBootTrigger(bootState.surfaceDidLayoutNonZero())
        }
        interactionController.onRawPTYInput = {
            if tab.hasCompletedInitialBoot {
                tab.markScrollbackDirty()
            }
        }
        interactionController.onSearchEvent = { event in
            handleSearchEvent(event)
        }
        interactionController.attach(to: state)

        // Ensure platform-view hooks attach once makeNSView has installed ConchTerminalView.
        DispatchQueue.main.async {
            interactionController.setDockedInputActive(shouldShowInputBar, on: state)
            interactionController.attachPlatformViewHooks(on: state, isActive: isActive)
        }
    }

    private func scheduleSurfaceGeometrySync() {
        DispatchQueue.main.async {
            guard isActive,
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
        .shadow(color: .black.opacity(0.4), radius: 8, y: 2)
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
