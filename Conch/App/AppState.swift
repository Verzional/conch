import Foundation
import Observation

// MARK: - Built-in Spawn Command Parser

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

// MARK: - App State

/// Window-scoped `@Observable` root owning open workspaces, active selection, modal overlay
/// flags, and configuration for one Conch window session.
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

    struct ClearScrollbackRequest: Equatable, Sendable {
        let id: UUID
        let paneID: UUID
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
                if isWorktreesOverlayPresented {
                    isWorktreesOverlayPresented = false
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
                if isWorktreesOverlayPresented { isWorktreesOverlayPresented = false }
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
                if isWorktreesOverlayPresented { isWorktreesOverlayPresented = false }
            }
        }
    }
    var isTerminalSearchOpen: Bool = false {
        didSet {
            if isTerminalSearchOpen {
                if isQuickSwitcherOpen { isQuickSwitcherOpen = false }
                if isUnstagedPopoverOpen { isUnstagedPopoverOpen = false }
                if isShortcutCardOpen { isShortcutCardOpen = false }
                if isWorktreesOverlayPresented { isWorktreesOverlayPresented = false }
            }
        }
    }
    var isShortcutCardOpen: Bool = false {
        didSet {
            if isShortcutCardOpen {
                if isQuickSwitcherOpen { isQuickSwitcherOpen = false }
                if isUnstagedPopoverOpen { isUnstagedPopoverOpen = false }
                if isTerminalSearchOpen { isTerminalSearchOpen = false }
                if isWorktreesOverlayPresented { isWorktreesOverlayPresented = false }
            }
        }
    }
    var isWorktreesOverlayPresented: Bool = false {
        didSet {
            if isWorktreesOverlayPresented {
                if isQuickSwitcherOpen { isQuickSwitcherOpen = false }
                if isUnstagedPopoverOpen { isUnstagedPopoverOpen = false }
                if isTerminalSearchOpen { isTerminalSearchOpen = false }
                if isShortcutCardOpen { isShortcutCardOpen = false }
            } else {
                worktreesTargetWorkspaceID = nil
            }
        }
    }
    var worktreesTargetWorkspaceID: UUID? = nil
    var blockCopyRequest: BlockCopyRequest?
    var clearScrollbackRequest: ClearScrollbackRequest?
    var searchCommandRequest: SearchCommandRequest?
    var addWorkspacePickerRequestID: UUID?
    var closedSessionStack = ClosedSessionStack()
    var config: ConchConfig
    var customThemes: [CustomTheme]
    var isSystemDarkMode: Bool

    var effectiveTheme: ResolvedConchTheme {
        config.resolvedTheme(systemIsDark: isSystemDarkMode, customThemes: customThemes)
    }

    @ObservationIgnored let sessionStore: SQLiteSessionStore
    @ObservationIgnored let persistsSession: Bool
    @ObservationIgnored let notificationCoordinator: NotificationCoordinator?
    @ObservationIgnored let workspaceWatcher = WorkspaceWatcher()
    @ObservationIgnored let startWatchingWorkspaces: Bool
    @ObservationIgnored let userDefaults: UserDefaults
    @ObservationIgnored private let configURL: URL
    /// Shared live docked-mode file; `nil` when an `AppWindowCoordinator` owns it (or in tests).
    @ObservationIgnored private let dockedModeFileURL: URL?
    @ObservationIgnored private let onConfigChange: ((ConchConfig) -> Void)?
    @ObservationIgnored private let onExternalConfigReloadWithDiagnostics: ((ConchConfigLoadResult) -> Void)?
    @ObservationIgnored var configSaveTask: Task<Void, Never>?
    @ObservationIgnored var sessionSaveTask: Task<Void, Never>?
    @ObservationIgnored var watcherSyncTask: Task<Void, Never>?
    @ObservationIgnored var watcherRefreshTask: Task<Void, Never>?
    @ObservationIgnored var isRestoringSession = false

    var activeWorkspace: Workspace? {
        workspaces.first { $0.id == activeWorkspaceID } ?? workspaces.first
    }

    var worktreesTargetWorkspace: Workspace? {
        if let worktreesTargetWorkspaceID,
            let targeted = workspaces.first(where: { $0.id == worktreesTargetWorkspaceID })
        {
            return targeted
        }
        return activeWorkspace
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

    var canReopenClosedItem: Bool {
        !closedSessionStack.isEmpty
    }

    // MARK: Initialization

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
        initialCustomThemes: [CustomTheme]? = nil,
        initialSystemIsDarkMode: Bool = true,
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
        let resolvedConfig: ConchConfig
        let resolvedCustomThemes: [CustomTheme]
        if let initialConfig {
            resolvedConfig = initialConfig
            resolvedCustomThemes = initialCustomThemes ?? []
        } else {
            let loadResult = ConchConfig.loadOrMaterializeWithDiagnostics(
                from: configURL,
                detectFirstRun: detectFirstRun
            )
            resolvedConfig = loadResult.config
            resolvedCustomThemes = initialCustomThemes ?? loadResult.customThemes
        }
        Self.syncDockedMode(resolvedConfig, url: dockedModeFileURL)
        self.config = resolvedConfig
        self.customThemes = resolvedCustomThemes
        self.isSystemDarkMode = initialSystemIsDarkMode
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

    // MARK: Workspace Management

    @discardableResult
    func addWorkspace(url: URL) -> Workspace {
        let standardized = url.standardizedFileURL
        let canonical = GitWorktreeParser.canonicalPath(for: standardized)
        if let existing = workspaces.first(where: {
            GitWorktreeParser.canonicalPath(for: $0.rootURL) == canonical
        }) {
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
        closedSessionStack.removeAll(forWorkspaceID: id)
        for tab in removed.tabs {
            notificationCoordinator?.cancelPendingNotification(for: tab.id, evictCooldown: true)
            for pane in tab.allPanes {
                pane.captureScrollbackForPersistence = nil
                pane.needsConfirmClose = nil
                pane.releasePlatformView()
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

    func makeWorkspace(rootURL: URL, isActiveWorkspace: Bool) -> Workspace {
        let workspace = Workspace(rootURL: rootURL)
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

    // MARK: Configuration

    func applySharedConfig(_ sanitized: ConchConfig, customThemes: [CustomTheme]? = nil) {
        if let customThemes, self.customThemes != customThemes {
            self.customThemes = customThemes
        }
        guard sanitized != config else { return }
        Self.syncDockedMode(sanitized, url: dockedModeFileURL)
        config = sanitized
    }

    func applySystemAppearance(isDark: Bool) {
        guard isDark != isSystemDarkMode else { return }
        isSystemDarkMode = isDark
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

    func reloadConfigFromDisk() {
        let loadResult = ConchConfig.loadWithDiagnostics(from: configURL)
        if let onExternalConfigReloadWithDiagnostics {
            onExternalConfigReloadWithDiagnostics(loadResult)
        } else {
            applySharedConfig(loadResult.config, customThemes: loadResult.customThemes)
        }
    }

    // MARK: Overlays & Navigation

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

    func toggleWorktreesOverlay(for workspaceID: UUID? = nil) {
        let resolvedTargetID = workspaceID ?? activeWorkspace?.id
        if isWorktreesOverlayPresented,
            workspaceID == nil || worktreesTargetWorkspace?.id == resolvedTargetID
        {
            isWorktreesOverlayPresented = false
            return
        }
        openWorktreesOverlay(for: workspaceID)
    }

    func openWorktreesOverlay(for workspaceID: UUID?) {
        worktreesTargetWorkspaceID = workspaceID ?? activeWorkspace?.id
        isWorktreesOverlayPresented = true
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

    func requestClearScrollback() {
        guard let pane = activeWorkspace?.activeTab?.focusedPane else { return }
        clearScrollbackRequest = ClearScrollbackRequest(id: UUID(), paneID: pane.id)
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
        if isWorktreesOverlayPresented { isWorktreesOverlayPresented = false }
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
            tab.zoomedPaneID = nil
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
}
