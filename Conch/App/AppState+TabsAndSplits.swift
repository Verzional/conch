import CoreGraphics
import Foundation

extension AppState {

    // MARK: - Tab Operations

    @discardableResult
    func addTab(
        to workspace: Workspace,
        name: String? = nil,
        kind: TerminalTab.Kind = .shell,
        command: String? = nil
    ) -> TerminalTab {
        let tab = workspace.addTab(name: name, kind: kind, command: command)
        if workspace.id == activeWorkspace?.id {
            closeTerminalSearch()
        }
        TerminalSurfaceBootstrapper.configureIfNeeded(
            tab: tab,
            workingDirectory: workspace.rootURL,
            config: config,
            theme: effectiveTheme,
            isActive: workspace.id == activeWorkspace?.id
        )
        schedulePersistSession()
        return tab
    }

    func newTabInActiveWorkspace() {
        guard let workspace = activeWorkspace else { return }
        addTab(to: workspace)
    }

    func selectTab(id: UUID, in workspace: Workspace) {
        guard workspace.tabs.contains(where: { $0.id == id }) else { return }
        if workspace.id == activeWorkspace?.id {
            notificationCoordinator?.cancelPendingNotification(for: id)
        }
        if workspace.activeTabID != id {
            workspace.activeTabID = id
            if workspace.id == activeWorkspace?.id {
                closeTerminalSearch()
            }
            schedulePersistSession()
        }
    }

    func closeTab(id: UUID, in workspace: Workspace) {
        let beforeCount = workspace.tabs.count
        let previousActiveTabID = workspace.activeTabID
        if workspace.tabs.count > 1,
            let closingIndex = workspace.tabs.firstIndex(where: { $0.id == id })
        {
            let closingTab = workspace.tabs[closingIndex]
            let entryID = UUID()
            var paneWorkingDirectories: [UUID: URL] = [:]
            var paneScrollbacks: [UUID: String] = [:]
            var paneCommandHistories: [UUID: [String]] = [:]
            var pendingScrollbackCaptures: [(paneID: UUID, files: ScrollbackFilePaths, hasActivity: Bool)] = []

            for pane in closingTab.allPanes {
                if let cwd = pane.lastWorkingDirectory {
                    paneWorkingDirectories[pane.id] = cwd
                }
                if !pane.commandHistory.isEmpty {
                    paneCommandHistories[pane.id] = pane.commandHistory
                }
                // Read existing in-memory scrollback only; never read/sanitize Ghostty files on @MainActor (LP-006).
                if let existingScrollback = pane.cachedScrollback ?? pane.restoredScrollback {
                    paneScrollbacks[pane.id] = existingScrollback
                }
                if pane.hasCompletedInitialBoot,
                    pane.hasPendingScrollbackCapture,
                    case .files(let files) = pane.captureScrollbackFilesForUndo?()
                {
                    pendingScrollbackCaptures.append(
                        (paneID: pane.id, files: files, hasActivity: pane.hasUserCommandActivity)
                    )
                }
                pane.captureScrollbackForPersistence = nil
                pane.captureScrollbackFilesForUndo = nil
                pane.needsConfirmClose = nil
            }
            closedSessionStack.push(
                .tab(
                    ClosedTabSnapshot(
                        id: entryID,
                        workspaceID: workspace.id,
                        insertionIndex: closingIndex,
                        name: closingTab.name,
                        kind: closingTab.kind,
                        iconSymbol: closingTab.iconSymbol,
                        splitLayout: closingTab.rootNode.toPersisted(),
                        focusedPaneID: closingTab.focusedPaneID,
                        paneWorkingDirectories: paneWorkingDirectories,
                        paneScrollbacks: paneScrollbacks,
                        paneCommandHistories: paneCommandHistories
                    )
                )
            )

            for capture in pendingScrollbackCaptures {
                Task.detached(priority: .utility) { [weak self] in
                    guard
                        case .captured(let content) =
                            TerminalInteractionController.readAndSanitizeScrollbackFiles(
                                capture.files
                            )
                    else {
                        return
                    }
                    if (content?.isEmpty ?? true) && !capture.hasActivity {
                        return
                    }
                    await MainActor.run { [weak self] in
                        _ = self?.closedSessionStack.updateTabPaneScrollback(
                            content,
                            paneID: capture.paneID,
                            forEntryID: entryID
                        )
                    }
                }
            }
        }
        workspace.closeTab(id: id)
        if workspace.id == activeWorkspace?.id && workspace.activeTabID != previousActiveTabID {
            if let nextActiveTabID = workspace.activeTab?.id {
                notificationCoordinator?.cancelPendingNotification(for: nextActiveTabID)
            }
            closeTerminalSearch()
        }
        if workspace.tabs.count != beforeCount {
            notificationCoordinator?.cancelPendingNotification(for: id, evictCooldown: true)
            schedulePersistSession()
        }
    }

    func closeActiveTab() {
        guard let workspace = activeWorkspace, let tabID = workspace.activeTab?.id else { return }
        closeTab(id: tabID, in: workspace)
    }

    func renameTab(id: UUID, to newName: String, in workspace: Workspace) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
            let tab = workspace.tabs.first(where: { $0.id == id })
        else {
            return
        }
        reloadConfigFromDisk()
        let resolvedIcon = config.resolvedTabIconSymbol(forTabName: trimmed)
        guard tab.name != trimmed || tab.iconSymbol != resolvedIcon else {
            return
        }
        tab.name = trimmed
        tab.iconSymbol = resolvedIcon
        schedulePersistSession()
    }

    func moveTab(from sourceIndex: Int, to destinationIndex: Int, in workspace: Workspace) {
        guard workspace.tabs.indices.contains(sourceIndex),
            workspace.tabs.indices.contains(destinationIndex),
            sourceIndex != destinationIndex
        else {
            return
        }
        let tab = workspace.tabs.remove(at: sourceIndex)
        workspace.tabs.insert(tab, at: destinationIndex)
        schedulePersistSession()
    }

    func moveTab(
        fromID sourceID: UUID,
        toID destinationID: UUID,
        in workspace: Workspace,
        persist: Bool = true
    ) {
        if workspace.moveTab(fromID: sourceID, toID: destinationID), persist {
            schedulePersistSession()
        }
    }

    func selectTabInActiveWorkspace(at oneBasedIndex: Int) {
        guard let workspace = activeWorkspace else { return }
        let index = oneBasedIndex - 1
        guard workspace.tabs.indices.contains(index) else { return }
        selectTab(id: workspace.tabs[index].id, in: workspace)
    }

    func selectTabInActiveWorkspace(offset: Int) {
        guard let workspace = activeWorkspace, workspace.tabs.count > 1 else { return }
        let previousTabID = workspace.activeTabID
        workspace.selectTab(offset: offset)
        if workspace.activeTabID != previousTabID {
            if let activeTabID = workspace.activeTab?.id {
                notificationCoordinator?.cancelPendingNotification(for: activeTabID)
            }
            closeTerminalSearch()
            schedulePersistSession()
        }
    }

    func updatePaneWorkingDirectory(
        _ directory: URL,
        for pane: TerminalPane,
        in workspace: Workspace
    ) {
        let standardized = directory.standardizedFileURL
        guard pane.lastWorkingDirectory?.standardizedFileURL != standardized else { return }
        pane.lastWorkingDirectory = standardized
        schedulePersistSession()
    }

    // MARK: - Preset Spawning

    /// Menu-driven preset spawn (Classic-mode friendly): replaces the active tab only when it is an
    /// untouched idle shell, otherwise appends so a running server or agent is never killed.
    @discardableResult
    func spawnPresetFromMenu(named presetName: String?) -> [TerminalTab] {
        guard let workspace = activeWorkspace else { return [] }
        let replaceable = workspace.activeTab.flatMap { tab in
            Self.isUntouchedIdleShell(tab) ? tab.id : nil
        }
        return spawnPreset(named: presetName, in: workspace, replacingTabID: replaceable)
    }

    static func isUntouchedIdleShell(_ tab: TerminalTab) -> Bool {
        !tab.isSplit && tab.kind == .shell && !tab.focusedPane.hasUserCommandActivity
            && tab.focusedPane.initialCommand == nil
    }

    /// Spawns a named global preset (or built-in `default` when `presetName` is `nil`)
    /// into `workspace`, replacing `replacingTabID` in place when provided (or appending otherwise),
    /// focuses the first spawned tab, and persists the updated tabs.
    @discardableResult
    func spawnPreset(
        named presetName: String? = nil,
        in workspace: Workspace,
        replacingTabID: UUID? = nil
    ) -> [TerminalTab] {
        reloadConfigFromDisk()
        guard let recipes = config.resolvedPreset(named: presetName), !recipes.isEmpty else {
            return []
        }

        let isActiveWorkspace = workspace.id == activeWorkspace?.id
        var spawned: [TerminalTab] = []
        spawned.reserveCapacity(recipes.count)

        for recipe in recipes {
            let tab = TerminalTab(
                name: recipe.name,
                kind: recipe.kind,
                initialCommand: recipe.cmd,
                iconSymbol: recipe.icon
            )
            spawned.append(tab)
        }

        if let replacingTabID,
            let replaceIndex = workspace.tabs.firstIndex(where: { $0.id == replacingTabID })
        {
            notificationCoordinator?.cancelPendingNotification(
                for: replacingTabID,
                evictCooldown: true
            )
            for pane in workspace.tabs[replaceIndex].allPanes {
                pane.captureScrollbackForPersistence = nil
                pane.captureScrollbackFilesForUndo = nil
                pane.needsConfirmClose = nil
                pane.releasePlatformView()
            }
            workspace.tabs.replaceSubrange(replaceIndex...replaceIndex, with: spawned)
        } else {
            workspace.tabs.append(contentsOf: spawned)
        }

        for (index, tab) in spawned.enumerated() {
            TerminalSurfaceBootstrapper.configureIfNeeded(
                tab: tab,
                workingDirectory: workspace.rootURL,
                config: config,
                theme: effectiveTheme,
                isActive: isActiveWorkspace && index == 0
            )
        }

        if let firstSpawned = spawned.first {
            workspace.activeTabID = firstSpawned.id
            if isActiveWorkspace {
                closeTerminalSearch()
            }
        }
        schedulePersistSession()
        return spawned
    }

    // MARK: - Split-Tree Actions

    func splitFocusedPane(axis: SplitAxis) {
        guard let workspace = activeWorkspace, let tab = workspace.activeTab else { return }
        let inheritedDirectory = tab.focusedPane.lastWorkingDirectory ?? workspace.rootURL
        let newPane = TerminalPane(
            kind: .shell,
            initialCommand: nil,
            lastWorkingDirectory: inheritedDirectory
        )
        TerminalSurfaceBootstrapper.configureIfNeeded(
            pane: newPane,
            tab: tab,
            workingDirectory: workspace.rootURL,
            config: config,
            theme: effectiveTheme,
            isActive: true
        )
        tab.rootNode = tab.rootNode.splitting(
            paneID: tab.focusedPaneID,
            axis: axis,
            newPane: newPane
        )
        tab.zoomedPaneID = nil
        tab.focusedPaneID = newPane.id
        closeTerminalSearch()
        schedulePersistSession()
    }

    func focusPane(id paneID: UUID, in tab: TerminalTab, workspace: Workspace) {
        guard tab.rootNode.pane(id: paneID) != nil else { return }
        guard tab.focusedPaneID != paneID else { return }
        tab.zoomedPaneID = nil
        tab.focusedPaneID = paneID
        if workspace.id == activeWorkspace?.id && tab.id == workspace.activeTab?.id {
            closeTerminalSearch()
        }
        schedulePersistSession()
    }

    func focusAdjacentPane(offset: Int) {
        guard let workspace = activeWorkspace,
            let tab = workspace.activeTab,
            tab.isSplit,
            let nextPaneID = tab.rootNode.adjacentPaneID(from: tab.focusedPaneID, offset: offset),
            nextPaneID != tab.focusedPaneID
        else {
            return
        }
        tab.zoomedPaneID = nil
        tab.focusedPaneID = nextPaneID
        closeTerminalSearch()
        schedulePersistSession()
    }

    func focusPane(direction: SplitDirection) {
        guard let workspace = activeWorkspace,
            let tab = workspace.activeTab,
            tab.isSplit,
            let nextPaneID = tab.rootNode.neighborPaneID(
                from: tab.focusedPaneID, direction: direction),
            nextPaneID != tab.focusedPaneID
        else {
            return
        }
        tab.zoomedPaneID = nil
        tab.focusedPaneID = nextPaneID
        closeTerminalSearch()
        schedulePersistSession()
    }

    func toggleZoomFocusedPane() {
        guard let tab = activeWorkspace?.activeTab, tab.isSplit else { return }
        if tab.zoomedPaneID == tab.focusedPaneID {
            tab.zoomedPaneID = nil
        } else {
            tab.zoomedPaneID = tab.focusedPaneID
        }
    }

    func equalizeSplitsInActiveTab() {
        guard let tab = activeWorkspace?.activeTab, tab.isSplit else { return }
        tab.zoomedPaneID = nil
        tab.rootNode = tab.rootNode.equalizingRatios()
        schedulePersistSession()
    }

    func updateSplitRatio(splitID: UUID, ratio: CGFloat, in tab: TerminalTab, persist: Bool) {
        tab.rootNode = tab.rootNode.updatingRatio(splitID: splitID, ratio: ratio)
        if persist {
            schedulePersistSession()
        }
    }

    // MARK: - Split Pane Drag-and-Drop Helpers (Zero-Teardown)

    @discardableResult
    func movePaneWithinTab(
        paneID sourceID: UUID,
        onto targetPaneID: UUID,
        zone: PaneDropZone,
        in tab: TerminalTab,
        workspace: Workspace
    ) -> Bool {
        guard sourceID != targetPaneID,
            tab.rootNode.pane(id: sourceID) != nil,
            tab.rootNode.pane(id: targetPaneID) != nil
        else {
            return false
        }
        tab.rootNode = tab.rootNode.moving(paneID: sourceID, onto: targetPaneID, zone: zone)
        tab.zoomedPaneID = nil
        tab.focusedPaneID = sourceID
        if workspace.id == activeWorkspace?.id && tab.id == workspace.activeTab?.id {
            closeTerminalSearch()
        }
        schedulePersistSession()
        return true
    }

    /// Detaches a live `TerminalPane` from `sourceTab` without tearing down its platform view or PTY.
    /// Guarantees `sourceWorkspace.tabs` never becomes empty by spawning a replacement Shell tab
    /// if the detached pane was the sole pane of the sole tab in `sourceWorkspace`.
    func detachPaneForTransfer(
        paneID: UUID,
        from sourceTab: TerminalTab,
        in sourceWorkspace: Workspace
    ) -> TerminalPane? {
        guard let pane = sourceTab.rootNode.pane(id: paneID) else { return nil }

        if let remainingRoot = sourceTab.rootNode.removing(paneID: paneID) {
            let nextPaneID = sourceTab.rootNode.adjacentPaneID(from: paneID, offset: -1)
            sourceTab.rootNode = remainingRoot
            sourceTab.zoomedPaneID = nil
            if sourceTab.focusedPaneID == paneID {
                if let nextPaneID, nextPaneID != paneID, remainingRoot.pane(id: nextPaneID) != nil {
                    sourceTab.focusedPaneID = nextPaneID
                } else {
                    sourceTab.focusedPaneID = remainingRoot.allPanes[0].id
                }
            }
        } else {
            notificationCoordinator?.cancelPendingNotification(
                for: sourceTab.id,
                evictCooldown: true
            )
            if sourceWorkspace.tabs.count > 1,
                let tabIndex = sourceWorkspace.tabs.firstIndex(where: { $0.id == sourceTab.id })
            {
                sourceWorkspace.tabs.remove(at: tabIndex)
                if sourceWorkspace.activeTabID == sourceTab.id {
                    let nextIndex = min(tabIndex, sourceWorkspace.tabs.count - 1)
                    sourceWorkspace.activeTabID = sourceWorkspace.tabs[nextIndex].id
                }
            } else {
                let replacementTab = TerminalTab(name: "Shell", kind: .shell)
                sourceWorkspace.tabs = [replacementTab]
                sourceWorkspace.activeTabID = replacementTab.id
                TerminalSurfaceBootstrapper.configureIfNeeded(
                    tab: replacementTab,
                    workingDirectory: sourceWorkspace.rootURL,
                    config: config,
                    theme: effectiveTheme,
                    isActive: sourceWorkspace.id == activeWorkspace?.id
                )
            }
        }

        if sourceWorkspace.id == activeWorkspace?.id {
            closeTerminalSearch()
        }
        schedulePersistSession()
        return pane
    }

    func resolvedExtractedTabName(for pane: TerminalPane) -> String {
        switch pane.kind {
        case .agent:
            return "Agent"
        case .server:
            return "Server"
        case .shell:
            if let liveURL = pane.liveWorkingDirectoryURL {
                let folder = liveURL.lastPathComponent
                if !folder.isEmpty && folder != "/" {
                    return folder
                }
            }
            return "Shell"
        }
    }

    func closeFocusedPane() {
        guard let workspace = activeWorkspace, let tab = workspace.activeTab else { return }
        if tab.isSplit {
            let closingPane = tab.focusedPane
            let parentInfo = tab.rootNode.parentSplitInfo(for: closingPane.id)
            let nextPaneID = tab.rootNode.adjacentPaneID(from: closingPane.id, offset: -1)
            let pendingFiles: ScrollbackFilePaths? =
                if parentInfo != nil,
                    closingPane.hasCompletedInitialBoot,
                    closingPane.hasPendingScrollbackCapture,
                    case .files(let files) = closingPane.captureScrollbackFilesForUndo?()
                {
                    files
                } else {
                    nil
                }
            let hasActivity = closingPane.hasUserCommandActivity
            closingPane.captureScrollbackForPersistence = nil
            closingPane.captureScrollbackFilesForUndo = nil
            closingPane.needsConfirmClose = nil
            closingPane.releasePlatformView()
            if let updatedRoot = tab.rootNode.removing(paneID: closingPane.id) {
                if let parentInfo {
                    let entryID = UUID()
                    // Read existing in-memory scrollback only; never read/sanitize Ghostty files on @MainActor (LP-006).
                    closedSessionStack.push(
                        .pane(
                            ClosedPaneSnapshot(
                                id: entryID,
                                workspaceID: workspace.id,
                                tabID: tab.id,
                                siblingPaneID: parentInfo.siblingPaneID,
                                axis: parentInfo.axis,
                                ratio: parentInfo.ratio,
                                wasFirstChild: parentInfo.isFirstChild,
                                kind: closingPane.kind,
                                workingDirectory: closingPane.lastWorkingDirectory,
                                initialCommand: closingPane.initialCommand,
                                restoredScrollback: closingPane.cachedScrollback
                                    ?? closingPane.restoredScrollback,
                                commandHistory: closingPane.commandHistory
                            )
                        )
                    )
                    if let pendingFiles {
                        Task.detached(priority: .utility) { [weak self] in
                            guard
                                case .captured(let content) =
                                    TerminalInteractionController.readAndSanitizeScrollbackFiles(
                                        pendingFiles
                                    )
                            else {
                                return
                            }
                            if (content?.isEmpty ?? true) && !hasActivity {
                                return
                            }
                            await MainActor.run { [weak self] in
                                _ = self?.closedSessionStack.updatePaneScrollback(
                                    content,
                                    forEntryID: entryID
                                )
                            }
                        }
                    }
                }
                tab.rootNode = updatedRoot
                tab.zoomedPaneID = nil
                if let nextPaneID, nextPaneID != closingPane.id,
                    updatedRoot.pane(id: nextPaneID) != nil
                {
                    tab.focusedPaneID = nextPaneID
                } else {
                    tab.focusedPaneID = updatedRoot.allPanes[0].id
                }
                closeTerminalSearch()
                schedulePersistSession()
            }
        } else {
            closeActiveTab()
        }
    }

    // MARK: - Undo Close Tab / Split

    @discardableResult
    func reopenLastClosedItem() -> Bool {
        while let entry = closedSessionStack.pop() {
            switch entry {
            case .pane(let snapshot):
                guard let workspace = workspaces.first(where: { $0.id == snapshot.workspaceID })
                else {
                    continue
                }
                if let tab = workspace.tabs.first(where: { $0.id == snapshot.tabID }),
                    tab.rootNode.pane(id: snapshot.siblingPaneID) != nil
                {
                    let restoredPane = TerminalPane(
                        kind: snapshot.kind,
                        initialCommand: snapshot.initialCommand,
                        lastWorkingDirectory: snapshot.workingDirectory,
                        restoredScrollback: snapshot.restoredScrollback,
                        commandHistory: snapshot.commandHistory
                    )
                    TerminalSurfaceBootstrapper.configureIfNeeded(
                        pane: restoredPane,
                        tab: tab,
                        workingDirectory: workspace.rootURL,
                        config: config,
                        theme: effectiveTheme,
                        isActive: true
                    )
                    tab.rootNode = tab.rootNode.splitting(
                        paneID: snapshot.siblingPaneID,
                        axis: snapshot.axis,
                        newPane: restoredPane,
                        ratio: snapshot.ratio,
                        placeNewFirst: snapshot.wasFirstChild
                    )
                    tab.zoomedPaneID = nil
                    tab.focusedPaneID = restoredPane.id
                    activeWorkspaceID = workspace.id
                    workspace.activeTabID = tab.id
                    closeTerminalSearch()
                    schedulePersistSession()
                    return true
                }

                // Target tab or sibling was closed later; restore the pane as a fresh tab in the same workspace.
                let fallbackTab = TerminalTab(
                    name: Self.defaultRestoredTabName(for: snapshot.kind),
                    kind: snapshot.kind,
                    initialCommand: snapshot.initialCommand,
                    lastWorkingDirectory: snapshot.workingDirectory,
                    restoredScrollback: snapshot.restoredScrollback,
                    commandHistory: snapshot.commandHistory
                )
                workspace.tabs.append(fallbackTab)
                activeWorkspaceID = workspace.id
                workspace.activeTabID = fallbackTab.id
                TerminalSurfaceBootstrapper.configureIfNeeded(
                    tab: fallbackTab,
                    workingDirectory: workspace.rootURL,
                    config: config,
                    theme: effectiveTheme,
                    isActive: true
                )
                closeTerminalSearch()
                schedulePersistSession()
                return true

            case .tab(let snapshot):
                guard let workspace = workspaces.first(where: { $0.id == snapshot.workspaceID })
                else {
                    continue
                }
                var idMap: [UUID: UUID] = [:]
                let rootNode = Self.reconstructFreshSplitNode(
                    from: snapshot.splitLayout,
                    kind: snapshot.kind,
                    paneWorkingDirectories: snapshot.paneWorkingDirectories,
                    paneScrollbacks: snapshot.paneScrollbacks,
                    paneCommandHistories: snapshot.paneCommandHistories,
                    idMap: &idMap
                )
                let mappedFocusID = snapshot.focusedPaneID.flatMap { idMap[$0] }
                let restoredTab = TerminalTab(
                    id: UUID(),
                    name: snapshot.name,
                    kind: snapshot.kind,
                    iconSymbol: snapshot.iconSymbol,
                    rootNode: rootNode,
                    focusedPaneID: mappedFocusID
                )
                let clampedIndex = min(max(snapshot.insertionIndex, 0), workspace.tabs.count)
                workspace.tabs.insert(restoredTab, at: clampedIndex)
                activeWorkspaceID = workspace.id
                workspace.activeTabID = restoredTab.id
                TerminalSurfaceBootstrapper.configureIfNeeded(
                    tab: restoredTab,
                    workingDirectory: workspace.rootURL,
                    config: config,
                    theme: effectiveTheme,
                    isActive: true
                )
                closeTerminalSearch()
                schedulePersistSession()
                return true
            }
        }
        return false
    }

    private static func defaultRestoredTabName(for kind: TerminalTab.Kind) -> String {
        switch kind {
        case .agent: "Agent"
        case .server: "Server"
        case .shell: "Shell"
        }
    }

    private static func reconstructFreshSplitNode(
        from persisted: PersistedSplitNode,
        kind: TerminalTab.Kind,
        paneWorkingDirectories: [UUID: URL],
        paneScrollbacks: [UUID: String],
        paneCommandHistories: [UUID: [String]],
        idMap: inout [UUID: UUID]
    ) -> TerminalSplitNode {
        switch persisted {
        case .leaf(let oldPaneID, let oldWorkingDirectoryPath):
            let freshID = UUID()
            idMap[oldPaneID] = freshID
            let resolvedCWD =
                paneWorkingDirectories[oldPaneID]
                ?? oldWorkingDirectoryPath.map {
                    URL(fileURLWithPath: $0, isDirectory: true).standardizedFileURL
                }
            return .leaf(
                TerminalPane(
                    id: freshID,
                    kind: kind,
                    initialCommand: nil,
                    lastWorkingDirectory: resolvedCWD,
                    restoredScrollback: paneScrollbacks[oldPaneID],
                    commandHistory: paneCommandHistories[oldPaneID] ?? []
                )
            )
        case .split(_, let axis, let ratio, let first, let second):
            return .split(
                id: UUID(),
                axis: axis,
                ratio: TerminalSplitNode.clampedRatio(CGFloat(ratio)),
                first: reconstructFreshSplitNode(
                    from: first,
                    kind: kind,
                    paneWorkingDirectories: paneWorkingDirectories,
                    paneScrollbacks: paneScrollbacks,
                    paneCommandHistories: paneCommandHistories,
                    idMap: &idMap
                ),
                second: reconstructFreshSplitNode(
                    from: second,
                    kind: kind,
                    paneWorkingDirectories: paneWorkingDirectories,
                    paneScrollbacks: paneScrollbacks,
                    paneCommandHistories: paneCommandHistories,
                    idMap: &idMap
                )
            )
        }
    }
}
