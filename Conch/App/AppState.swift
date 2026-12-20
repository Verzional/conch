import Foundation
import Observation

/// Pure parser for the built-in `conch spawn [preset]` command intercepted before the PTY.
nonisolated enum ConchSpawnCommandParser {
    enum Result: Equatable, Sendable {
        case spawn(presetName: String?)
    }

    static func parse(_ rawCommand: String) -> Result? {
        let trimmed = rawCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("\n") else { return nil }

        let tokens = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
        guard tokens.count == 2 || tokens.count == 3 else { return nil }
        guard tokens[0].lowercased() == "conch", tokens[1].lowercased() == "spawn" else {
            return nil
        }

        if tokens.count == 2 {
            return .spawn(presetName: nil)
        }
        let preset = tokens[2].trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        return .spawn(presetName: preset.isEmpty ? nil : preset)
    }
}

@Observable
@MainActor
final class AppState {
    static let legacyPersistedPathsKey = "conch.workspacePaths"
    static let recentWorkspacePathsKey = "conch.recentWorkspacePaths"
    static let maxRecentWorkspaces = 5

    struct BlockCopyRequest: Equatable, Sendable {
        let id: UUID
        let mode: BlockCopyMode
    }

    struct SearchCommandRequest: Equatable, Sendable {
        enum Action: Equatable, Sendable {
            case open
            case next
            case previous
        }

        let id: UUID
        let action: Action
    }

    var workspaces: [Workspace] = []
    var recentWorkspaceURLs: [URL] = []
    var activeWorkspaceID: UUID? {
        didSet {
            if activeWorkspaceID != oldValue {
                if isUnstagedPopoverOpen {
                    isUnstagedPopoverOpen = false
                }
                if isTerminalSearchOpen {
                    isTerminalSearchOpen = false
                }
                if !isRestoringSession {
                    if let activeTabID = activeWorkspace?.activeTab?.id {
                        notificationCoordinator?.cancelPendingNotification(for: activeTabID)
                    }
                    schedulePersistSession()
                }
            }
        }
    }
    var isSidebarVisible: Bool = true
    var isUnstagedPopoverOpen: Bool = false {
        didSet {
            if isUnstagedPopoverOpen {
                if isQuickSwitcherOpen { isQuickSwitcherOpen = false }
                if isTerminalSearchOpen { isTerminalSearchOpen = false }
                if isShortcutCardOpen { isShortcutCardOpen = false }
            }
        }
    }
    var isQuickSwitcherOpen: Bool = false {
        didSet {
            if isQuickSwitcherOpen {
                if !oldValue {
                    revalidateRecentWorkspaces()
                }
                if isUnstagedPopoverOpen { isUnstagedPopoverOpen = false }
                if isTerminalSearchOpen { isTerminalSearchOpen = false }
                if isShortcutCardOpen { isShortcutCardOpen = false }
            }
        }
    }
    var isTerminalSearchOpen: Bool = false {
        didSet {
            if isTerminalSearchOpen {
                if isQuickSwitcherOpen { isQuickSwitcherOpen = false }
                if isUnstagedPopoverOpen { isUnstagedPopoverOpen = false }
                if isShortcutCardOpen { isShortcutCardOpen = false }
            }
        }
    }
    var isShortcutCardOpen: Bool = false {
        didSet {
            if isShortcutCardOpen {
                if isQuickSwitcherOpen { isQuickSwitcherOpen = false }
                if isUnstagedPopoverOpen { isUnstagedPopoverOpen = false }
                if isTerminalSearchOpen { isTerminalSearchOpen = false }
            }
        }
    }
    var blockCopyRequest: BlockCopyRequest?
    var searchCommandRequest: SearchCommandRequest?
    var addWorkspacePickerRequestID: UUID?
    var config: ConchConfig

    @ObservationIgnored let sessionStore: SQLiteSessionStore
    @ObservationIgnored let persistsSession: Bool
    @ObservationIgnored private let notificationCoordinator: NotificationCoordinator?
    @ObservationIgnored private let workspaceWatcher = WorkspaceWatcher()
    @ObservationIgnored private let startWatchingWorkspaces: Bool
    @ObservationIgnored private let userDefaults: UserDefaults
    @ObservationIgnored private let configURL: URL
    /// Shared live docked-mode file; `nil` when an `AppWindowCoordinator` owns it (or in tests).
    @ObservationIgnored private let dockedModeFileURL: URL?
    @ObservationIgnored private let onConfigChange: ((ConchConfig) -> Void)?
    @ObservationIgnored private let onExternalConfigReloadWithDiagnostics:
        ((ConchConfigLoadResult) -> Void)?
    @ObservationIgnored private var configSaveTask: Task<Void, Never>?
    @ObservationIgnored private var sessionSaveTask: Task<Void, Never>?
    @ObservationIgnored private var watcherSyncTask: Task<Void, Never>?
    @ObservationIgnored private var watcherRefreshTask: Task<Void, Never>?
    @ObservationIgnored private var isRestoringSession = false

    var activeWorkspace: Workspace? {
        workspaces.first { $0.id == activeWorkspaceID } ?? workspaces.first
    }

    var availableRecentWorkspaceURLs: [URL] {
        let openPaths = Set(workspaces.map { $0.rootURL.standardizedFileURL.path })
        return recentWorkspaceURLs.filter {
            !openPaths.contains($0.standardizedFileURL.path)
        }
    }

    var activeProcessCount: Int {
        workspaces.reduce(0) { $0 + $1.activeProcessCount }
    }

    var hasActiveProcess: Bool {
        workspaces.contains(where: \.hasActiveProcess)
    }

    init(
        userDefaults: UserDefaults = .standard,
        configURL: URL = ConchConfig.defaultURL,
        detectFirstRun: () -> FirstRunDefaults = { FirstRunDefaults.detect() },
        dockedModeFileURL: URL? = ConchShellIntegration.defaultDockedModeFileURL(),
        databaseURL: URL = SQLiteSessionStore.defaultDatabaseURL,
        loadPersistedWorkspaces: Bool = true,
        startWatchingWorkspaces: Bool = true,
        persistsSession: Bool = true,
        sessionStore: SQLiteSessionStore? = nil,
        notificationCoordinator: NotificationCoordinator? = nil,
        initialConfig: ConchConfig? = nil,
        initialWorkspaceURL: URL? = nil,
        onConfigChange: ((ConchConfig) -> Void)? = nil,
        onExternalConfigReloadWithDiagnostics: ((ConchConfigLoadResult) -> Void)? = nil
    ) {
        self.userDefaults = userDefaults
        self.configURL = configURL
        self.persistsSession = persistsSession
        self.sessionStore = sessionStore ?? SQLiteSessionStore(databaseURL: databaseURL)
        self.notificationCoordinator = notificationCoordinator
        self.dockedModeFileURL = dockedModeFileURL
        let resolvedConfig =
            initialConfig
            ?? ConchConfig.loadOrMaterialize(from: configURL, detectFirstRun: detectFirstRun)
        Self.syncDockedMode(resolvedConfig, url: dockedModeFileURL)
        self.config = resolvedConfig
        self.startWatchingWorkspaces = startWatchingWorkspaces
        self.onConfigChange = onConfigChange
        self.onExternalConfigReloadWithDiagnostics = onExternalConfigReloadWithDiagnostics

        let storedRecentPaths = userDefaults.stringArray(forKey: Self.recentWorkspacePathsKey) ?? []
        let storedRecentURLs = storedRecentPaths.map {
            URL(fileURLWithPath: $0, isDirectory: true)
        }
        self.recentWorkspaceURLs = Array(
            ExternalFolderResolver.filterDirectories(storedRecentURLs).prefix(
                Self.maxRecentWorkspaces
            )
        )

        if loadPersistedWorkspaces {
            restoreWorkspaces(from: databaseURL)
        } else if let initialWorkspaceURL {
            let seeded = makeWorkspace(
                rootURL: initialWorkspaceURL.standardizedFileURL,
                isActiveWorkspace: true
            )
            workspaces = [seeded]
            activeWorkspaceID = seeded.id
        }
        configureWorkspaceWatcher()
        if startWatchingWorkspaces {
            syncWorkspaceWatchers()
        }
    }

    @discardableResult
    func addWorkspace(url: URL) -> Workspace {
        let standardized = url.standardizedFileURL
        if let existing = workspaces.first(where: { $0.rootURL.standardizedFileURL == standardized }
        ) {
            activeWorkspaceID = existing.id
            recordRecentWorkspace(standardized)
            return existing
        }

        let workspace = makeWorkspace(rootURL: standardized, isActiveWorkspace: true)
        workspaces.append(workspace)
        activeWorkspaceID = workspace.id
        recordRecentWorkspace(standardized)
        schedulePersistSession()
        syncWorkspaceWatchers()
        return workspace
    }

    @discardableResult
    func addOrFocusWorkspace(at url: URL) -> Workspace {
        addWorkspace(url: url)
    }

    func removeWorkspace(id: UUID) {
        guard let index = workspaces.firstIndex(where: { $0.id == id }) else { return }
        let removed = workspaces.remove(at: index)
        for tab in removed.tabs {
            notificationCoordinator?.cancelPendingNotification(for: tab.id, evictCooldown: true)
            for pane in tab.allPanes {
                pane.captureScrollbackForPersistence = nil
                pane.needsConfirmClose = nil
            }
        }
        if activeWorkspaceID == id {
            let nextIndex = min(index, workspaces.count - 1)
            activeWorkspaceID =
                workspaces.indices.contains(nextIndex) ? workspaces[nextIndex].id : nil
        }
        recordRecentWorkspace(removed.rootURL)
        schedulePersistSession()
        syncWorkspaceWatchers()
    }

    func revalidateRecentWorkspaces() {
        let validated = Array(
            ExternalFolderResolver.filterDirectories(recentWorkspaceURLs).prefix(
                Self.maxRecentWorkspaces
            )
        )
        guard validated != recentWorkspaceURLs else { return }
        recentWorkspaceURLs = validated
        if persistsSession {
            userDefaults.set(validated.map(\.path), forKey: Self.recentWorkspacePathsKey)
        }
    }

    private func recordRecentWorkspace(_ url: URL) {
        let standardized = url.standardizedFileURL
        var candidates = recentWorkspaceURLs.filter {
            $0.standardizedFileURL.path != standardized.path
        }
        candidates.insert(standardized, at: 0)
        let validated = Array(
            ExternalFolderResolver.filterDirectories(candidates).prefix(Self.maxRecentWorkspaces)
        )
        if recentWorkspaceURLs != validated {
            recentWorkspaceURLs = validated
        }
        if persistsSession {
            userDefaults.set(validated.map(\.path), forKey: Self.recentWorkspacePathsKey)
        }
    }

    func selectWorkspace(offset: Int) {
        guard !workspaces.isEmpty,
            let currentID = activeWorkspaceID,
            let currentIndex = workspaces.firstIndex(where: { $0.id == currentID })
        else {
            activeWorkspaceID = workspaces.first?.id
            return
        }
        let nextIndex = (currentIndex + offset + workspaces.count) % workspaces.count
        activeWorkspaceID = workspaces[nextIndex].id
    }

    func selectWorkspace(at oneBasedIndex: Int) {
        let index = oneBasedIndex - 1
        guard workspaces.indices.contains(index) else { return }
        activeWorkspaceID = workspaces[index].id
    }

    func moveWorkspace(fromID sourceID: UUID, toID destinationID: UUID, persist: Bool = true) {
        guard sourceID != destinationID,
            let sourceIndex = workspaces.firstIndex(where: { $0.id == sourceID }),
            let destinationIndex = workspaces.firstIndex(where: { $0.id == destinationID })
        else {
            return
        }
        let workspace = workspaces.remove(at: sourceIndex)
        workspaces.insert(workspace, at: destinationIndex)
        if persist {
            schedulePersistSession()
        }
    }

    func persistSessionOrder() {
        schedulePersistSession()
    }

    func applySharedConfig(_ sanitized: ConchConfig) {
        guard sanitized != config else { return }
        Self.syncDockedMode(sanitized, url: dockedModeFileURL)
        config = sanitized
    }

    /// Writes the shared live mode file before SwiftUI observes the new config so every
    /// running zsh `precmd` already sees the new docked/classic mode.
    private static func syncDockedMode(_ config: ConchConfig, url: URL?) {
        guard let url else { return }
        ConchShellIntegration.syncDockedModeFile(enabled: config.dockedInputBar, url: url)
    }

    func updateConfig(_ newConfig: ConchConfig) {
        if let onConfigChange {
            onConfigChange(newConfig)
            return
        }

        var sanitized = newConfig
        sanitized.fontSize = ConchConfig.clampedFontSize(newConfig.fontSize)
        sanitized.notificationThresholdSeconds = ConchConfig.clampedNotificationThreshold(
            newConfig.notificationThresholdSeconds)
        guard sanitized != config else { return }
        Self.syncDockedMode(sanitized, url: dockedModeFileURL)
        config = sanitized

        let url = configURL
        let previous = configSaveTask
        previous?.cancel()
        configSaveTask = Task.detached(priority: .utility) {
            await previous?.value
            guard !Task.isCancelled else { return }
            try? sanitized.save(to: url)
        }
    }

    func toggleQuickSwitcher() {
        isQuickSwitcherOpen.toggle()
    }

    func toggleShortcutCard() {
        isShortcutCardOpen.toggle()
    }

    func toggleUnstagedPopover() {
        isUnstagedPopoverOpen.toggle()
        if isUnstagedPopoverOpen, let workspace = activeWorkspace {
            Task { [weak self] in
                await self?.refreshGitStatus(for: workspace)
            }
        }
    }

    func openUnstagedFile(_ file: WorkspaceGitFile, in workspace: Workspace) {
        guard file.status != .deleted,
            let fileURL = try? WorkspaceWatcherFilter.resolvedFileURL(
                relativePath: file.path,
                in: workspace.rootURL
            ),
            FileManager.default.fileExists(atPath: fileURL.path)
        else {
            return
        }
        isUnstagedPopoverOpen = false
        ExternalEditorLauncher.open(
            FileLocation(url: fileURL, line: nil, column: nil),
            editor: config.externalEditor
        )
    }

    func requestBlockCopy(mode: BlockCopyMode = .all) {
        blockCopyRequest = BlockCopyRequest(id: UUID(), mode: mode)
    }

    func openTerminalSearch() {
        guard activeWorkspace?.activeTab != nil else { return }
        isTerminalSearchOpen = true
        searchCommandRequest = SearchCommandRequest(id: UUID(), action: .open)
    }

    func closeTerminalSearch() {
        if isTerminalSearchOpen {
            isTerminalSearchOpen = false
        }
    }

    func findNextInTerminal() {
        guard isTerminalSearchOpen else { return }
        searchCommandRequest = SearchCommandRequest(id: UUID(), action: .next)
    }

    func findPreviousInTerminal() {
        guard isTerminalSearchOpen else { return }
        searchCommandRequest = SearchCommandRequest(id: UUID(), action: .previous)
    }

    func dismissAllOverlays() {
        if isQuickSwitcherOpen { isQuickSwitcherOpen = false }
        if isUnstagedPopoverOpen { isUnstagedPopoverOpen = false }
        if isTerminalSearchOpen { isTerminalSearchOpen = false }
        if isShortcutCardOpen { isShortcutCardOpen = false }
    }

    func focusTab(workspaceID: UUID, tabID: UUID, paneID: UUID? = nil) {
        guard let workspace = workspaces.first(where: { $0.id == workspaceID }),
            let tab = workspace.tabs.first(where: { $0.id == tabID })
        else {
            return
        }
        dismissAllOverlays()
        notificationCoordinator?.cancelPendingNotification(for: tabID)

        var didChange = false
        if activeWorkspaceID != workspaceID {
            activeWorkspaceID = workspaceID
            didChange = true
        }
        if workspace.activeTabID != tabID {
            workspace.activeTabID = tabID
            didChange = true
        }
        if let paneID,
            tab.rootNode.pane(id: paneID) != nil,
            tab.focusedPaneID != paneID
        {
            tab.focusedPaneID = paneID
            didChange = true
        }
        if didChange {
            schedulePersistSession()
        }
    }

    func requestAddWorkspacePicker() {
        addWorkspacePickerRequestID = UUID()
    }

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
            isActive: workspace.id == activeWorkspace?.id
        )
        schedulePersistSession()
        return tab
    }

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

    func reloadConfigFromDisk() {
        let loadResult = ConchConfig.loadWithDiagnostics(from: configURL)
        if let onExternalConfigReloadWithDiagnostics {
            onExternalConfigReloadWithDiagnostics(loadResult)
        } else if loadResult.config != config {
            applySharedConfig(loadResult.config)
        }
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

    func updateTabWorkingDirectory(_ directory: URL, for tab: TerminalTab, in workspace: Workspace) {
        updatePaneWorkingDirectory(directory, for: tab.focusedPane, in: workspace)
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
            isActive: true
        )
        tab.rootNode = tab.rootNode.splitting(
            paneID: tab.focusedPaneID,
            axis: axis,
            newPane: newPane
        )
        tab.focusedPaneID = newPane.id
        closeTerminalSearch()
        schedulePersistSession()
    }

    func focusPane(id paneID: UUID, in tab: TerminalTab, workspace: Workspace) {
        guard tab.rootNode.pane(id: paneID) != nil else { return }
        guard tab.focusedPaneID != paneID else { return }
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
        tab.focusedPaneID = nextPaneID
        closeTerminalSearch()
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

    func closeActiveTab() {
        guard let workspace = activeWorkspace, let tabID = workspace.activeTab?.id else { return }
        closeTab(id: tabID, in: workspace)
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

    func makeSessionSnapshot() -> SessionSnapshot {
        let workspaceSnapshots = workspaces.enumerated().map { wsIndex, workspace in
            let tabSnapshots = workspace.tabs.enumerated().map { tabIndex, tab in
                PersistedTabSnapshot(
                    id: tab.id,
                    name: tab.name,
                    kind: tab.kind,
                    initialCommand: nil,
                    iconSymbol: tab.iconSymbol,
                    lastWorkingDirectory: tab.focusedPane.lastWorkingDirectory?.path,
                    sortOrder: tabIndex,
                    splitLayout: tab.isSplit ? tab.rootNode.toPersisted() : nil,
                    focusedPaneID: tab.isSplit ? tab.focusedPaneID : nil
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

    /// Awaits any in-flight asynchronous SQLite/config saves (used by tests and clean shutdown).
    func flushPersistence() async {
        await configSaveTask?.value
        await sessionSaveTask?.value
    }

    private func configureWorkspaceWatcher() {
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

    private func syncWorkspaceWatchers() {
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

    private func makeWorkspace(rootURL: URL, isActiveWorkspace: Bool) -> Workspace {
        let workspace = Workspace(rootURL: rootURL)
        let activeTabID = workspace.activeTab?.id
        for tab in workspace.tabs {
            TerminalSurfaceBootstrapper.configureIfNeeded(
                tab: tab,
                workingDirectory: workspace.rootURL,
                config: config,
                isActive: isActiveWorkspace && tab.id == activeTabID
            )
        }
        return workspace
    }

    private func restoreWorkspaces(from databaseURL: URL) {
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

    private func schedulePersistSession() {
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
}
