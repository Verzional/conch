import Combine
import GhosttyTerminal
import SwiftUI

@MainActor
struct TerminalLeafView: View {
    let tab: TerminalTab
    let workingDirectory: URL
    let isActive: Bool
    let config: ConchConfig
    let isOverlayActive: Bool
    let blockCopyRequest: AppState.BlockCopyRequest?

    @ObservedObject private var state: TerminalViewState
    @State private var interactionController = TerminalInteractionController()
    @State private var hoveredLinkPreview: String?
    @State private var hoveredBlockTarget: HoveredBlockTarget?
    @State private var isPillHovered = false
    @State private var clearBlockHoverTask: Task<Void, Never>?

    @State private var inputDraft = ""
    @State private var commandHistory = CommandHistoryRing()
    @State private var executionVisibility = CommandExecutionVisibilityState()
    @State private var isManualPTYFocus = false
    @State private var hideBarGraceTask: Task<Void, Never>?
    @State private var isInputBarFocused = false
    @State private var bootState: TerminalSurfaceBootState
    @State private var bootRevealTask: Task<Void, Never>?
    @State private var bootSafetyTask: Task<Void, Never>?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        tab: TerminalTab,
        workingDirectory: URL,
        isActive: Bool,
        config: ConchConfig,
        isOverlayActive: Bool,
        blockCopyRequest: AppState.BlockCopyRequest? = nil
    ) {
        self.tab = tab
        self.workingDirectory = workingDirectory
        self.isActive = isActive
        self.config = config
        self.isOverlayActive = isOverlayActive
        self.blockCopyRequest = blockCopyRequest
        self._state = ObservedObject(wrappedValue: tab.terminalState)
        let usesShellIntegration =
            tab.kind == .shell
            && tab.initialCommand == nil
            && ConchShellIntegration.isZshShell(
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

    private var shouldShowInputBar: Bool {
        TerminalInputBarPolicy.shouldShowBar(
            tabKind: tab.kind,
            isCommandHidden: executionVisibility.isBarHidden,
            isMouseCaptured: state.isMouseCaptured
        )
    }

    private var activeFolderName: String {
        TerminalInputBarPolicy.displayFolderName(
            liveWorkingDirectory: state.workingDirectory,
            fallbackWorkingDirectory: workingDirectory
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                TerminalSurfaceView(context: state)
                    .opacity(isActive ? 1 : 0)
                    .transaction { $0.animation = nil }
                    .allowsHitTesting(isActive)

                if isActive && !bootState.isReady {
                    TerminalConfigAdapter.backgroundColor(for: config)
                        .allowsHitTesting(false)
                        .transaction { $0.animation = nil }
                }

                if isActive {
                    terminalOverlays
                }
            }

            if shouldShowInputBar {
                TerminalInputBar(
                    folderName: activeFolderName,
                    config: config,
                    draft: $inputDraft,
                    history: $commandHistory,
                    isFocused: $isInputBarFocused,
                    onSubmit: handleSubmitCommand,
                    onDropFocusToPTY: dropFocusToPTY,
                    onForwardCtrlC: forwardCtrlCToPTY
                )
                .opacity(isActive ? 1 : 0)
                .transaction { $0.animation = nil }
                .allowsHitTesting(isActive)
            }
        }
        .transaction { $0.animation = nil }
        .onAppear {
            TerminalSurfaceBootstrapper.configureIfNeeded(
                tab: tab,
                workingDirectory: workingDirectory,
                config: config,
                isActive: isActive
            )
            configureInteractionController()
            if state.isSurfaceVisible != isActive {
                state.isSurfaceVisible = isActive
            }
            armBootSafetyTimeoutIfNeeded()
            syncFocus()
        }
        .onChange(of: isActive) { _, active in
            state.isSurfaceVisible = active
            interactionController.invalidateBlockCache(clearHover: true)
            interactionController.attachPlatformViewHooks(on: state, isActive: active)
            if active {
                if tab.hasCompletedInitialBoot && !bootState.isReady {
                    completeInitialBoot()
                } else {
                    armBootSafetyTimeoutIfNeeded()
                }
                syncFocus()
            } else {
                hoveredLinkPreview = nil
                isInputBarFocused = false
                clearHoveredBlockImmediately()
            }
        }
        .onChange(of: isOverlayActive) { _, overlayActive in
            if overlayActive {
                isInputBarFocused = false
                clearHoveredBlockImmediately()
            } else if isActive {
                syncFocus()
            }
        }
        .onChange(of: isInputBarFocused) { _, focused in
            if focused {
                isManualPTYFocus = false
            }
        }
        .onChange(of: config) { _, newConfig in
            interactionController.externalEditor = newConfig.externalEditor
            TerminalSurfaceBootstrapper.applyAppearance(config: newConfig, to: tab)
        }
        .onReceive(state.$workingDirectory.dropFirst()) { pwd in
            guard pwd != nil else { return }
            handleBootTrigger(bootState.receivedShellReadySignal())
        }
        .onReceive(state.$lastCommandDurationNanos.dropFirst()) { durationNanos in
            guard durationNanos != nil else { return }
            tab.hasError = (state.lastCommandExitCode ?? 0) != 0
            handleCommandFinished()
        }
        .onChange(of: state.title) { _, _ in
            interactionController.invalidateBlockCache(clearHover: false)
        }
        .onChange(of: blockCopyRequest) { _, request in
            guard isActive, let request else { return }
            performLatestBlockCopy(mode: request.mode)
        }
        .onDisappear {
            clearBlockHoverTask?.cancel()
            hideBarGraceTask?.cancel()
            bootRevealTask?.cancel()
            bootSafetyTask?.cancel()
        }
    }

    private var terminalOverlays: some View {
        ZStack(alignment: .topTrailing) {
            // Block-anchored floating 3-icon clipboard pill
            if let target = hoveredBlockTarget {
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

            // Calm bottom-left Cmd-hover link/file preview pill
            if let preview = hoveredLinkPreview {
                VStack {
                    Spacer()
                    HStack {
                        Text(preview)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(ConchTheme.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(ConchTheme.sidebar)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .strokeBorder(ConchTheme.hairline, lineWidth: 1)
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
        handleBootTrigger(bootState.userSubmittedCommand())
        interactionController.invalidateBlockCache(clearHover: true)
        if !command.isEmpty {
            _ = state.paste(text: command)
        }
        _ = state.sendKey(.enter)

        hideBarGraceTask?.cancel()
        hideBarGraceTask = nil

        switch executionVisibility.beginCommand(command) {
        case .none:
            break
        case .hideImmediately:
            isInputBarFocused = false
            state.requestFocus()
        case .startGraceTimer:
            hideBarGraceTask = Task {
                try? await Task.sleep(
                    for: .milliseconds(CommandExecutionVisibilityState.graceDelayMilliseconds)
                )
                guard !Task.isCancelled else { return }
                if executionVisibility.graceTimerFired() {
                    isInputBarFocused = false
                    state.requestFocus()
                }
            }
        }
    }

    private func handleCommandFinished() {
        interactionController.attachPlatformViewHooks(on: state, isActive: isActive)
        interactionController.invalidateBlockCache(clearHover: false)
        hideBarGraceTask?.cancel()
        hideBarGraceTask = nil
        if executionVisibility.commandFinished() {
            syncFocus()
        }
    }

    private func dropFocusToPTY() {
        isManualPTYFocus = true
        isInputBarFocused = false
        state.requestFocus()
    }

    private func forwardCtrlCToPTY() {
        isManualPTYFocus = true
        isInputBarFocused = false
        state.requestFocus()
        _ = state.sendKey(.c, modifiers: .ctrl)
    }

    private func syncFocus() {
        guard isActive && !isOverlayActive else {
            isInputBarFocused = false
            return
        }

        if TerminalInputBarPolicy.shouldFocusBar(
            isActive: isActive,
            isOverlayActive: isOverlayActive,
            isBarVisible: shouldShowInputBar,
            isManualPTYFocus: isManualPTYFocus
        ) {
            DispatchQueue.main.async {
                if TerminalInputBarPolicy.shouldFocusBar(
                    isActive: isActive,
                    isOverlayActive: isOverlayActive,
                    isBarVisible: shouldShowInputBar,
                    isManualPTYFocus: isManualPTYFocus
                ) {
                    isInputBarFocused = true
                }
            }
        } else {
            isInputBarFocused = false
            state.requestFocus()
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
        interactionController.onHoveredPreviewChange = { preview in
            hoveredLinkPreview = preview
        }
        interactionController.onHoveredBlockChange = { target, immediate in
            handleHoveredBlockChange(target, immediate: immediate)
        }
        interactionController.onTerminalMouseDown = {
            if shouldShowInputBar {
                isManualPTYFocus = true
            }
            isInputBarFocused = false
        }
        interactionController.onRestoreFocusAfterCommandClick = {
            isManualPTYFocus = false
            syncFocus()
        }
        interactionController.onSurfaceNonZeroLayout = {
            handleBootTrigger(bootState.surfaceDidLayoutNonZero())
        }
        interactionController.attach(to: state)

        // Ensure platform-view hooks attach once makeNSView has installed ConchTerminalView.
        DispatchQueue.main.async {
            interactionController.attachPlatformViewHooks(on: state, isActive: isActive)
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
        isPillHovered = false
        hoveredBlockTarget = nil
    }

    private func performLatestBlockCopy(mode: BlockCopyMode) {
        _ = interactionController.copyLatestBlock(mode: mode)
    }

    @discardableResult
    private func performBlockCopy(block: IndexedCommandBlock, mode: BlockCopyMode) -> Bool {
        interactionController.copyBlock(block, mode: mode) != nil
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

            ConchTheme.hairline.frame(width: 1, height: 11)

            iconButton(
                symbol: "list.clipboard",
                mode: .output,
                label: "Copy Output",
                help: "Copy Output (⌘⇧C)"
            )

            ConchTheme.hairline.frame(width: 1, height: 11)

            iconButton(
                symbol: "document.on.clipboard",
                mode: .all,
                label: "Copy Command & Output",
                help: "Copy Command & Output"
            )
        }
        .padding(3)
        .frame(height: 28)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(ConchTheme.sidebar)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(ConchTheme.hairlineElevated, lineWidth: 1)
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
                    (isHovered || isCopied) ? ConchTheme.textPrimary : ConchTheme.textSecondary
                )
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .frame(width: 26, height: 22)
                .background {
                    if isHovered {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(ConchTheme.activeRow)
                            .overlay(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .strokeBorder(ConchTheme.hairline, lineWidth: 1)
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
