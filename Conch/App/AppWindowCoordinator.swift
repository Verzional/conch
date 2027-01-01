import AppKit
import Foundation
import Observation
import SwiftUI

// MARK: - Close Shortcut Policy & Focused Values

/// Pure decision policy for `⌘W` across primary saved windows and secondary scratch windows.
nonisolated enum WindowCloseShortcutPolicy {
    enum Action: Equatable, Sendable {
        case closePane
        case closeTab
        case closeWindow
        case keepOpen
    }

    static func resolveCommandW(
        persistsSession: Bool,
        workspaceCount: Int,
        activeWorkspaceTabCount: Int,
        activeTabPaneCount: Int = 1
    ) -> Action {
        if activeTabPaneCount > 1 {
            return .closePane
        }
        if activeWorkspaceTabCount > 1 {
            return .closeTab
        }
        if !persistsSession && workspaceCount <= 1 && activeWorkspaceTabCount <= 1 {
            return .closeWindow
        }
        return .keepOpen
    }
}

private struct ConchAppStateFocusedKey: FocusedValueKey {
    typealias Value = AppState
}

extension FocusedValues {
    var conchAppState: AppState? {
        get { self[ConchAppStateFocusedKey.self] }
        set { self[ConchAppStateFocusedKey.self] = newValue }
    }
}

// MARK: - App Window Coordinator

/// App-wide multi-window coordinator owning shared singletons (`SQLiteSessionStore`, `ConchConfig`,
/// `NotificationCoordinator`) and managing Option A window sessions:
/// - The primary window loads and persists the SQLite workspace/tab/scrollback session.
/// - Secondary windows opened via `⌘N` share config & read-only history while keeping scratch
///   workspaces/tabs isolated from SQLite session persistence.
@Observable
@MainActor
final class AppWindowCoordinator {
    @MainActor
    final class WindowSession {
        let id: UUID
        let appState: AppState
        let isPrimary: Bool
        let inputBridge = ActiveTerminalInputBridge()
        weak var window: NSWindow?
        var isConfirmedWindowClose: Bool = false
        var isConfirmingWindowClose: Bool = false

        init(id: UUID, appState: AppState, isPrimary: Bool, window: NSWindow? = nil) {
            self.id = id
            self.appState = appState
            self.isPrimary = isPrimary
            self.window = window
        }
    }

    var config: ConchConfig
    var customThemes: [CustomTheme]
    var configWarnings: [ConfigDiagnostic]
    var dismissedWarningsFingerprint: String?
    var diagnosticsToastWindowID: UUID?
    var diagnosticsToastToken: UUID?
    var activePaneDrag: PaneDragSource? = nil
    private(set) var openWindowCount: Int = 0

    @ObservationIgnored let sessionStore: SQLiteSessionStore
    @ObservationIgnored let notificationCoordinator: NotificationCoordinator
    let systemAppearanceObserver: SystemAppearanceObserver
    let secureKeyboardEntry: SecureKeyboardEntryController
    let globalHotKeyController: GlobalHotKeyController
    let quickTerminalController: QuickTerminalController
    @ObservationIgnored let userDefaults: UserDefaults
    @ObservationIgnored let configURL: URL
    @ObservationIgnored private let dockedModeFileURL: URL?
    @ObservationIgnored private let startWatchingWorkspaces: Bool
    @ObservationIgnored private let registerGlobalHotKey: Bool
    @ObservationIgnored private var configSaveTask: Task<Void, Never>?
    @ObservationIgnored private var diagnosticsToastTask: Task<Void, Never>?
    @ObservationIgnored private var sessions: [UUID: WindowSession] = [:]
    @ObservationIgnored private var sessionOrder: [UUID] = []
    @ObservationIgnored private(set) var lastActiveWindowID: UUID?
    @ObservationIgnored private var pendingExternalFolderURLs: [URL] = []
    @ObservationIgnored private var isConfirmingTermination = false
    @ObservationIgnored private var isTerminatingConfirmed = false

    /// Injectable confirmation presenter so close/quit guards remain unit-testable without modal hangs.
    @ObservationIgnored var confirmCloseHandler:
        (
            _ scope: CloseGuardScope,
            _ window: NSWindow?,
            _ onConfirm: @escaping () -> Void,
            _ onCancel: (() -> Void)?
        ) -> Void = { scope, window, onConfirm, onCancel in
            ActiveProcessGuard.confirm(
                scope,
                window: window,
                onConfirm: onConfirm,
                onCancel: onCancel
            )
        }

    var configWarningsFingerprint: String {
        Self.fingerprint(for: configWarnings)
    }

    var visibleConfigWarnings: [ConfigDiagnostic] {
        guard !configWarnings.isEmpty else { return [] }
        if dismissedWarningsFingerprint == configWarningsFingerprint {
            return []
        }
        return configWarnings
    }

    nonisolated static func fingerprint(for warnings: [ConfigDiagnostic]) -> String {
        warnings.map { "\($0.line):\($0.message)" }.joined(separator: "\n")
    }

    var isSystemDarkMode: Bool {
        systemAppearanceObserver.isDarkMode
    }

    var resolvedTheme: ResolvedConchTheme {
        config.resolvedTheme(systemIsDark: isSystemDarkMode, customThemes: customThemes)
    }

    var hasPrimaryWindow: Bool {
        sessions.values.contains(where: \.isPrimary)
    }

    var allWindowSessions: [WindowSession] {
        sessionOrder.compactMap { sessions[$0] }
    }

    // MARK: Initialization

    init(
        userDefaults: UserDefaults = .standard,
        configURL: URL = ConchConfig.defaultURL,
        detectFirstRun: () -> FirstRunDefaults = { FirstRunDefaults.detect() },
        dockedModeFileURL: URL? = ConchShellIntegration.defaultDockedModeFileURL(),
        databaseURL: URL = SQLiteSessionStore.defaultDatabaseURL,
        startWatchingWorkspaces: Bool = true,
        notificationCoordinator: NotificationCoordinator = NotificationCoordinator(),
        systemAppearanceObserver: SystemAppearanceObserver = SystemAppearanceObserver(),
        secureKeyboardEntry: SecureKeyboardEntryController? = nil,
        globalHotKeyController: GlobalHotKeyController? = nil,
        registerGlobalHotKey: Bool? = nil
    ) {
        self.userDefaults = userDefaults
        self.configURL = configURL
        self.sessionStore = SQLiteSessionStore(databaseURL: databaseURL)
        self.dockedModeFileURL = dockedModeFileURL
        let loadResult = ConchConfig.loadOrMaterializeWithDiagnostics(
            from: configURL,
            detectFirstRun: detectFirstRun
        )
        Self.syncDockedMode(loadResult.config, url: dockedModeFileURL)
        self.config = loadResult.config
        self.customThemes = loadResult.customThemes
        self.configWarnings = loadResult.warnings
        self.startWatchingWorkspaces = startWatchingWorkspaces
        self.notificationCoordinator = notificationCoordinator
        self.systemAppearanceObserver = systemAppearanceObserver
        self.secureKeyboardEntry =
            secureKeyboardEntry ?? SecureKeyboardEntryController(userDefaults: userDefaults)
        self.globalHotKeyController = globalHotKeyController ?? GlobalHotKeyController()
        self.registerGlobalHotKey =
            registerGlobalHotKey
            ?? (globalHotKeyController != nil || !ConchRuntimeEnvironment.isRunningUnitTests())
        self.quickTerminalController = QuickTerminalController()
        self.quickTerminalController.bind(coordinator: self)

        self.globalHotKeyController.onHotKeyPressed = { [weak self] in
            self?.toggleQuickTerminal()
        }
        if self.registerGlobalHotKey {
            self.globalHotKeyController.update(combo: self.config.quickTerminalHotkey)
        }

        self.systemAppearanceObserver.onChange = { [weak self] isDark in
            self?.propagateSystemAppearance(isDark: isDark)
        }

        self.notificationCoordinator.onSelectTab = { [weak self] workspaceID, tabID, paneID in
            _ = self?.focusTabAcrossWindows(
                workspaceID: workspaceID, tabID: tabID, paneID: paneID
            )
        }
        self.notificationCoordinator.defaultShouldDeliver = { [weak self] workspaceID, tabID in
            self?.canDeliverNotification(workspaceID: workspaceID, tabID: tabID) ?? false
        }
    }

    // MARK: Window Session Lifecycle

    /// Creates and registers an `AppState` for a newly opened window.
    /// Cold launch (or reopening after all windows were closed) creates the primary saved session;
    /// opening another window while any Conch window is open creates a clean secondary scratch session.
    func makeWindowState(windowID: UUID = UUID()) -> AppState {
        if let existing = sessions[windowID] {
            return existing.appState
        }

        let isPrimary = sessions.isEmpty
        let seedURL: URL?
        if isPrimary {
            seedURL = nil
        } else {
            seedURL =
                activeAppState(focused: nil)?.activeWorkspace?.rootURL
                ?? FileManager.default.homeDirectoryForCurrentUser
        }

        // The coordinator owns the shared mode file; window states must not write it.
        let appState = AppState(
            userDefaults: userDefaults,
            configURL: configURL,
            dockedModeFileURL: nil,
            databaseURL: sessionStore.databaseURL,
            loadPersistedWorkspaces: isPrimary,
            startWatchingWorkspaces: startWatchingWorkspaces,
            persistsSession: isPrimary,
            sessionStore: sessionStore,
            notificationCoordinator: notificationCoordinator,
            initialConfig: config,
            initialCustomThemes: customThemes,
            initialSystemIsDarkMode: isSystemDarkMode,
            initialWorkspaceURL: seedURL,
            onConfigChange: { [weak self] updated in
                self?.updateConfig(updated)
            },
            onExternalConfigReloadWithDiagnostics: { [weak self] loadResult in
                self?.applyReloadedConfig(
                    loadResult.config,
                    warnings: loadResult.warnings,
                    customThemes: loadResult.customThemes
                )
            }
        )

        let session = WindowSession(id: windowID, appState: appState, isPrimary: isPrimary)
        sessions[windowID] = session
        sessionOrder.append(windowID)
        openWindowCount = sessions.count
        if lastActiveWindowID == nil {
            lastActiveWindowID = windowID
        }

        if !pendingExternalFolderURLs.isEmpty {
            let queued = pendingExternalFolderURLs
            pendingExternalFolderURLs.removeAll()
            for folderURL in queued {
                appState.addOrFocusWorkspace(at: folderURL)
            }
        }

        return appState
    }

    func session(for windowID: UUID) -> WindowSession? {
        sessions[windowID]
    }

    func window(for windowID: UUID) -> NSWindow? {
        sessions[windowID]?.window
    }

    func toggleQuickTerminal() {
        quickTerminalController.toggle()
    }

    func window(for appState: AppState) -> NSWindow? {
        if quickTerminalController.appState === appState {
            return quickTerminalController.panel
        }
        return sessions.values.first(where: { $0.appState === appState })?.window
    }

    func windowID(for appState: AppState) -> UUID? {
        sessions.values.first(where: { $0.appState === appState })?.id
    }

    func attachWindow(_ window: NSWindow, for windowID: UUID) {
        guard let session = sessions[windowID] else { return }
        session.window = window
        if window.isKeyWindow || window.isMainWindow || lastActiveWindowID == nil {
            lastActiveWindowID = windowID
        }
    }

    func markWindowActive(_ windowID: UUID) {
        guard let session = sessions[windowID] else { return }
        lastActiveWindowID = windowID
        if let activeTabID = session.appState.activeWorkspace?.activeTab?.id {
            notificationCoordinator.cancelPendingNotification(for: activeTabID)
        }
    }

    /// Re-validates whether a deferred notification for `(workspaceID, tabID)` is still eligible
    /// for delivery: returns `false` if notifications were disabled, the tab/workspace was closed,
    /// or the target tab has since become active in the currently key Conch window while Conch is
    /// frontmost.
    func canDeliverNotification(
        workspaceID: UUID,
        tabID: UUID,
        isAppActive: Bool = NSApp?.isActive ?? false
    ) -> Bool {
        guard config.notificationsEnabled else { return false }
        for id in sessionOrder {
            guard let session = sessions[id] else { continue }
            guard let workspace = session.appState.workspaces.first(where: { $0.id == workspaceID }),
                workspace.tabs.contains(where: { $0.id == tabID })
            else {
                continue
            }
            let isActiveInSession =
                session.appState.activeWorkspace?.id == workspaceID
                && workspace.activeTab?.id == tabID
            let isKeyWindow = session.window?.isKeyWindow ?? (lastActiveWindowID == id)
            let isFrontmostTab = isActiveInSession && isKeyWindow
            return TerminalNotificationPolicy.shouldDeliver(
                notificationsEnabled: session.appState.config.notificationsEnabled,
                isAppActive: isAppActive,
                isTabActive: isFrontmostTab
            )
        }
        return false
    }

    func activeAppState(focused: AppState?, keyWindow: NSWindow? = NSApp?.keyWindow) -> AppState? {
        if let keyWindow,
            WindowClassifier.isQuickTerminalWindow(keyWindow),
            let quickState = quickTerminalController.appState
        {
            return quickState
        }
        if let focused {
            return focused
        }
        if let keyWindow,
            let matching = sessions.values.first(where: { $0.window === keyWindow })
        {
            return matching.appState
        }
        if let lastActiveWindowID, let lastSession = sessions[lastActiveWindowID] {
            return lastSession.appState
        }
        if let primary = sessions.values.first(where: \.isPrimary) {
            return primary.appState
        }
        return sessionOrder.compactMap { sessions[$0]?.appState }.first
    }

    @discardableResult
    func openExternalFolders(_ urls: [URL], in windowID: UUID? = nil) -> Bool {
        let validDirectories = ExternalFolderResolver.filterDirectories(urls)
        guard !validDirectories.isEmpty else { return false }

        let targetSession: WindowSession?
        if let windowID, let explicit = sessions[windowID] {
            targetSession = explicit
        } else if let lastActiveWindowID, let last = sessions[lastActiveWindowID] {
            targetSession = last
        } else if let primary = sessions.values.first(where: \.isPrimary) {
            targetSession = primary
        } else {
            targetSession = allWindowSessions.first
        }

        guard let targetSession else {
            for directory in validDirectories {
                if !pendingExternalFolderURLs.contains(where: { $0.path == directory.path }) {
                    pendingExternalFolderURLs.append(directory)
                }
            }
            return true
        }

        for directory in validDirectories {
            targetSession.appState.addOrFocusWorkspace(at: directory)
        }
        lastActiveWindowID = targetSession.id

        if let window = targetSession.window {
            if window.isMiniaturized {
                window.deminiaturize(nil)
            }
            NSApp?.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }
        return true
    }

    // MARK: Active Process Guards & Termination

    func activeProcessCount() -> Int {
        allWindowSessions.reduce(0) { $0 + $1.appState.activeProcessCount }
            + quickTerminalController.activeProcessCount
    }

    func requestCloseFocusedPane(in appState: AppState) {
        guard let workspace = appState.activeWorkspace, let tab = workspace.activeTab else { return }
        if tab.isSplit {
            if tab.focusedPane.hasActiveProcess {
                let targetWindow = window(for: appState)
                guard targetWindow?.attachedSheet == nil else { return }
                confirmCloseHandler(
                    .pane(tabName: tab.name), targetWindow,
                    {
                        appState.closeFocusedPane()
                    }, nil)
            } else {
                appState.closeFocusedPane()
            }
        } else {
            requestCloseActiveTab(in: appState)
        }
    }

    func requestCloseActiveTab(in appState: AppState) {
        guard let workspace = appState.activeWorkspace, let tab = workspace.activeTab else { return }
        requestCloseTab(id: tab.id, in: workspace, appState: appState)
    }

    func requestCloseTab(id tabID: UUID, in workspace: Workspace, appState: AppState) {
        guard workspace.tabs.count > 1,
            let tab = workspace.tabs.first(where: { $0.id == tabID })
        else {
            return
        }
        let activeCount = tab.activeProcessCount
        if activeCount == 0 {
            appState.closeTab(id: tabID, in: workspace)
            return
        }
        let targetWindow = window(for: appState)
        guard targetWindow?.attachedSheet == nil else { return }
        confirmCloseHandler(
            .tab(tabName: tab.name, activePaneCount: activeCount),
            targetWindow,
            { appState.closeTab(id: tabID, in: workspace) },
            nil
        )
    }

    func requestRemoveWorkspace(id workspaceID: UUID, in appState: AppState) {
        guard let workspace = appState.workspaces.first(where: { $0.id == workspaceID }) else {
            return
        }
        let activeTabs = workspace.activeTabCount
        if activeTabs == 0 {
            appState.removeWorkspace(id: workspaceID)
            return
        }
        let targetWindow = window(for: appState)
        guard targetWindow?.attachedSheet == nil else { return }
        confirmCloseHandler(
            .workspace(workspaceName: workspace.name, activeTabCount: activeTabs),
            targetWindow,
            { appState.removeWorkspace(id: workspaceID) },
            nil
        )
    }

    func requestRemoveWorktree(
        _ worktree: GitWorktree,
        in repoDirectoryURL: URL,
        appState: AppState,
        onComplete: @escaping (Result<Void, Error>) -> Void
    ) {
        let canonicalTarget = GitWorktreeParser.canonicalPath(for: worktree.url)
        var matchingOpenWorkspaces: [(appState: AppState, workspace: Workspace)] = []
        let allStates: [AppState] = {
            let sessionStates = allWindowSessions.map(\.appState)
            if sessionStates.contains(where: { $0 === appState }) {
                return sessionStates
            }
            return sessionStates + [appState]
        }()

        for state in allStates {
            for workspace in state.workspaces
            where GitWorktreeParser.canonicalPath(for: workspace.rootURL) == canonicalTarget {
                matchingOpenWorkspaces.append((state, workspace))
            }
        }

        let activeTabCount = matchingOpenWorkspaces.reduce(0) {
            $0 + $1.workspace.activeTabCount
        }

        let executeRemoval: () -> Void = {
            Task {
                do {
                    try await GitWorktreeService.removeWorktree(worktree, in: repoDirectoryURL)
                    for match in matchingOpenWorkspaces {
                        match.appState.removeWorkspace(id: match.workspace.id)
                    }
                    onComplete(.success(()))
                } catch {
                    onComplete(.failure(error))
                }
            }
        }

        guard activeTabCount > 0 else {
            executeRemoval()
            return
        }

        let targetWindow = window(for: appState)
        guard targetWindow?.attachedSheet == nil else {
            onComplete(.failure(CancellationError()))
            return
        }

        confirmCloseHandler(
            .workspace(workspaceName: worktree.folderName, activeTabCount: activeTabCount),
            targetWindow,
            executeRemoval,
            { onComplete(.failure(CancellationError())) }
        )
    }

    func handleWindowShouldClose(windowID: UUID, sender: NSWindow) -> Bool {
        guard let session = sessions[windowID] else { return true }
        if isTerminatingConfirmed || session.isConfirmedWindowClose {
            return true
        }
        let activeCount = session.appState.activeProcessCount
        guard activeCount > 0 else { return true }

        if session.isConfirmingWindowClose || sender.attachedSheet != nil {
            return false
        }

        session.isConfirmingWindowClose = true
        confirmCloseHandler(
            .window(activeProcessCount: activeCount),
            sender,
            { [weak session, weak sender] in
                session?.isConfirmingWindowClose = false
                session?.isConfirmedWindowClose = true
                sender?.close()
            },
            { [weak session] in
                session?.isConfirmingWindowClose = false
            }
        )
        return false
    }

    func handleApplicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if isTerminatingConfirmed {
            return .terminateNow
        }
        let totalActive = activeProcessCount()
        guard totalActive > 0 else {
            return .terminateNow
        }
        if isConfirmingTermination {
            return .terminateLater
        }

        let busyWindowCount =
            allWindowSessions.filter { $0.appState.hasActiveProcess }.count
            + (quickTerminalController.hasActiveProcess ? 1 : 0)
        let targetWindow = resolveTerminationAlertWindow()

        isConfirmingTermination = true
        confirmCloseHandler(
            .application(activeProcessCount: totalActive, windowCount: busyWindowCount),
            targetWindow,
            { [weak self] in
                self?.isTerminatingConfirmed = true
                self?.isConfirmingTermination = false
                sender.reply(toApplicationShouldTerminate: true)
            },
            { [weak self] in
                self?.isConfirmingTermination = false
                sender.reply(toApplicationShouldTerminate: false)
            }
        )
        return .terminateLater
    }

    private func resolveTerminationAlertWindow() -> NSWindow? {
        if let lastActiveWindowID,
            let candidate = sessions[lastActiveWindowID]?.window,
            candidate.isVisible, !candidate.isMiniaturized
        {
            return candidate
        }
        if let visible = allWindowSessions.compactMap(\.window).first(where: {
            $0.isVisible && !$0.isMiniaturized
        }) {
            return visible
        }
        return nil
    }

    // MARK: Config & Diagnostics

    func dismissConfigWarnings() {
        guard !configWarnings.isEmpty else { return }
        dismissedWarningsFingerprint = configWarningsFingerprint
    }

    var themesDirectoryURL: URL {
        ConchConfig.themesDirectoryURL(forConfigURL: configURL)
    }

    func openThemesDirectory() {
        let url = themesDirectoryURL
        CustomThemeLoader.ensureThemesDirectoryExists(at: url)
        NSWorkspace.shared.open(url)
    }

    func openConfigAtLine(_ line: Int?) {
        let url = configURL
        if !FileManager.default.fileExists(atPath: url.path) {
            try? config.save(to: url)
        }
        ExternalEditorLauncher.open(
            FileLocation(url: url, line: line, column: nil),
            editor: config.externalEditor
        )
    }

    func buildDiagnosticsSnapshot() -> DiagnosticsSnapshot {
        let info = Bundle.main.infoDictionary
        let appVersion = (info?["CFBundleShortVersionString"] as? String) ?? "unknown"
        let appBuild = (info?["CFBundleVersion"] as? String) ?? "unknown"
        let env = ProcessInfo.processInfo.environment
        let shell = ConchShellIntegration.classify(
            defaultShell: config.normalizedDefaultShell,
            userEnvironment: env
        )
        let shellIntegrationStaged = ConchShellIntegration.isIntegrationAvailable(
            defaultShell: config.normalizedDefaultShell,
            userEnvironment: env
        )
        let fdLimits = ProcessLimits.currentFileDescriptorLimits()

        let currentSessions = allWindowSessions
        let primaryCount = currentSessions.filter(\.isPrimary).count
        let secondaryCount = currentSessions.count - primaryCount
        var workspaceCount = 0
        var tabCount = 0
        var paneCount = 0
        var activeProcesses = 0
        for session in currentSessions {
            workspaceCount += session.appState.workspaces.count
            for workspace in session.appState.workspaces {
                tabCount += workspace.tabs.count
                for tab in workspace.tabs {
                    let panes = tab.allPanes
                    paneCount += panes.count
                    activeProcesses += panes.filter(\.hasActiveProcess).count
                }
            }
        }

        return DiagnosticsSnapshot(
            appVersion: appVersion,
            appBuild: appBuild,
            macOSVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            architecture: DiagnosticsBuilder.currentArchitecture,
            shell: shell,
            shellIntegrationStaged: shellIntegrationStaged,
            theme: config.theme,
            themeName: config.activeThemeName,
            followSystemAppearance: config.followSystemAppearance,
            effectiveTheme: config.resolvedTheme(systemIsDark: isSystemDarkMode),
            effectiveThemeName: resolvedTheme.id,
            customThemesLoaded: customThemes.count,
            fontFamily: config.normalizedFontFamily,
            fontSize: config.fontSize,
            fontLigatures: config.fontLigatures,
            lineHeight: config.lineHeight,
            cursorStyle: config.cursorStyle,
            cursorBlink: config.cursorBlink,
            backgroundOpacity: config.backgroundOpacity,
            backgroundBlur: config.backgroundBlur,
            dockedInputBar: config.dockedInputBar,
            optionAsAlt: config.optionAsAlt,
            copyOnSelect: config.copyOnSelect,
            customKeybindingCount: config.keybindings.overrides.count,
            quickTerminalConfigured: config.quickTerminalHotkey != nil,
            secureKeyboardEntryEnabled: secureKeyboardEntry.isEnabled,
            notificationsEnabled: config.notificationsEnabled,
            notificationThresholdSeconds: config.notificationThresholdSeconds,
            presetCount: config.presets.count,
            configWarnings: configWarnings.map(DiagnosticsConfigWarning.init),
            primaryWindowCount: primaryCount,
            secondaryWindowCount: secondaryCount,
            workspaceCount: workspaceCount,
            tabCount: tabCount,
            paneCount: paneCount,
            activeProcessCount: activeProcesses,
            fileDescriptorSoftLimit: fdLimits.soft,
            fileDescriptorHardLimit: fdLimits.hard
        )
    }

    func buildDiagnosticsReport() -> String {
        DiagnosticsBuilder.format(buildDiagnosticsSnapshot())
    }

    func copyDiagnosticsToPasteboard(focusedAppState: AppState? = nil) {
        let report = buildDiagnosticsReport()
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(report, forType: .string)

        let targetWindowID: UUID?
        if let appState = activeAppState(focused: focusedAppState) {
            targetWindowID = windowID(for: appState)
        } else {
            targetWindowID = lastActiveWindowID ?? sessionOrder.first
        }

        let token = UUID()
        diagnosticsToastWindowID = targetWindowID
        diagnosticsToastToken = token

        diagnosticsToastTask?.cancel()
        diagnosticsToastTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled, let self, self.diagnosticsToastToken == token else { return }
            self.diagnosticsToastWindowID = nil
            self.diagnosticsToastToken = nil
        }
    }

    func updateConfig(_ newConfig: ConchConfig) {
        var sanitized = newConfig
        sanitized.fontSize = ConchConfig.clampedFontSize(newConfig.fontSize)
        sanitized.notificationThresholdSeconds = ConchConfig.clampedNotificationThreshold(
            newConfig.notificationThresholdSeconds
        )
        sanitized.quickTerminalSize = ConchConfig.clampedQuickTerminalSize(
            newConfig.quickTerminalSize
        )
        guard sanitized != config else { return }
        if !configWarnings.isEmpty {
            configWarnings = []
        }
        dismissedWarningsFingerprint = nil
        Self.syncDockedMode(sanitized, url: dockedModeFileURL)
        config = sanitized

        for session in sessions.values {
            session.appState.applySharedConfig(sanitized, customThemes: customThemes)
        }
        quickTerminalController.applyConfig(sanitized, customThemes: customThemes)
        if registerGlobalHotKey {
            globalHotKeyController.update(combo: sanitized.quickTerminalHotkey)
        }

        let url = configURL
        let previous = configSaveTask
        previous?.cancel()
        configSaveTask = Task.detached(priority: .utility) {
            await previous?.value
            guard !Task.isCancelled else { return }
            try? sanitized.save(to: url)
        }
    }

    func adjustFontSize(by delta: Double) {
        let clamped = ConchConfig.clampedFontSize(config.fontSize + delta)
        guard clamped != config.fontSize else { return }
        var updated = config
        updated.fontSize = clamped
        updateConfig(updated)
    }

    func resetFontSize() {
        let fallback = ConchConfig.fallbackFontSize
        guard config.fontSize != fallback else { return }
        var updated = config
        updated.fontSize = fallback
        updateConfig(updated)
    }

    /// Reloads `config.toml` and `~/.config/conch/themes/` from disk, resets warning banner
    /// dismissal so any remaining or new diagnostics visibly resurface, and broadcasts the
    /// updated config and custom themes across all open windows without rewriting `config.toml`.
    func reloadConfigFromDisk() {
        let loadResult = ConchConfig.loadWithDiagnostics(from: configURL)
        dismissedWarningsFingerprint = nil
        applyReloadedConfig(
            loadResult.config,
            warnings: loadResult.warnings,
            customThemes: loadResult.customThemes
        )
    }

    /// Broadcasts a `ConchConfig` (and optionally refreshed custom themes) reloaded externally
    /// from disk across the coordinator and every open window without writing back to `config.toml`.
    func applyReloadedConfig(
        _ reloadedConfig: ConchConfig,
        warnings: [ConfigDiagnostic] = [],
        customThemes reloadedCustomThemes: [CustomTheme]? = nil
    ) {
        if configWarnings != warnings {
            configWarnings = warnings
        }
        if warnings.isEmpty {
            dismissedWarningsFingerprint = nil
        }
        let didCustomThemesChange =
            reloadedCustomThemes.map { $0 != self.customThemes } ?? false
        if let reloadedCustomThemes, didCustomThemesChange {
            self.customThemes = reloadedCustomThemes
        }
        var sanitized = reloadedConfig
        sanitized.fontSize = ConchConfig.clampedFontSize(reloadedConfig.fontSize)
        sanitized.notificationThresholdSeconds = ConchConfig.clampedNotificationThreshold(
            reloadedConfig.notificationThresholdSeconds
        )
        sanitized.quickTerminalSize = ConchConfig.clampedQuickTerminalSize(
            reloadedConfig.quickTerminalSize
        )
        let didConfigChange = sanitized != config
        guard didConfigChange || didCustomThemesChange else { return }
        if didConfigChange {
            Self.syncDockedMode(sanitized, url: dockedModeFileURL)
            config = sanitized
        }

        for session in sessions.values {
            session.appState.applySharedConfig(sanitized, customThemes: self.customThemes)
        }
        quickTerminalController.applyConfig(sanitized, customThemes: self.customThemes)
        if registerGlobalHotKey {
            globalHotKeyController.update(combo: sanitized.quickTerminalHotkey)
        }
    }

    private func propagateSystemAppearance(isDark: Bool) {
        for session in sessions.values {
            session.appState.applySystemAppearance(isDark: isDark)
        }
        quickTerminalController.applySystemAppearance(isDark: isDark)
    }

    /// Writes the shared live mode file before SwiftUI observes the new config so every
    /// running zsh `precmd` already sees the new docked/classic mode.
    private static func syncDockedMode(_ config: ConchConfig, url: URL?) {
        guard let url else { return }
        ConchShellIntegration.syncDockedModeFile(enabled: config.dockedInputBar, url: url)
    }

    // MARK: Split Pane Drag-and-Drop (Zero-Teardown)

    func beginPaneDrag(_ source: PaneDragSource) {
        guard sessions[source.sourceWindowID] != nil else { return }
        activePaneDrag = source
    }

    func endPaneDrag(_ source: PaneDragSource? = nil) {
        if let source {
            if activePaneDrag == source {
                activePaneDrag = nil
            }
        } else {
            activePaneDrag = nil
        }
    }

    /// Moves or swaps a live `TerminalPane` within a tab, across tabs, or across regular windows
    /// (`⌘N`) without tearing down its Ghostty surface or PTY child process.
    /// Rejects Quick Terminal targets and self-drops cleanly.
    @discardableResult
    func movePane(
        _ source: PaneDragSource,
        onto targetPaneID: UUID,
        zone: PaneDropZone,
        in targetTabID: UUID,
        targetWorkspaceID: UUID,
        targetWindowID: UUID
    ) -> Bool {
        guard source.paneID != targetPaneID,
            let sourceSession = sessions[source.sourceWindowID],
            let targetSession = sessions[targetWindowID],
            !(sourceSession.window.map(WindowClassifier.isQuickTerminalWindow) ?? false),
            !(targetSession.window.map(WindowClassifier.isQuickTerminalWindow) ?? false),
            let sourceWorkspace = sourceSession.appState.workspaces.first(where: {
                $0.id == source.sourceWorkspaceID
            }),
            let sourceTab = sourceWorkspace.tabs.first(where: { $0.id == source.sourceTabID }),
            let sourcePane = sourceTab.rootNode.pane(id: source.paneID),
            let targetWorkspace = targetSession.appState.workspaces.first(where: {
                $0.id == targetWorkspaceID
            }),
            let targetTab = targetWorkspace.tabs.first(where: { $0.id == targetTabID }),
            let targetPane = targetTab.rootNode.pane(id: targetPaneID)
        else {
            return false
        }

        // Same tab: pure in-place move or swap.
        if source.sourceWindowID == targetWindowID,
            source.sourceWorkspaceID == targetWorkspaceID,
            source.sourceTabID == targetTabID
        {
            return targetSession.appState.movePaneWithinTab(
                paneID: source.paneID,
                onto: targetPaneID,
                zone: zone,
                in: targetTab,
                workspace: targetWorkspace
            )
        }

        let isCrossWindow = source.sourceWindowID != targetWindowID

        // Cross-tab or cross-window center drop: atomic two-way live pane swap.
        if zone == .center {
            sourceSession.inputBridge.clearActiveOwnerIfNeeded(paneID: sourcePane.id)
            targetSession.inputBridge.clearActiveOwnerIfNeeded(paneID: targetPane.id)

            sourceTab.rootNode = sourceTab.rootNode.replacing(
                paneID: sourcePane.id,
                with: targetPane
            )
            targetTab.rootNode = targetTab.rootNode.replacing(
                paneID: targetPane.id,
                with: sourcePane
            )
            sourceTab.zoomedPaneID = nil
            targetTab.zoomedPaneID = nil

            if sourceTab.focusedPaneID == sourcePane.id {
                sourceTab.focusedPaneID = targetPane.id
            }
            targetTab.focusedPaneID = sourcePane.id

            TerminalSurfaceBootstrapper.applyAppearance(
                config: targetSession.appState.config,
                theme: targetSession.appState.effectiveTheme,
                to: sourcePane
            )
            TerminalSurfaceBootstrapper.applyAppearance(
                config: sourceSession.appState.config,
                theme: sourceSession.appState.effectiveTheme,
                to: targetPane
            )

            sourceSession.appState.closeTerminalSearch()
            targetSession.appState.focusTab(
                workspaceID: targetWorkspaceID,
                tabID: targetTabID,
                paneID: sourcePane.id
            )
            sourceSession.appState.schedulePersistSession()
            targetSession.appState.schedulePersistSession()

            if isCrossWindow {
                activateTargetWindow(targetSession)
            }
            return true
        }

        // Cross-tab or cross-window edge drop: detach from source and split into target.
        guard
            let detachedPane = sourceSession.appState.detachPaneForTransfer(
                paneID: source.paneID,
                from: sourceTab,
                in: sourceWorkspace
            )
        else {
            return false
        }

        sourceSession.inputBridge.clearActiveOwnerIfNeeded(paneID: detachedPane.id)

        targetTab.rootNode = targetTab.rootNode.inserting(
            pane: detachedPane,
            onto: targetPaneID,
            zone: zone
        )
        targetTab.zoomedPaneID = nil
        targetTab.focusedPaneID = detachedPane.id

        TerminalSurfaceBootstrapper.applyAppearance(
            config: targetSession.appState.config,
            theme: targetSession.appState.effectiveTheme,
            to: detachedPane
        )

        targetSession.appState.focusTab(
            workspaceID: targetWorkspaceID,
            tabID: targetTabID,
            paneID: detachedPane.id
        )
        targetSession.appState.schedulePersistSession()

        if isCrossWindow {
            activateTargetWindow(targetSession)
        }
        return true
    }

    /// Extracts a live `TerminalPane` into its own `TerminalTab` in `targetWorkspaceID` without
    /// tearing down its PTY. No-op when `source` is already a single-pane tab in the same workspace
    /// and window (horizontal tab reordering handles that case).
    @discardableResult
    func extractPaneToNewTab(
        _ source: PaneDragSource,
        in targetWorkspaceID: UUID,
        targetWindowID: UUID,
        insertionIndex: Int? = nil
    ) -> Bool {
        guard let sourceSession = sessions[source.sourceWindowID],
            let targetSession = sessions[targetWindowID],
            !(sourceSession.window.map(WindowClassifier.isQuickTerminalWindow) ?? false),
            !(targetSession.window.map(WindowClassifier.isQuickTerminalWindow) ?? false),
            let sourceWorkspace = sourceSession.appState.workspaces.first(where: {
                $0.id == source.sourceWorkspaceID
            }),
            let sourceTab = sourceWorkspace.tabs.first(where: { $0.id == source.sourceTabID }),
            sourceTab.rootNode.pane(id: source.paneID) != nil,
            let targetWorkspace = targetSession.appState.workspaces.first(where: {
                $0.id == targetWorkspaceID
            })
        else {
            return false
        }

        let isSameWorkspaceAndWindow =
            source.sourceWindowID == targetWindowID
            && source.sourceWorkspaceID == targetWorkspaceID
        if !sourceTab.isSplit && isSameWorkspaceAndWindow {
            return false
        }

        guard
            let detachedPane = sourceSession.appState.detachPaneForTransfer(
                paneID: source.paneID,
                from: sourceTab,
                in: sourceWorkspace
            )
        else {
            return false
        }

        sourceSession.inputBridge.clearActiveOwnerIfNeeded(paneID: detachedPane.id)

        let tabName = targetSession.appState.resolvedExtractedTabName(for: detachedPane)
        let iconSymbol = targetSession.appState.config.resolvedTabIconSymbol(forTabName: tabName)
        let extractedTab = TerminalTab(
            id: UUID(),
            name: tabName,
            kind: detachedPane.kind,
            iconSymbol: iconSymbol,
            rootNode: .leaf(detachedPane),
            focusedPaneID: detachedPane.id
        )

        if let insertionIndex {
            let clamped = min(max(insertionIndex, 0), targetWorkspace.tabs.count)
            targetWorkspace.tabs.insert(extractedTab, at: clamped)
        } else {
            targetWorkspace.tabs.append(extractedTab)
        }

        TerminalSurfaceBootstrapper.applyAppearance(
            config: targetSession.appState.config,
            theme: targetSession.appState.effectiveTheme,
            to: detachedPane
        )

        targetSession.appState.focusTab(
            workspaceID: targetWorkspaceID,
            tabID: extractedTab.id,
            paneID: detachedPane.id
        )
        targetSession.appState.schedulePersistSession()

        if source.sourceWindowID != targetWindowID {
            activateTargetWindow(targetSession)
        }
        return true
    }

    private func activateTargetWindow(_ session: WindowSession) {
        lastActiveWindowID = session.id
        if let window = session.window {
            if window.isMiniaturized {
                window.deminiaturize(nil)
            }
            NSApp?.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }
    }

    // MARK: Teardown & Cross-Window Focus

    func handleWindowWillClose(windowID: UUID) {
        guard let session = sessions.removeValue(forKey: windowID) else { return }
        sessionOrder.removeAll { $0 == windowID }
        openWindowCount = sessions.count
        if activePaneDrag?.sourceWindowID == windowID {
            activePaneDrag = nil
        }

        for workspace in session.appState.workspaces {
            for tab in workspace.tabs {
                notificationCoordinator.cancelPendingNotification(
                    for: tab.id,
                    evictCooldown: true
                )
            }
        }

        if session.isPrimary {
            session.appState.persistSessionAndScrollbacksSync()
        }
        session.appState.stopWatchingWorkspaces()

        for workspace in session.appState.workspaces {
            for tab in workspace.tabs {
                for pane in tab.allPanes {
                    pane.releasePlatformView()
                }
            }
        }

        if lastActiveWindowID == windowID {
            lastActiveWindowID = sessionOrder.last
        }
    }

    func handleApplicationWillTerminate() {
        globalHotKeyController.handleApplicationWillTerminate()
        quickTerminalController.handleApplicationWillTerminate()
        secureKeyboardEntry.handleApplicationWillTerminate()
        notificationCoordinator.cancelPendingNotifications()
        let allSessions = sessionOrder.compactMap { sessions[$0] }
        sessions.removeAll()
        sessionOrder.removeAll()
        openWindowCount = 0
        activePaneDrag = nil
        lastActiveWindowID = nil

        for session in allSessions {
            if session.isPrimary {
                session.appState.persistSessionAndScrollbacksSync()
            }
            session.appState.stopWatchingWorkspaces()
            for workspace in session.appState.workspaces {
                for tab in workspace.tabs {
                    for pane in tab.allPanes {
                        pane.releasePlatformView()
                    }
                }
            }
        }
    }

    /// Locates the window session owning `(workspaceID, tabID)`, focuses that workspace, tab,
    /// and optional split pane, activates Conch, and brings that specific `NSWindow` to front.
    @discardableResult
    func focusTabAcrossWindows(
        workspaceID: UUID,
        tabID: UUID,
        paneID: UUID? = nil
    ) -> UUID? {
        for id in sessionOrder {
            guard let session = sessions[id] else { continue }
            let ownsTarget = session.appState.workspaces.contains { workspace in
                workspace.id == workspaceID
                    && workspace.tabs.contains(where: { $0.id == tabID })
            }
            guard ownsTarget else { continue }

            session.appState.focusTab(workspaceID: workspaceID, tabID: tabID, paneID: paneID)
            lastActiveWindowID = id
            if let window = session.window {
                if window.isMiniaturized {
                    window.deminiaturize(nil)
                }
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
            }
            return id
        }
        return nil
    }

    /// Awaits any in-flight asynchronous config write (used by tests).
    func flushConfigPersistence() async {
        await configSaveTask?.value
    }
}
