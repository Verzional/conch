import SwiftUI

/// Pure display formatting helpers for `UnstagedChangesPopover`.
nonisolated enum UnstagedFileDisplay {
    static func splitPath(_ path: String) -> (fileName: String, directoryPath: String?) {
        let normalized = path.replacingOccurrences(of: "\\", with: "/")
        let hasTrailingSlash = normalized.hasSuffix("/") && normalized.count > 1
        let trimmed = hasTrailingSlash ? String(normalized.dropLast()) : normalized

        guard let slashIndex = trimmed.lastIndex(of: "/") else {
            return (normalized, nil)
        }
        let dir = String(trimmed[..<slashIndex])
        let base = String(trimmed[trimmed.index(after: slashIndex)...])
        let fileName = hasTrailingSlash ? "\(base)/" : base
        return (fileName, dir.isEmpty ? nil : dir)
    }

    static func statusBadge(for status: WorkspaceGitFile.Status) -> String {
        switch status {
        case .modified: "M"
        case .added: "A"
        case .deleted: "D"
        case .renamed: "R"
        case .untracked: "?"
        }
    }
}

@MainActor
struct UnstagedChangesPopover: View {
    let appState: AppState

    @Environment(\.conchPalette) private var palette
    @State private var selectedIndex: Int? = nil
    @State private var hoveredPath: String? = nil
    @State private var openedWithChanges = false
    @FocusState private var isCardFocused: Bool

    private static let cardWidth: CGFloat = 380
    private static let singleLineRowHeight: CGFloat = 35
    private static let twoLineRowHeight: CGFloat = 51
    private static let rowSpacing: CGFloat = 2
    private static let listPadding: CGFloat = 6
    private static let maxListHeight: CGFloat = 420

    private var workspace: Workspace? {
        appState.activeWorkspace
    }

    private var files: [WorkspaceGitFile] {
        workspace?.unstagedFiles ?? []
    }

    private var computedListHeight: CGFloat {
        guard !files.isEmpty else { return 0 }
        let rowsHeight = files.reduce(CGFloat(0)) { partial, file in
            let hasDirectory = UnstagedFileDisplay.splitPath(file.path).directoryPath != nil
            return partial + (hasDirectory ? Self.twoLineRowHeight : Self.singleLineRowHeight)
        }
        return rowsHeight
            + CGFloat(max(0, files.count - 1)) * Self.rowSpacing
            + Self.listPadding * 2
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.clear
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: dismiss)

            card
                .padding(.top, ConchTheme.headerHeight + 6)
                .padding(.trailing, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .background(
            OverlayEscapeKeyMonitor(onEscape: dismiss)
                .allowsHitTesting(false)
        )
        .onAppear {
            openedWithChanges = !files.isEmpty
            isCardFocused = true
        }
        .onDisappear {
            isCardFocused = false
        }
        .onChange(of: files) { _, updated in
            if updated.isEmpty && openedWithChanges {
                dismiss()
                return
            }
            if let current = selectedIndex, !updated.indices.contains(current) {
                selectedIndex = updated.isEmpty ? nil : max(0, updated.count - 1)
            }
        }
        .onExitCommand(perform: dismiss)
    }

    private var card: some View {
        VStack(spacing: 0) {
            header
            palette.hairline.frame(height: 1)
            fileList
        }
        .frame(width: Self.cardWidth)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(palette.sidebar)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(palette.hairlineElevated, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .shadow(color: Color.black.opacity(palette.popoverShadowOpacity), radius: 20, y: 8)
        .focusable(true)
        .focusEffectDisabled()
        .focused($isCardFocused)
        .onKeyPress(.downArrow) { moveSelection(by: 1) }
        .onKeyPress(.upArrow) { moveSelection(by: -1) }
        .onKeyPress(.return) { openSelectedFile() }
        .onKeyPress(.escape) {
            dismiss()
            return .handled
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            Text("UNSTAGED CHANGES")
                .font(.system(size: 10.5, weight: .medium))
                .tracking(0.8)
                .foregroundStyle(palette.textMuted)

            Spacer(minLength: 8)
        }
        .padding(.horizontal, 16)
        .frame(height: 34)
    }

    private var fileList: some View {
        Group {
            if files.isEmpty {
                Text(workspace?.gitBranch == nil ? "Not a Git repository" : "Working tree clean")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(palette.textMuted)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 22)
            } else {
                let isOverflowing = computedListHeight > Self.maxListHeight
                let resolvedHeight = min(computedListHeight, Self.maxListHeight)
                ScrollViewReader { reader in
                    ScrollView(.vertical) {
                        LazyVStack(spacing: Self.rowSpacing) {
                            ForEach(Array(files.enumerated()), id: \.element.id) { index, file in
                                UnstagedFileRow(
                                    file: file,
                                    isSelected: selectedIndex == index,
                                    isHovered: hoveredPath == file.path,
                                    onHoverChange: { hovering in
                                        handleRowHover(path: file.path, hovering: hovering)
                                    },
                                    onOpen: {
                                        guard let workspace else { return }
                                        appState.openUnstagedFile(file, in: workspace)
                                    }
                                )
                                .id(file.id)
                            }
                        }
                        .padding(Self.listPadding)
                        .padding(.bottom, isOverflowing ? 10 : 0)
                    }
                    .scrollIndicators(.never)
                    .scrollDisabled(!isOverflowing)
                    .frame(height: resolvedHeight)
                    .mask(overflowFadeMask(enabled: isOverflowing))
                    .onChange(of: selectedIndex) { _, index in
                        guard let index, files.indices.contains(index) else { return }
                        reader.scrollTo(files[index].id)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func overflowFadeMask(enabled: Bool) -> some View {
        if enabled {
            VStack(spacing: 0) {
                Color.black
                LinearGradient(
                    colors: [.black, .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 18)
            }
        } else {
            Color.black
        }
    }

    // MARK: - Actions & Navigation

    private func handleRowHover(path: String, hovering: Bool) {
        if hovering {
            hoveredPath = path
        } else if hoveredPath == path {
            hoveredPath = nil
        }
    }

    private func moveSelection(by delta: Int) -> KeyPress.Result {
        guard !files.isEmpty else { return .handled }
        if let current = selectedIndex {
            selectedIndex = (current + delta + files.count) % files.count
        } else {
            selectedIndex = delta > 0 ? 0 : files.count - 1
        }
        return .handled
    }

    private func openSelectedFile() -> KeyPress.Result {
        guard let workspace,
            let index = selectedIndex,
            files.indices.contains(index)
        else {
            return .handled
        }
        appState.openUnstagedFile(files[index], in: workspace)
        return .handled
    }

    private func dismiss() {
        appState.isUnstagedPopoverOpen = false
    }
}

@MainActor
private struct UnstagedFileRow: View {
    let file: WorkspaceGitFile
    let isSelected: Bool
    let isHovered: Bool
    let onHoverChange: (Bool) -> Void
    let onOpen: () -> Void

    @Environment(\.conchPalette) private var palette

    private var canOpen: Bool {
        file.status != .deleted
    }

    var body: some View {
        let split = UnstagedFileDisplay.splitPath(file.path)

        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .center, spacing: 8) {
                Text(UnstagedFileDisplay.statusBadge(for: file.status))
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(palette.textMuted)
                    .frame(width: 14, alignment: .leading)

                Text(split.fileName)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(canOpen ? palette.textPrimary : palette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 16)

                deltaBadge
                    .frame(minWidth: 48, alignment: .trailing)
            }
            .frame(height: 22)

            if let dir = split.directoryPath {
                Text(dir)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(palette.textMuted)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .frame(height: 14, alignment: .leading)
                    .padding(.leading, 22)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6.5)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isSelected ? palette.activeRow : (isHovered ? palette.hoverRow : .clear))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(isSelected ? palette.hairline : .clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onHover(perform: onHoverChange)
        .onTapGesture {
            if canOpen {
                onOpen()
            }
        }
    }

    @ViewBuilder
    private var deltaBadge: some View {
        if file.isBinary {
            Text("BIN")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(palette.textMuted)
        } else if file.linesAdded > 0 || file.linesRemoved > 0 {
            HStack(spacing: 3) {
                if file.linesAdded > 0 {
                    Text("+\(file.linesAdded)")
                        .foregroundStyle(palette.diffGreen)
                }
                if file.linesRemoved > 0 {
                    Text("-\(file.linesRemoved)")
                        .foregroundStyle(palette.diffRed)
                }
            }
            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
            .monospacedDigit()
        }
    }
}
