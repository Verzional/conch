import SwiftUI

// MARK: - Block Copy Pill

@MainActor
struct BlockCopyPill: View {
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

    // MARK: Body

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

    // MARK: Subviews & Feedback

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
