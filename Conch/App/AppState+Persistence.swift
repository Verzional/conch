import Foundation

extension AppState {

    // MARK: - SQLite Session Snapshot & Restore

    func makeSessionSnapshot() -> SessionSnapshot {
        let workspaceSnapshots = workspaces.enumerated().map { wsIndex, workspace in
            let tabSnapshots = workspace.tabs.enumerated().map { tabIndex, tab in
                let needsExplicitSplitLayout = tab.isSplit || tab.focusedPaneID != tab.id
                return PersistedTabSnapshot(
                    id: tab.id,
                    name: tab.name,
                    kind: tab.kind,
                    initialCommand: nil,
                    iconSymbol: tab.iconSymbol,
                    lastWorkingDirectory: tab.focusedPane.lastWorkingDirectory?.path,
                    sortOrder: tabIndex,
                    splitLayout: needsExplicitSplitLayout ? tab.rootNode.toPersisted() : nil,
                    focusedPaneID: needsExplicitSplitLayout ? tab.focusedPaneID : nil
                )
            }
            return PersistedWorkspaceSnapshot(
                id: workspace.id,
                path: workspace.rootURL.standardizedFileURL.path,
                sortOrder: wsIndex,
                activeTabID: workspace.activeTab?.id,
                tabs: tabSnapshots
            )
        }
        return SessionSnapshot(
            workspaces: workspaceSnapshots,
            activeWorkspaceID: activeWorkspace?.id,
            hasSavedSession: true
        )
    }

    func persistSessionAndScrollbacksSync() {
        guard persistsSession else { return }
        sessionSaveTask?.cancel()
        sessionSaveTask = nil

        let snapshot = makeSessionSnapshot()
        var paneScrollbacks: [UUID: (tabID: UUID, content: String?)] = [:]
        for workspace in workspaces {
            for tab in workspace.tabs {
                for pane in tab.allPanes {
                    // Never capture panes that have not finished booting: their screen is empty and
                    // would wipe previously saved scrollback.
                    // Clean panes (restored/untouched or already persisted) are never re-dumped on quit.
                    guard pane.hasCompletedInitialBoot,
                        pane.hasPendingScrollbackCapture,
                        let capture = pane.captureScrollbackForPersistence
                    else {
                        continue
                    }
                    guard case .captured(let content) = capture() else { continue }
                    if let content, !content.isEmpty {
                        paneScrollbacks[pane.id] = (tabID: tab.id, content: content)
                    } else if pane.hasUserCommandActivity {
                        // Legitimately cleared by the user (e.g. `clear`).
                        paneScrollbacks[pane.id] = (tabID: tab.id, content: nil)
                    }
                }
            }
        }
        sessionStore.saveSessionAndScrollbacksSync(
            snapshot: snapshot,
            paneScrollbacks: paneScrollbacks
        )
    }

    /// Awaits any in-flight asynchronous SQLite/config saves (used by tests and clean shutdown).
    func flushPersistence() async {
        await configSaveTask?.value
        await sessionSaveTask?.value
    }

    func restoreWorkspaces(from databaseURL: URL) {
        isRestoringSession = true
        defer { isRestoringSession = false }

        let snapshot = SQLiteSessionStore.loadSnapshotSync(from: databaseURL)
        if snapshot.hasSavedSession && snapshot.workspaces.isEmpty {
            workspaces = []
            activeWorkspaceID = nil
            return
        }

        let validPersisted = snapshot.workspaces.filter {
            FileManager.default.fileExists(atPath: $0.path)
        }

        if !validPersisted.isEmpty {
            let restoredActiveID =
                snapshot.activeWorkspaceID.flatMap { candidate in
                    validPersisted.contains(where: { $0.id == candidate }) ? candidate : nil
                } ?? validPersisted.first?.id

            workspaces = validPersisted.map { wsSnapshot in
                let rootURL = URL(fileURLWithPath: wsSnapshot.path, isDirectory: true)
                    .standardizedFileURL
                let isActiveWorkspace = (wsSnapshot.id == restoredActiveID)
                let restoredTabs: [TerminalTab] =
                    wsSnapshot.tabs.isEmpty
                    ? [TerminalTab(name: "Shell", kind: .shell)]
                    : wsSnapshot.tabs.map { tabSnap in
                        if let splitLayout = tabSnap.splitLayout {
                            let rootNode = TerminalSplitNode.fromPersisted(
                                splitLayout,
                                kind: tabSnap.kind,
                                paneScrollbacks: tabSnap.paneScrollbacks
                            )
                            return TerminalTab(
                                id: tabSnap.id,
                                name: tabSnap.name,
                                kind: tabSnap.kind,
                                iconSymbol: tabSnap.iconSymbol,
                                rootNode: rootNode,
                                focusedPaneID: tabSnap.focusedPaneID
                            )
                        }
                        let lastCWD = tabSnap.lastWorkingDirectory.map {
                            URL(fileURLWithPath: $0, isDirectory: true).standardizedFileURL
                        }
                        return TerminalTab(
                            id: tabSnap.id,
                            name: tabSnap.name,
                            kind: tabSnap.kind,
                            initialCommand: nil,
                            iconSymbol: tabSnap.iconSymbol,
                            lastWorkingDirectory: lastCWD,
                            restoredScrollback: tabSnap.restoredScrollback
                        )
                    }
                let workspace = Workspace(
                    id: wsSnapshot.id,
                    rootURL: rootURL,
                    tabs: restoredTabs,
                    activeTabID: wsSnapshot.activeTabID
                )
                let activeTabID = workspace.activeTab?.id
                for tab in workspace.tabs {
                    TerminalSurfaceBootstrapper.configureIfNeeded(
                        tab: tab,
                        workingDirectory: workspace.rootURL,
                        config: config,
                        theme: effectiveTheme,
                        isActive: isActiveWorkspace && tab.id == activeTabID
                    )
                }
                return workspace
            }
            activeWorkspaceID = restoredActiveID
            return
        }

        // One-time migration from legacy UserDefaults `conch.workspacePaths`.
        let legacyPaths = userDefaults.stringArray(forKey: Self.legacyPersistedPathsKey) ?? []
        let validLegacyURLs =
            legacyPaths
            .map { URL(fileURLWithPath: $0, isDirectory: true).standardizedFileURL }
            .filter { FileManager.default.fileExists(atPath: $0.path) }

        if !validLegacyURLs.isEmpty {
            workspaces = validLegacyURLs.enumerated().map { index, url in
                makeWorkspace(rootURL: url, isActiveWorkspace: index == 0)
            }
            activeWorkspaceID = workspaces.first?.id
            userDefaults.removeObject(forKey: Self.legacyPersistedPathsKey)
            schedulePersistSession()
            return
        }

        let home = FileManager.default.homeDirectoryForCurrentUser
        let fallback = makeWorkspace(rootURL: home, isActiveWorkspace: true)
        workspaces = [fallback]
        activeWorkspaceID = fallback.id
        schedulePersistSession()
    }

    func schedulePersistSession() {
        guard persistsSession else { return }
        let snapshot = makeSessionSnapshot()
        let store = sessionStore
        let previous = sessionSaveTask
        previous?.cancel()
        sessionSaveTask = Task.detached(priority: .userInitiated) {
            await previous?.value
            guard !Task.isCancelled else { return }
            await store.saveSnapshot(snapshot)
        }
    }

    // MARK: - Workspace Watcher Wiring

    func refreshGitStatus(for workspace: Workspace) async {
        let snapshot = await workspaceWatcher.refreshWorkspace(
            id: workspace.id,
            fallbackRootURL: workspace.rootURL,
            forcePublish: true
        )
        workspace.applyGitSnapshot(snapshot)
    }

    func stopWatchingWorkspaces() {
        watcherSyncTask?.cancel()
        watcherSyncTask = nil
        watcherRefreshTask?.cancel()
        watcherRefreshTask = nil
        workspaceWatcher.stopAllSync()
    }

    func refreshWorkspacesGitStatusIfNeeded() {
        guard startWatchingWorkspaces else { return }
        let targets = workspaces.filter {
            $0.id == activeWorkspace?.id || $0.gitBranch == nil
        }
        guard !targets.isEmpty else { return }
        let watcher = workspaceWatcher
        let pendingSync = watcherSyncTask
        let descriptors = targets.map { (id: $0.id, rootURL: $0.rootURL) }
        watcherRefreshTask?.cancel()
        watcherRefreshTask = Task.detached(priority: .utility) {
            await pendingSync?.value
            for item in descriptors {
                guard !Task.isCancelled else { return }
                await watcher.refreshWorkspace(id: item.id, fallbackRootURL: item.rootURL)
            }
        }
    }

    func configureWorkspaceWatcher() {
        let watcher = workspaceWatcher
        let previous = watcherSyncTask
        watcherSyncTask = Task.detached(priority: .utility) { [weak self] in
            await previous?.value
            guard !Task.isCancelled else { return }
            await watcher.setSnapshotHandler { [weak self] workspaceID, snapshot in
                Task { @MainActor [weak self] in
                    self?.applyGitSnapshot(snapshot, to: workspaceID)
                }
            }
        }
    }

    func syncWorkspaceWatchers() {
        guard startWatchingWorkspaces else { return }
        let targets = workspaces.map { (id: $0.id, rootURL: $0.rootURL) }
        let watcher = workspaceWatcher
        let previous = watcherSyncTask
        watcherSyncTask = Task.detached(priority: .utility) {
            await previous?.value
            guard !Task.isCancelled else { return }
            await watcher.syncWorkspaces(targets)
        }
    }

    private func applyGitSnapshot(_ snapshot: WorkspaceGitSnapshot, to workspaceID: UUID) {
        guard let workspace = workspaces.first(where: { $0.id == workspaceID }) else { return }
        workspace.applyGitSnapshot(snapshot)
    }
}
