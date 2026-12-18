import AppKit
import Foundation
import Observation
import SwiftUI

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
        weak var window: NSWindow?

        init(id: UUID, appState: AppState, isPrimary: Bool, window: NSWindow? = nil) {
            self.id = id
            self.appState = appState
            self.isPrimary = isPrimary
            self.window = window
        }
    }

    var config: ConchConfig
    var configWarnings: [ConfigDiagnostic]

    @ObservationIgnored let sessionStore: SQLiteSessionStore
    @ObservationIgnored let notificationCoordinator: NotificationCoordinator
    @ObservationIgnored private let userDefaults: UserDefaults
    @ObservationIgnored private let configURL: URL
    @ObservationIgnored private let dockedModeFileURL: URL?
    @ObservationIgnored private let startWatchingWorkspaces: Bool
    @ObservationIgnored private var configSaveTask: Task<Void, Never>?
    @ObservationIgnored private var sessions: [UUID: WindowSession] = [:]
    @ObservationIgnored private var sessionOrder: [UUID] = []
    @ObservationIgnored private(set) var lastActiveWindowID: UUID?
    @ObservationIgnored private var pendingExternalFolderURLs: [URL] = []

    var openWindowCount: Int {
        sessions.count
    }

    var hasPrimaryWindow: Bool {
        sessions.values.contains(where: \.isPrimary)
    }

    var allWindowSessions: [WindowSession] {
        sessionOrder.compactMap { sessions[$0] }
    }

    init(
        userDefaults: UserDefaults = .standard,
        configURL: URL = ConchConfig.defaultURL,
        detectFirstRun: () -> FirstRunDefaults = { FirstRunDefaults.detect() },
        dockedModeFileURL: URL? = ConchShellIntegration.defaultDockedModeFileURL(),
        databaseURL: URL = SQLiteSessionStore.defaultDatabaseURL,
        startWatchingWorkspaces: Bool = true,
        notificationCoordinator: NotificationCoordinator = NotificationCoordinator()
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
        self.configWarnings = loadResult.warnings
        self.startWatchingWorkspaces = startWatchingWorkspaces
        self.notificationCoordinator = notificationCoordinator

        self.notificationCoordinator.onSelectTab = { [weak self] workspaceID, tabID, paneID in
            _ = self?.focusTabAcrossWindows(
                workspaceID: workspaceID, tabID: tabID, paneID: paneID
            )
        }
    }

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
            initialConfig: config,
            initialWorkspaceURL: seedURL,
            onConfigChange: { [weak self] updated in
                self?.updateConfig(updated)
            },
            onExternalConfigReload: { [weak self] reloaded in
                self?.applyReloadedConfig(reloaded)
            },
            onExternalConfigReloadWithDiagnostics: { [weak self] loadResult in
                self?.applyReloadedConfig(loadResult.config, warnings: loadResult.warnings)
            }
        )

        let session = WindowSession(id: windowID, appState: appState, isPrimary: isPrimary)
        sessions[windowID] = session
        sessionOrder.append(windowID)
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

    func attachWindow(_ window: NSWindow, for windowID: UUID) {
        guard let session = sessions[windowID] else { return }
        session.window = window
        if window.isKeyWindow || window.isMainWindow || lastActiveWindowID == nil {
            lastActiveWindowID = windowID
        }
    }

    func markWindowActive(_ windowID: UUID) {
        guard sessions[windowID] != nil else { return }
        lastActiveWindowID = windowID
    }

    func activeAppState(focused: AppState?, keyWindow: NSWindow? = NSApp?.keyWindow) -> AppState? {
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

    func openExternalFolders(_ urls: [URL], in windowID: UUID? = nil) {
        var validDirectories: [URL] = []
        var seenPaths: Set<String> = []

        for rawURL in urls where rawURL.isFileURL {
            let standardized = rawURL.standardizedFileURL
            var isDirectory: ObjCBool = false
            guard
                FileManager.default.fileExists(atPath: standardized.path, isDirectory: &isDirectory),
                isDirectory.boolValue
            else {
                continue
            }
            if seenPaths.insert(standardized.path).inserted {
                validDirectories.append(standardized)
            }
        }

        guard !validDirectories.isEmpty else { return }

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
            return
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
    }

    func hasAnyActiveProcess() -> Bool {
        allWindowSessions.contains { session in
            session.appState.workspaces.contains { workspace in
                workspace.tabs.contains(where: \.hasActiveProcess)
            }
        }
    }

    func updateConfig(_ newConfig: ConchConfig) {
        var sanitized = newConfig
        sanitized.fontSize = ConchConfig.clampedFontSize(newConfig.fontSize)
        sanitized.notificationThresholdSeconds = ConchConfig.clampedNotificationThreshold(
            newConfig.notificationThresholdSeconds
        )
        if !configWarnings.isEmpty {
            configWarnings = []
        }
        guard sanitized != config else { return }
        Self.syncDockedMode(sanitized, url: dockedModeFileURL)
        config = sanitized

        for session in sessions.values {
            session.appState.applySharedConfig(sanitized)
        }

        let url = configURL
        let previous = configSaveTask
        configSaveTask = Task.detached(priority: .utility) {
            await previous?.value
            try? sanitized.save(to: url)
        }
    }

    /// Broadcasts a `ConchConfig` reloaded externally from disk across the coordinator and
    /// every open window without writing back to `config.toml`.
    func applyReloadedConfig(
        _ reloadedConfig: ConchConfig,
        warnings: [ConfigDiagnostic] = []
    ) {
        if configWarnings != warnings {
            configWarnings = warnings
        }
        var sanitized = reloadedConfig
        sanitized.fontSize = ConchConfig.clampedFontSize(reloadedConfig.fontSize)
        sanitized.notificationThresholdSeconds = ConchConfig.clampedNotificationThreshold(
            reloadedConfig.notificationThresholdSeconds
        )
        guard sanitized != config else { return }
        Self.syncDockedMode(sanitized, url: dockedModeFileURL)
        config = sanitized

        for session in sessions.values {
            session.appState.applySharedConfig(sanitized)
        }
    }

    /// Writes the shared live mode file before SwiftUI observes the new config so every
    /// running zsh `precmd` already sees the new docked/classic mode.
    private static func syncDockedMode(_ config: ConchConfig, url: URL?) {
        guard let url else { return }
        ConchShellIntegration.syncDockedModeFile(enabled: config.dockedInputBar, url: url)
    }

    func handleWindowWillClose(windowID: UUID) {
        guard let session = sessions.removeValue(forKey: windowID) else { return }
        sessionOrder.removeAll { $0 == windowID }

        if session.isPrimary {
            session.appState.persistSessionAndScrollbacksSync()
        }
        session.appState.stopWatchingWorkspaces()

        if lastActiveWindowID == windowID {
            lastActiveWindowID = sessionOrder.last
        }
    }

    func handleApplicationWillTerminate() {
        let allSessions = sessionOrder.compactMap { sessions[$0] }
        sessions.removeAll()
        sessionOrder.removeAll()
        lastActiveWindowID = nil

        for session in allSessions {
            if session.isPrimary {
                session.appState.persistSessionAndScrollbacksSync()
            }
            session.appState.stopWatchingWorkspaces()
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

/// Bridges `NSWindow` attachment, key/main activation, and close notifications back to
/// `AppWindowCoordinator` for a specific SwiftUI `WindowGroup` instance.
@MainActor
struct WindowLifecycleObserver: NSViewRepresentable {
    let windowID: UUID
    let coordinator: AppWindowCoordinator

    func makeNSView(context: Context) -> ObserverView {
        ObserverView(windowID: windowID, coordinator: coordinator)
    }

    func updateNSView(_ nsView: ObserverView, context: Context) {
        nsView.windowID = windowID
        nsView.coordinator = coordinator
        nsView.syncWindowIfNeeded()
    }

    @MainActor
    final class ObserverView: NSView {
        var windowID: UUID
        weak var coordinator: AppWindowCoordinator?

        private weak var observedWindow: NSWindow?
        private nonisolated(unsafe) var notificationTokens: [NSObjectProtocol] = []

        init(windowID: UUID, coordinator: AppWindowCoordinator) {
            self.windowID = windowID
            self.coordinator = coordinator
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError()
        }

        deinit {
            let center = NotificationCenter.default
            for token in notificationTokens {
                center.removeObserver(token)
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            syncWindowIfNeeded()
        }

        func syncWindowIfNeeded() {
            guard observedWindow !== window else { return }
            clearObservers()
            observedWindow = window

            guard let window else { return }
            coordinator?.attachWindow(window, for: windowID)

            let center = NotificationCenter.default
            let becomeKeyToken = center.addObserver(
                forName: NSWindow.didBecomeKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.coordinator?.markWindowActive(self.windowID)
                }
            }
            let becomeMainToken = center.addObserver(
                forName: NSWindow.didBecomeMainNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.coordinator?.markWindowActive(self.windowID)
                }
            }
            let willCloseToken = center.addObserver(
                forName: NSWindow.willCloseNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.coordinator?.handleWindowWillClose(windowID: self.windowID)
                }
            }

            notificationTokens = [becomeKeyToken, becomeMainToken, willCloseToken]
        }

        private func clearObservers() {
            let center = NotificationCenter.default
            for token in notificationTokens {
                center.removeObserver(token)
            }
            notificationTokens.removeAll()
        }
    }
}
