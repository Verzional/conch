import Combine
import GhosttyTerminal
import SwiftUI

// MARK: - Terminal Leaf View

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
    let effectiveTheme: ResolvedConchTheme
    let isOverlayActive: Bool
    let isSearchOpen: Bool
    let searchCommandRequest: AppState.SearchCommandRequest?
    let sessionStore: SQLiteSessionStore
    let persistsSession: Bool
    let inputBridge: ActiveTerminalInputBridge
    let blockCopyRequest: AppState.BlockCopyRequest?
    let clearScrollbackRequest: AppState.ClearScrollbackRequest?
    let onFocusPane: () -> Void
    let onCloseSearch: () -> Void
    let onOpenSearch: () -> Void
    let onRequestClearScrollback: () -> Void
    let onSplitPane: (SplitAxis) -> Void
    let onMovePaneToNewTab: (() -> Void)?
    let onRequestCloseFocusedPane: () -> Void
    let onSurfaceClosed: ((Bool) -> Void)?
    let onSpawnPreset: (String?) -> Void
    let onWorkingDirectoryChange: (URL) -> Void
    let onNotify: (TerminalNotificationPayload, Bool) -> Void

    @ObservedObject private var state: TerminalViewState
    @State private var mountToken = UUID()
    @State var interactionController = TerminalInteractionController()
    @State var hoveredLinkPreview: String?
    @State var hoveredBlockTarget: HoveredBlockTarget?
    @State var isPillHovered = false
    @State var clearBlockHoverTask: Task<Void, Never>?

    @State var inputDraft = ""
    @State var commandHistory = CommandHistoryRing()
    @State var hasLoadedTabHistory = false
    @State var seedHistoryTask: Task<Void, Never>?
    @State var executionVisibility: CommandExecutionVisibilityState
    @State private var hasReconciledInitialCommand = false
    @State var hideBarGraceTask: Task<Void, Never>?
    @State var bootState: TerminalSurfaceBootState
    @State var bootRevealTask: Task<Void, Never>?
    @State var bootSafetyTask: Task<Void, Never>?
    @State var autocompleteState = AutocompletePopoverState()
    @State var autocompleteTask: Task<Void, Never>?
    @State var historySearchState = HistorySearchState()
    @State var historySearchTask: Task<Void, Never>?
    @State var historySearchFocusRequest = HistorySearchFocusRequest(selectAll: true)
    @State var scrollbackSaveTask: Task<Void, Never>?
    @State var searchState = TerminalSearchState()
    @State var searchDebounceTask: Task<Void, Never>?
    @State var searchFocusRequestID = UUID()
    @State var lastDispatchedSearchQuery = ""
    @State var lastSubmittedCommand: String?
    @State var lastObservedSurfaceRows: Int = 0
    @State var verticalGrowAnchorTask: Task<Void, Never>?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.conchPalette) private var palette

    // MARK: Initialization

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
        effectiveTheme: ResolvedConchTheme? = nil,
        isOverlayActive: Bool,
        isSearchOpen: Bool = false,
        searchCommandRequest: AppState.SearchCommandRequest? = nil,
        sessionStore: SQLiteSessionStore,
        persistsSession: Bool = true,
        inputBridge: ActiveTerminalInputBridge,
        blockCopyRequest: AppState.BlockCopyRequest? = nil,
        clearScrollbackRequest: AppState.ClearScrollbackRequest? = nil,
        onFocusPane: @escaping () -> Void = {},
        onCloseSearch: @escaping () -> Void = {},
        onOpenSearch: @escaping () -> Void = {},
        onRequestClearScrollback: @escaping () -> Void = {},
        onSplitPane: @escaping (SplitAxis) -> Void = { _ in },
        onMovePaneToNewTab: (() -> Void)? = nil,
        onRequestCloseFocusedPane: @escaping () -> Void = {},
        onSurfaceClosed: ((Bool) -> Void)? = nil,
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
        self.effectiveTheme = effectiveTheme ?? .builtIn(config.theme)
        self.isOverlayActive = isOverlayActive
        self.isSearchOpen = isSearchOpen
        self.searchCommandRequest = searchCommandRequest
        self.sessionStore = sessionStore
        self.persistsSession = persistsSession
        self.inputBridge = inputBridge
        self.blockCopyRequest = blockCopyRequest
        self.clearScrollbackRequest = clearScrollbackRequest
        self.onFocusPane = onFocusPane
        self.onCloseSearch = onCloseSearch
        self.onOpenSearch = onOpenSearch
        self.onRequestClearScrollback = onRequestClearScrollback
        self.onSplitPane = onSplitPane
        self.onMovePaneToNewTab = onMovePaneToNewTab
        self.onRequestCloseFocusedPane = onRequestCloseFocusedPane
        self.onSurfaceClosed = onSurfaceClosed
        self.onSpawnPreset = onSpawnPreset
        self.onWorkingDirectoryChange = onWorkingDirectoryChange
        self.onNotify = onNotify
        self._state = ObservedObject(wrappedValue: pane.terminalState)
        var initialHistory = CommandHistoryRing()
        for entry in pane.commandHistory {
            initialHistory.append(entry)
        }
        self._commandHistory = State(initialValue: initialHistory)
        self._inputDraft = State(initialValue: pane.inputDraft)
        let sanitizedInitialCommand =
            TerminalInputBarPolicy.sanitizedSubmission(pane.initialCommand ?? "")
        let hasInitialCommand = sanitizedInitialCommand != nil
        self._lastSubmittedCommand = State(initialValue: sanitizedInitialCommand)
        let initialCommandAlreadyFinished =
            pane.terminalState.lastCommandDurationNanos != nil
            || pane.terminalState.lastCommandExitCode != nil
        let initiallyRunningCommand =
            pane.hasCompletedInitialBoot
            ? pane.isCommandRunning
            : (pane.isCommandRunning || (hasInitialCommand && !initialCommandAlreadyFinished))
        self._executionVisibility = State(
            initialValue: CommandExecutionVisibilityState(
                initiallyRunningCommand: initiallyRunningCommand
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

    // MARK: Derived Surface State

    var activeShell: SupportedShell {
        ConchShellIntegration.classify(
            defaultShell: config.normalizedDefaultShell,
            userEnvironment: ProcessInfo.processInfo.environment
        )
    }

    var shouldShowInputBar: Bool {
        TerminalInputBarPolicy.shouldShowBar(
            tabKind: pane.kind,
            isCommandHidden: executionVisibility.isBarHidden,
            isMouseCaptured: state.isMouseCaptured,
            isDockedInputEnabled: config.dockedInputBar,
            supportsShellIntegration: usesShellIntegration
        )
    }

    /// Whether this tab's shell runs Conch's shell integration (and therefore reads the live mode file).
    var usesShellIntegration: Bool {
        ConchShellIntegration.isIntegrationAvailable(
            defaultShell: config.normalizedDefaultShell,
            userEnvironment: ProcessInfo.processInfo.environment
        )
    }

    var activeFolderName: String {
        TerminalInputBarPolicy.displayFolderName(
            liveWorkingDirectory: state.workingDirectory,
            fallbackWorkingDirectory: workingDirectory
        )
    }

    var activeFolderFullPath: String {
        TerminalInputBarPolicy.displayFullPath(
            liveWorkingDirectory: state.workingDirectory,
            fallbackWorkingDirectory: workingDirectory
        )
    }

    var effectiveWorkingDirectoryURL: URL {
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

    private struct AppearanceKey: Equatable {
        let config: ConchConfig
        let effectiveTheme: ResolvedConchTheme
    }

    private var appearanceKey: AppearanceKey {
        AppearanceKey(config: config, effectiveTheme: effectiveTheme)
    }

    private var isFrontmostTab: Bool {
        isVisibleInTab && (pane.platformView?.window?.isKeyWindow ?? true)
    }

    private var isAgentNotificationSession: Bool {
        tab.kind == .agent
            || ((lastSubmittedCommand ?? pane.initialCommand)
                .map(TerminalInputBarPolicy.isAgentCommand) ?? false)
    }

    // MARK: Body & Lifecycle

    var body: some View {
        ZStack {
            PersistentTerminalSurfaceHost(
                pane: pane,
                state: state,
                onPlatformViewAttached: { _ in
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
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .opacity(isVisibleInTab ? 1 : 0)
            .animation(nil, value: isVisibleInTab)
            .allowsHitTesting(isVisibleInTab)

            if isVisibleInTab && !bootState.isReady {
                TerminalConfigAdapter.backgroundColor(for: config, theme: effectiveTheme)
                    .opacity(ConchConfig.clampedBackgroundOpacity(config.backgroundOpacity))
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
        .onAppear(perform: handleOnAppear)
        .onChange(of: isVisibleInTab) { _, visible in
            state.isSurfaceVisible = visible
            interactionController.invalidateBlockCache(clearHover: true)
            interactionController.setDockedInputActive(
                shouldShowInputBar,
                on: state,
                platformView: pane.platformView
            )
            interactionController.setBlockHoverSuppressed(executionVisibility.isBarHidden)
            interactionController.attachPlatformViewHooks(
                on: state,
                platformView: pane.platformView,
                isActive: visible
            )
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
                pane.activeInputBridgeID = ObjectIdentifier(inputBridge)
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
                if pane.activeMountToken == mountToken
                    || pane.activeInputBridgeID != ObjectIdentifier(inputBridge)
                {
                    inputBridge.clearActiveOwnerIfNeeded(paneID: pane.id)
                }
            }
        }
        .onChange(of: isOverlayActive) { _, overlayActive in
            if inputBridge.isOverlayActive != overlayActive {
                inputBridge.isOverlayActive = overlayActive
            }
            if overlayActive {
                if isFocused {
                    inputBridge.isFocused = false
                }
                if let terminalView = pane.platformView,
                    let window = terminalView.window,
                    window.firstResponder === terminalView
                {
                    window.makeFirstResponder(nil)
                }
                clearHoveredBlockImmediately()
                dismissAutocomplete(reset: true)
                dismissHistorySearchSilently()
            } else if isFocused {
                syncFocus()
            }
        }
        .onChange(of: inputDraft) { _, newDraft in
            pane.inputDraft = newDraft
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
            interactionController.setDockedInputActive(
                visible,
                on: state,
                platformView: pane.platformView
            )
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
            if running {
                verticalGrowAnchorTask?.cancel()
                verticalGrowAnchorTask = nil
                if let rows = state.surfaceSize?.rows, rows > 0 {
                    lastObservedSurfaceRows = Int(rows)
                }
            }
        }
        .onChange(of: state.surfaceSize?.rows) { _, newRows in
            handleSurfaceRowCountChange(newRows.map(Int.init))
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
        .onChange(of: appearanceKey) { _, updated in
            interactionController.externalEditor = updated.config.externalEditor
            interactionController.keybindings = updated.config.keybindings
            TerminalSurfaceBootstrapper.applyAppearance(
                config: updated.config,
                theme: updated.effectiveTheme,
                to: pane
            )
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
        .onChange(of: clearScrollbackRequest) { _, request in
            guard isFocused, let request, request.paneID == pane.id else { return }
            performClearScrollback()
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
        .onDisappear(perform: handleOnDisappear)
    }

    private func handleOnAppear() {
        pane.activeMountToken = mountToken
        TerminalSurfaceBootstrapper.configureIfNeeded(
            pane: pane,
            tab: tab,
            workingDirectory: workingDirectory,
            config: config,
            theme: effectiveTheme,
            isActive: isVisibleInTab
        )
        pane.wantsDockedInputBar = shouldShowInputBar
        pane.isCommandRunning = executionVisibility.isCommandInFlight
        configureInteractionController()
        if let onSurfaceClosed {
            state.onClose = { processAlive in
                onSurfaceClosed(processAlive)
            }
        }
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
        } else {
            pane.captureScrollbackForPersistence = nil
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
            pane.activeInputBridgeID = ObjectIdentifier(inputBridge)
            syncInputBridge()
            syncFocus()
        }
    }

    private func handleOnDisappear() {
        let ownsMount = (pane.activeMountToken == mountToken)
        if ownsMount {
            state.onClose = nil
            pane.captureScrollbackForPersistence = nil
            pane.captureScrollbackFilesForUndo = nil
            pane.needsConfirmClose = nil
            pane.activeMountToken = nil
        }
        if ownsMount || pane.activeInputBridgeID != ObjectIdentifier(inputBridge) {
            inputBridge.clearActiveOwnerIfNeeded(paneID: pane.id)
            if pane.activeInputBridgeID == ObjectIdentifier(inputBridge) {
                pane.activeInputBridgeID = nil
            }
        }
        interactionController.cancelPendingHoverCapture()
        clearBlockHoverTask?.cancel()
        hideBarGraceTask?.cancel()
        verticalGrowAnchorTask?.cancel()
        verticalGrowAnchorTask = nil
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

    // MARK: Terminal Overlays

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
}
