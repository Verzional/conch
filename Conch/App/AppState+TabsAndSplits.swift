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
                pane.needsConfirmClose = nil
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

    func closeFocusedPane() {
        guard let workspace = activeWorkspace, let tab = workspace.activeTab else { return }
        if tab.isSplit {
            let closingPane = tab.focusedPane
            let nextPaneID = tab.rootNode.adjacentPaneID(from: closingPane.id, offset: -1)
            closingPane.captureScrollbackForPersistence = nil
            closingPane.needsConfirmClose = nil
            if let updatedRoot = tab.rootNode.removing(paneID: closingPane.id) {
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
}
