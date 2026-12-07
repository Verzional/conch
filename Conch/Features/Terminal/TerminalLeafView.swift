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
    }

    var body: some View {
        ZStack {
            TerminalSurfaceView(context: state)
                .opacity(isActive ? 1 : 0)
                .transaction { $0.animation = nil }
                .allowsHitTesting(isActive)

            if isActive {
                terminalOverlays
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
            if state.isSurfaceVisible != isActive {
                state.isSurfaceVisible = isActive
            }
            if isActive && !isOverlayActive {
                state.requestFocus()
            }
        }
        .onChange(of: isActive) { _, active in
            state.isSurfaceVisible = active
            interactionController.invalidateBlockCache(clearHover: true)
            if active {
                interactionController.attachPlatformViewHooks(on: state)
                if !isOverlayActive {
                    state.requestFocus()
                }
            } else {
                hoveredLinkPreview = nil
                clearHoveredBlockImmediately()
            }
        }
        .onChange(of: isOverlayActive) { _, overlayActive in
            if overlayActive {
                clearHoveredBlockImmediately()
            } else if isActive {
                state.requestFocus()
            }
        }
        .onChange(of: config) { _, newConfig in
            interactionController.externalEditor = newConfig.externalEditor
            TerminalSurfaceBootstrapper.applyAppearance(config: newConfig, to: tab)
        }
        .onChange(of: state.lastCommandExitCode) { _, exitCode in
            tab.hasError = (exitCode ?? 0) != 0
            interactionController.invalidateBlockCache(clearHover: false)
        }
        .onChange(of: state.lastCommandDurationNanos) { _, _ in
            interactionController.invalidateBlockCache(clearHover: false)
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
        }
    }

    private var terminalOverlays: some View {
        ZStack(alignment: .topTrailing) {
            // Block-anchored floating Copy Cmd | Copy Output pill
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

    private func configureInteractionController() {
        interactionController.fallbackWorkingDirectory = workingDirectory
        interactionController.externalEditor = config.externalEditor
        interactionController.onHoveredPreviewChange = { preview in
            hoveredLinkPreview = preview
        }
        interactionController.onHoveredBlockChange = { target, immediate in
            handleHoveredBlockChange(target, immediate: immediate)
        }
        interactionController.attach(to: state)

        // Ensure platform-view hooks attach once makeNSView has installed ConchTerminalView.
        DispatchQueue.main.async {
            interactionController.attachPlatformViewHooks(on: state)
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
