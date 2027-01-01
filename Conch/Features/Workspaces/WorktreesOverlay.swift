import AppKit
import SwiftUI

// MARK: - Worktrees Overlay

@MainActor
struct WorktreesOverlay: View {
    let appState: AppState
    var hostWindowProvider: (() -> NSWindow?)? = nil
    var onRequestRemoveWorktree: ((GitWorktree, URL, @escaping (Result<Void, Error>) -> Void) -> Void)? = nil

    private static let outerInset: CGFloat = 8
    private static let innerPadding: CGFloat = 10
    private static let leadingIconWidth: CGFloat = 14
    private static let iconTextSpacing: CGFloat = 8
    private static let bannerToListSpacing: CGFloat = 6
    private static let rowHeight: CGFloat = 46
    private static let rowSpacing: CGFloat = 2
    private static let maxListHeight: CGFloat = 280

    @State private var worktrees: [GitWorktree] = []
    @State private var localBranches: [String] = []
    @State private var isLoading = true
    @State private var isNotAGitRepo = false
    @State private var errorMessage: String?

    // Browse mode state
    @State private var query = ""
    @State private var selectedIndex = 0
    @State private var browseFocusRequestID = UUID()

    // Create mode state
    @State private var isCreating = false
    @State private var createMode: GitWorktreeCreateMode = .newBranch
    @State private var branchName = ""
    @State private var baseRef = "HEAD"
    @State private var destinationPath = ""
    @State private var hasCustomDestination = false
    @State private var isSubmitting = false
    @State private var createFocusRequestID = UUID()

    @Environment(\.conchPalette) private var palette

    private var targetWorkspace: Workspace? {
        appState.worktreesTargetWorkspace
    }

    private var mainWorktreeURL: URL? {
        worktrees.first(where: \.isMain)?.url ?? targetWorkspace?.rootURL
    }

    private var interactiveWorktrees: [GitWorktree] {
        worktrees.filter { !$0.isBare }
    }

    private var filteredWorktrees: [GitWorktree] {
        GitWorktreeMatcher.filter(interactiveWorktrees, query: query)
    }

    private var hasPrunableWorktrees: Bool {
        interactiveWorktrees.contains(where: \.isPrunable)
    }

    private var checkedOutBranches: Set<String> {
        Set(interactiveWorktrees.compactMap(\.branch))
    }

    private var availableExistingBranches: [String] {
        localBranches.filter { !checkedOutBranches.contains($0) }
    }

    private var activeWorkspaceCanonicalPath: String? {
        appState.activeWorkspace.map { GitWorktreeParser.canonicalPath(for: $0.rootURL) }
    }

    private var createValidationError: String? {
        let trimmedBranch = branchName.trimmingCharacters(in: .whitespacesAndNewlines)
        if let branchError = GitWorktreeValidator.validateBranchName(trimmedBranch) {
            return branchError
        }
        let trimmedDest = destinationPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedDest.isEmpty else {
            return "Destination path cannot be empty."
        }
        let expanded = (trimmedDest as NSString).expandingTildeInPath
        let destURL = URL(fileURLWithPath: expanded, isDirectory: true)
        if let destError = GitWorktreeValidator.validateDestinationURL(destURL) {
            return destError
        }
        return nil
    }

    private var canSubmitCreate: Bool {
        !isSubmitting && createValidationError == nil && targetWorkspace != nil
    }

    private func computedListHeight(for count: Int) -> CGFloat {
        guard count > 0 else { return 0 }
        return CGFloat(count) * Self.rowHeight
            + CGFloat(max(0, count - 1)) * Self.rowSpacing
    }

    var body: some View {
        ZStack(alignment: .center) {
            Color.black.opacity(palette.dragShadowOpacity)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: dismiss)

            card
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            OverlayEscapeKeyMonitor(onEscape: handleEscape)
                .allowsHitTesting(false)
        )
        .task(id: targetWorkspace?.id) {
            await loadWorktrees()
        }
        .onChange(of: query) { _, _ in
            selectedIndex = 0
        }
        .onChange(of: filteredWorktrees.count) { _, newCount in
            selectedIndex = WorkspaceQuickSwitcherSelection.clampedIndex(
                selectedIndex,
                count: newCount
            )
        }
        .onChange(of: branchName) { _, newValue in
            guard isCreating, !hasCustomDestination, let mainURL = mainWorktreeURL else { return }
            let suggested = GitWorktreeValidator.suggestedDestinationURL(
                mainWorktreeURL: mainURL,
                branchName: newValue
            )
            destinationPath = suggested.path
        }
        .onChange(of: createMode) { _, mode in
            guard isCreating else { return }
            errorMessage = nil
            if mode == .existingBranch {
                if !availableExistingBranches.contains(branchName) {
                    branchName = availableExistingBranches.first ?? ""
                }
            } else {
                branchName = ""
                createFocusRequestID = UUID()
            }
            if !hasCustomDestination, let mainURL = mainWorktreeURL {
                destinationPath =
                    GitWorktreeValidator.suggestedDestinationURL(
                        mainWorktreeURL: mainURL,
                        branchName: branchName
                    ).path
            }
        }
        .onExitCommand(perform: handleEscape)
    }

    // MARK: Card Chrome

    private var card: some View {
        VStack(spacing: 0) {
            if isCreating {
                createHeader
                palette.hairline.frame(height: 1)
                createForm
            } else {
                browseContent
            }
        }
        .frame(width: 500)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(palette.elevated)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(palette.hairlineElevated, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .shadow(color: .black.opacity(palette.popoverShadowOpacity), radius: 24, y: 8)
    }

    private var createHeader: some View {
        HStack(spacing: 8) {
            Text("NEW WORKTREE")
                .font(.system(size: 10.5, weight: .medium))
                .tracking(0.8)
                .foregroundStyle(palette.textMuted)

            if let workspace = targetWorkspace {
                Text("·")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(palette.textMuted.opacity(0.6))

                Text(workspace.name)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 8)
        }
        .padding(.horizontal, 14)
        .frame(height: 36)
    }

    // MARK: Mode A — Browse

    private var browseContent: some View {
        VStack(spacing: 0) {
            if isLoading {
                Text("Loading worktrees…")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(palette.textMuted)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 22)
            } else if isNotAGitRepo || targetWorkspace == nil {
                Text("Current workspace is not a Git repository")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(palette.textMuted)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 22)
            } else {
                browseTopBar
                palette.hairline.frame(height: 1)

                VStack(spacing: Self.bannerToListSpacing) {
                    if let errorMessage {
                        errorBanner(errorMessage)
                    }

                    worktreeList
                }
                .padding(Self.outerInset)
            }
        }
    }

    private var browseTopBar: some View {
        HStack(spacing: Self.iconTextSpacing) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12.5))
                .foregroundStyle(palette.textMuted)
                .frame(width: Self.leadingIconWidth, alignment: .center)

            OverlayTextField(
                text: $query,
                placeholder: "Filter worktrees…",
                font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular),
                textColor: palette.nsTextPrimary,
                placeholderColor: NSColor(palette.textMuted),
                focusRequestID: browseFocusRequestID,
                onMoveUp: { moveSelection(by: -1) },
                onMoveDown: { moveSelection(by: 1) },
                onSubmit: selectCurrent,
                onDismiss: dismiss
            )
            .frame(maxWidth: .infinity)
            .frame(height: 18)

            if hasPrunableWorktrees {
                WorktreeHeaderButton(title: "Prune", isDisabled: isSubmitting) {
                    Task { await performPrune() }
                }
            }

            WorktreeHeaderButton(title: "+ New", isDisabled: isSubmitting) {
                enterCreateMode()
            }
        }
        .padding(.leading, Self.outerInset + Self.innerPadding)
        .padding(.trailing, Self.outerInset)
        .frame(height: 40)
    }

    private var worktreeList: some View {
        let entries = filteredWorktrees
        let activePath = activeWorkspaceCanonicalPath
        let homePath = FileManager.default.homeDirectoryForCurrentUser.path

        return Group {
            if entries.isEmpty {
                Text("No matching worktrees")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(palette.textMuted)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
            } else {
                let rawHeight = computedListHeight(for: entries.count)
                let isOverflowing = rawHeight > Self.maxListHeight
                let resolvedHeight = min(rawHeight, Self.maxListHeight)

                ScrollViewReader { reader in
                    ScrollView(.vertical) {
                        LazyVStack(spacing: Self.rowSpacing) {
                            ForEach(Array(entries.enumerated()), id: \.element.id) { index, worktree in
                                WorktreeRow(
                                    worktree: worktree,
                                    abbreviatedPath: PathDisplayFormatter.abbreviatedPath(
                                        worktree.url.path,
                                        homePath: homePath
                                    ),
                                    isActiveWorkspace: worktree.id == activePath,
                                    isSelected: index == selectedIndex,
                                    isBusy: isSubmitting,
                                    rowHeight: Self.rowHeight,
                                    innerPadding: Self.innerPadding,
                                    leadingIconWidth: Self.leadingIconWidth,
                                    iconTextSpacing: Self.iconTextSpacing,
                                    onSelect: { openWorktree(worktree) },
                                    onRemove: { requestRemove(worktree) },
                                    onPrune: { Task { await performPrune() } }
                                )
                                .id(worktree.id)
                            }
                        }
                    }
                    .scrollIndicators(.never)
                    .scrollDisabled(!isOverflowing)
                    .frame(height: resolvedHeight)
                    .onChange(of: selectedIndex) { _, index in
                        guard entries.indices.contains(index) else { return }
                        reader.scrollTo(entries[index].id)
                    }
                }
            }
        }
    }

    // MARK: Mode B — Inline Create Form

    private var createForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            modeSegmentedToggle

            if createMode == .newBranch {
                formField(label: "BRANCH NAME") {
                    OverlayTextField(
                        text: $branchName,
                        placeholder: "feat/parallel-agent",
                        font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
                        textColor: palette.nsTextPrimary,
                        placeholderColor: NSColor(palette.textMuted),
                        focusRequestID: createFocusRequestID,
                        onSubmit: submitCreateIfValid,
                        onDismiss: cancelCreateMode
                    )
                    .frame(height: 18)
                }

                formField(label: "BASE REF") {
                    OverlayTextField(
                        text: $baseRef,
                        placeholder: "HEAD",
                        font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
                        textColor: palette.nsTextPrimary,
                        placeholderColor: NSColor(palette.textMuted),
                        focusRequestID: nil,
                        onSubmit: submitCreateIfValid,
                        onDismiss: cancelCreateMode
                    )
                    .frame(height: 18)
                }
            } else {
                existingBranchField
            }

            destinationField

            if let errorMessage {
                errorBanner(errorMessage)
            } else if let validationHint = inlineLiveValidationHint {
                Text(validationHint)
                    .font(.system(size: 11))
                    .foregroundStyle(palette.errorRose)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            HStack(spacing: 8) {
                Spacer()

                WorktreeActionButton(
                    title: "Cancel",
                    isPrimary: false,
                    isDisabled: isSubmitting
                ) {
                    cancelCreateMode()
                }

                WorktreeActionButton(
                    title: isSubmitting ? "Creating…" : "Create & Open",
                    isPrimary: true,
                    isDisabled: !canSubmitCreate
                ) {
                    submitCreateIfValid()
                }
            }
            .padding(.top, 2)
        }
        .padding(14)
    }

    private var inlineLiveValidationHint: String? {
        guard !branchName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return createValidationError
    }

    private var modeSegmentedToggle: some View {
        HStack(spacing: 4) {
            modePillButton("New Branch", mode: .newBranch)
            modePillButton("Existing Branch", mode: .existingBranch)
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(palette.sidebar)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(palette.hairline, lineWidth: 1)
        )
    }

    private func modePillButton(_ title: String, mode: GitWorktreeCreateMode) -> some View {
        let isSelected = createMode == mode
        return Button {
            createMode = mode
        } label: {
            Text(title)
                .font(.system(size: 11.5, weight: isSelected ? .medium : .regular))
                .foregroundStyle(isSelected ? palette.textPrimary : palette.textMuted)
                .frame(maxWidth: .infinity)
                .frame(height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isSelected ? palette.activeRow : .clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var existingBranchField: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("LOCAL BRANCH")
                .font(.system(size: 10, weight: .medium))
                .tracking(0.6)
                .foregroundStyle(palette.textMuted)

            if availableExistingBranches.isEmpty {
                Text("All local branches are already checked out")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(palette.textMuted)
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(palette.sidebar)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(palette.hairline, lineWidth: 1)
                    )
            } else {
                Menu {
                    ForEach(availableExistingBranches, id: \.self) { branch in
                        Button(branch) {
                            branchName = branch
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        GitBranchGlyph(size: 10.5)
                            .foregroundStyle(palette.textSecondary)

                        Text(branchName.isEmpty ? "Select branch…" : branchName)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(
                                branchName.isEmpty ? palette.textMuted : palette.textPrimary
                            )
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Spacer()

                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(palette.textMuted)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(palette.sidebar)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(palette.hairline, lineWidth: 1)
                    )
                }
                .menuStyle(.borderlessButton)
            }
        }
    }

    private var destinationField: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("DESTINATION")
                .font(.system(size: 10, weight: .medium))
                .tracking(0.6)
                .foregroundStyle(palette.textMuted)

            HStack(spacing: 6) {
                OverlayTextField(
                    text: Binding(
                        get: { destinationPath },
                        set: { newValue in
                            if destinationPath != newValue {
                                hasCustomDestination = true
                                destinationPath = newValue
                            }
                        }
                    ),
                    placeholder: "/path/to/worktree",
                    font: NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular),
                    textColor: palette.nsTextPrimary,
                    placeholderColor: NSColor(palette.textMuted),
                    focusRequestID: nil,
                    onSubmit: submitCreateIfValid,
                    onDismiss: cancelCreateMode
                )
                .frame(maxWidth: .infinity)
                .frame(height: 18)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(palette.sidebar)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(palette.hairline, lineWidth: 1)
                )

                WorktreeActionButton(
                    title: "Choose…",
                    isPrimary: false,
                    isDisabled: isSubmitting
                ) {
                    chooseDestinationParent()
                }
            }
        }
    }

    private func formField<Content: View>(
        label: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .tracking(0.6)
                .foregroundStyle(palette.textMuted)

            content()
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(palette.sidebar)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(palette.hairline, lineWidth: 1)
                )
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .center, spacing: Self.iconTextSpacing) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(palette.errorRose)
                .frame(width: Self.leadingIconWidth, alignment: .center)

            Text(message)
                .font(.system(size: 11.5))
                .foregroundStyle(palette.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 6)

            Button {
                errorMessage = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(palette.textMuted)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Dismiss")
        }
        .padding(.horizontal, Self.innerPadding)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(palette.errorRose.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(palette.errorRose.opacity(0.25), lineWidth: 1)
        )
    }

    // MARK: Actions

    private func inlineMessage(for error: Error) -> String {
        if let wtError = error as? GitWorktreeError {
            return wtError.inlineSummary
        }
        return error.localizedDescription
    }

    private func loadWorktrees() async {
        guard let workspace = targetWorkspace else {
            isLoading = false
            isNotAGitRepo = true
            worktrees = []
            localBranches = []
            return
        }

        isLoading = true
        errorMessage = nil
        do {
            async let fetchedWorktrees = GitWorktreeService.listWorktrees(in: workspace.rootURL)
            async let fetchedBranches = GitWorktreeService.listLocalBranches(in: workspace.rootURL)
            let (resolvedWorktrees, resolvedBranches) = try await (
                fetchedWorktrees, fetchedBranches
            )
            guard !Task.isCancelled else { return }
            worktrees = resolvedWorktrees
            localBranches = resolvedBranches
            isNotAGitRepo = false
            isLoading = false
            browseFocusRequestID = UUID()
        } catch let error as GitWorktreeError where error == .notAGitRepository {
            guard !Task.isCancelled else { return }
            worktrees = []
            localBranches = []
            isNotAGitRepo = true
            isLoading = false
        } catch {
            guard !Task.isCancelled else { return }
            isNotAGitRepo = false
            isLoading = false
            errorMessage = inlineMessage(for: error)
        }
    }

    private func enterCreateMode() {
        errorMessage = nil
        createMode = .newBranch
        branchName = ""
        baseRef = targetWorkspace?.gitBranch ?? "HEAD"
        hasCustomDestination = false
        if let mainURL = mainWorktreeURL {
            destinationPath =
                GitWorktreeValidator.suggestedDestinationURL(
                    mainWorktreeURL: mainURL,
                    branchName: ""
                ).path
        } else {
            destinationPath = ""
        }
        isCreating = true
        createFocusRequestID = UUID()
    }

    private func cancelCreateMode() {
        errorMessage = nil
        isCreating = false
        browseFocusRequestID = UUID()
    }

    private func handleEscape() {
        if isCreating {
            cancelCreateMode()
        } else {
            dismiss()
        }
    }

    private func dismiss() {
        appState.isWorktreesOverlayPresented = false
        appState.worktreesTargetWorkspaceID = nil
    }

    private func moveSelection(by delta: Int) {
        selectedIndex = WorkspaceQuickSwitcherSelection.movedIndex(
            from: selectedIndex,
            by: delta,
            count: filteredWorktrees.count
        )
    }

    private func selectCurrent() {
        let entries = filteredWorktrees
        guard entries.indices.contains(selectedIndex) else { return }
        openWorktree(entries[selectedIndex])
    }

    private func openWorktree(_ worktree: GitWorktree) {
        guard !worktree.isPrunable else { return }
        _ = appState.addOrFocusWorkspace(at: worktree.url)
        dismiss()
    }

    private func requestRemove(_ worktree: GitWorktree) {
        guard !worktree.isMain, !isSubmitting, let repoURL = targetWorkspace?.rootURL else {
            return
        }
        errorMessage = nil
        isSubmitting = true

        let handleResult: (Result<Void, Error>) -> Void = { result in
            isSubmitting = false
            switch result {
            case .success:
                Task { await loadWorktrees() }
            case .failure(let error):
                if error is CancellationError {
                    return
                }
                errorMessage = inlineMessage(for: error)
            }
        }

        if let onRequestRemoveWorktree {
            onRequestRemoveWorktree(worktree, repoURL, handleResult)
        } else {
            Task {
                do {
                    try await GitWorktreeService.removeWorktree(worktree, in: repoURL)
                    handleResult(.success(()))
                } catch {
                    handleResult(.failure(error))
                }
            }
        }
    }

    private func performPrune() async {
        guard !isSubmitting, let repoURL = targetWorkspace?.rootURL else { return }
        errorMessage = nil
        isSubmitting = true
        defer { isSubmitting = false }

        do {
            try await GitWorktreeService.pruneWorktrees(in: repoURL)
            await loadWorktrees()
        } catch {
            errorMessage = inlineMessage(for: error)
        }
    }

    private func submitCreateIfValid() {
        guard canSubmitCreate, let repoURL = targetWorkspace?.rootURL else { return }
        let trimmedBranch = branchName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBase = baseRef.trimmingCharacters(in: .whitespacesAndNewlines)
        let expandedDest =
            (destinationPath.trimmingCharacters(in: .whitespacesAndNewlines)
            as NSString).expandingTildeInPath
        let destinationURL = URL(fileURLWithPath: expandedDest, isDirectory: true)

        let request = GitWorktreeCreateRequest(
            mode: createMode,
            branchName: trimmedBranch,
            baseRef: createMode == .newBranch && !trimmedBase.isEmpty ? trimmedBase : nil,
            destinationURL: destinationURL
        )

        errorMessage = nil
        isSubmitting = true
        Task {
            do {
                let createdURL = try await GitWorktreeService.createWorktree(request, in: repoURL)
                isSubmitting = false
                _ = appState.addOrFocusWorkspace(at: createdURL)
                dismiss()
            } catch {
                isSubmitting = false
                errorMessage = inlineMessage(for: error)
            }
        }
    }

    private func chooseDestinationParent() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Select Parent Folder"
        if let mainURL = mainWorktreeURL {
            panel.directoryURL = mainURL.deletingLastPathComponent()
        }

        let handleCompletion: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let parentURL = panel.url else { return }
            let leafName: String
            if let mainURL = mainWorktreeURL {
                leafName =
                    GitWorktreeValidator.suggestedDestinationURL(
                        mainWorktreeURL: mainURL,
                        branchName: branchName
                    ).lastPathComponent
            } else {
                leafName = "worktree"
            }
            hasCustomDestination = true
            destinationPath = parentURL.appendingPathComponent(leafName, isDirectory: true).path
        }

        if let targetWindow = hostWindowProvider?() ?? NSApp.mainWindow ?? NSApp.keyWindow {
            panel.beginSheetModal(for: targetWindow, completionHandler: handleCompletion)
        } else {
            panel.begin(completionHandler: handleCompletion)
        }
    }
}

// MARK: - Worktree Row

@MainActor
private struct WorktreeRow: View {
    let worktree: GitWorktree
    let abbreviatedPath: String
    let isActiveWorkspace: Bool
    let isSelected: Bool
    let isBusy: Bool
    let rowHeight: CGFloat
    let innerPadding: CGFloat
    let leadingIconWidth: CGFloat
    let iconTextSpacing: CGFloat
    let onSelect: () -> Void
    let onRemove: () -> Void
    let onPrune: () -> Void

    @State private var isHovered = false
    @Environment(\.conchPalette) private var palette

    private var trailingLabel: String? {
        if worktree.isPrunable { return "Missing" }
        if worktree.isLocked { return "Locked" }
        if isActiveWorkspace { return "Active" }
        if worktree.isMain { return "Main" }
        return nil
    }

    private var canShowTrashAction: Bool {
        worktree.isPrunable || !worktree.isMain
    }

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: iconTextSpacing) {
                    GitBranchGlyph(size: 11)
                        .foregroundStyle(
                            worktree.isPrunable ? palette.textMuted : palette.textSecondary
                        )
                        .frame(width: leadingIconWidth, alignment: .center)

                    Text(worktree.branchDisplayLabel)
                        .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(
                            worktree.isPrunable ? palette.textMuted : palette.textPrimary
                        )
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Text(abbreviatedPath)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(palette.textMuted)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .padding(.leading, leadingIconWidth + iconTextSpacing)
            }

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                if let trailingLabel {
                    Text(trailingLabel)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(palette.textMuted)
                        .lineLimit(1)
                }

                if isHovered && canShowTrashAction {
                    WorktreeRowIconButton(
                        symbol: "trash",
                        help: worktree.isPrunable ? "Prune Missing Worktree" : "Remove Worktree",
                        isDisabled: isBusy,
                        action: worktree.isPrunable ? onPrune : onRemove
                    )
                }
            }
        }
        .padding(.horizontal, innerPadding)
        .frame(height: rowHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(
                    isSelected
                        ? palette.activeRow : (isHovered ? palette.hoverRow : .clear)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(isSelected ? palette.hairline : .clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Local Monochrome Controls

@MainActor
private struct WorktreeHeaderButton: View {
    let title: String
    var isDisabled: Bool = false
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.conchPalette) private var palette

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(isHovered ? palette.textPrimary : palette.textSecondary)
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isHovered ? palette.hoverRow : palette.sidebar)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(palette.hairline, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.5 : 1)
        .onHover { isHovered = $0 }
    }
}

@MainActor
private struct WorktreeActionButton: View {
    let title: String
    let isPrimary: Bool
    var isDisabled: Bool = false
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.conchPalette) private var palette

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(isPrimary ? palette.textPrimary : palette.textSecondary)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(
                            isPrimary
                                ? (isHovered ? palette.hoverRow : palette.activeRow)
                                : (isHovered ? palette.hoverRow : palette.sidebar)
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(
                            isPrimary ? palette.hairlineElevated : palette.hairline,
                            lineWidth: 1
                        )
                )
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1)
        .onHover { isHovered = $0 }
    }
}

@MainActor
private struct WorktreeRowIconButton: View {
    let symbol: String
    let help: String
    var isDisabled: Bool = false
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.conchPalette) private var palette

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(isHovered ? palette.textPrimary : palette.textMuted)
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isHovered ? palette.sidebar : .clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1)
        .help(help)
        .onHover { isHovered = $0 }
    }
}
