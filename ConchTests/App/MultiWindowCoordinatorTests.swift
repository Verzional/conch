import AppKit
import Foundation
import Testing

@testable import Conch

@MainActor
struct MultiWindowCoordinatorTests {
    private func makeTempDirectory() throws -> URL {
        try TestFixtures.makeTempDirectory(prefix: "conch-multiwindow")
    }

    private func makeIsolatedDefaults() -> UserDefaults {
        TestFixtures.makeIsolatedUserDefaults(prefix: "com.conch.tests.multiwindow").defaults
    }

    @Test func hostShortcutsIncludeNewWindowAndCloseWindowWhilePreservingControlKeys() {
        #expect(
            TerminalHostShortcuts.isHostShortcut(
                charactersIgnoringModifiers: "n", keyCode: 45, modifierFlags: [.command]
            )
        )
        #expect(
            TerminalHostShortcuts.isHostShortcut(
                charactersIgnoringModifiers: "N", keyCode: 45, modifierFlags: [.command, .capsLock]
            )
        )
        #expect(
            TerminalHostShortcuts.isHostShortcut(
                charactersIgnoringModifiers: "w", keyCode: 13, modifierFlags: [.command, .shift]
            )
        )
        #expect(
            TerminalHostShortcuts.isHostShortcut(
                charactersIgnoringModifiers: "W", keyCode: 13, modifierFlags: [.command, .shift]
            )
        )
        #expect(
            !TerminalHostShortcuts.isHostShortcut(
                charactersIgnoringModifiers: "n", keyCode: 45, modifierFlags: [.control]
            )
        )
        #expect(
            !TerminalHostShortcuts.isHostShortcut(
                charactersIgnoringModifiers: "w", keyCode: 13, modifierFlags: [.control]
            )
        )
    }

    @Test func primaryPersistsWhileSecondarySeedsFromActiveWorkspaceAndNeverOverwritesSQLite()
        async throws
    {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let wsAlpha = root.appendingPathComponent("alpha", isDirectory: true)
        let wsBeta = root.appendingPathComponent("beta", isDirectory: true)
        let wsScratch = root.appendingPathComponent("scratch", isDirectory: true)
        try FileManager.default.createDirectory(at: wsAlpha, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: wsBeta, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: wsScratch, withIntermediateDirectories: true)

        let dbURL = root.appendingPathComponent("conch.sqlite")
        let configURL = root.appendingPathComponent("config.toml")
        let defaults = makeIsolatedDefaults()

        let coordinator = AppWindowCoordinator(
            userDefaults: defaults,
            configURL: configURL,
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: dbURL,
            startWatchingWorkspaces: false
        )

        // 1. First window is primary and persists to SQLite.
        let primaryID = UUID()
        let primary = coordinator.makeWindowState(windowID: primaryID)
        #expect(primary.persistsSession == true)
        #expect(coordinator.session(for: primaryID)?.isPrimary == true)

        let homeID = try #require(primary.workspaces.first?.id)
        primary.removeWorkspace(id: homeID)
        let alpha = primary.addWorkspace(url: wsAlpha)
        let beta = primary.addWorkspace(url: wsBeta)
        primary.addTab(to: beta, name: "Logs")
        primary.activeWorkspaceID = beta.id
        await primary.flushPersistence()

        let persistedBeforeSecondary = SQLiteSessionStore.loadSnapshotSync(from: dbURL)
        #expect(
            persistedBeforeSecondary.workspaces.map(\.path) == [
                wsAlpha.standardizedFileURL.path,
                wsBeta.standardizedFileURL.path,
            ])
        #expect(persistedBeforeSecondary.activeWorkspaceID == beta.id)

        // 2. Second window (`⌘N`) is secondary, seeds from focused window's active workspace (`wsBeta`)
        //    with a single Shell tab, and never mutates saved SQLite session data.
        let secondaryID = UUID()
        let secondary = coordinator.makeWindowState(windowID: secondaryID)
        #expect(secondary.persistsSession == false)
        #expect(coordinator.session(for: secondaryID)?.isPrimary == false)
        #expect(secondary.workspaces.count == 1)
        #expect(secondary.workspaces.first?.rootURL.standardizedFileURL == wsBeta.standardizedFileURL)
        #expect(secondary.workspaces.first?.tabs.count == 1)
        #expect(secondary.workspaces.first?.tabs.first?.name == "Shell")
        #expect(secondary.workspaces.first?.id != alpha.id)
        #expect(secondary.workspaces.first?.id != beta.id)

        // Mutate and flush secondary — SQLite must remain untouched.
        let scratchWS = secondary.addWorkspace(url: wsScratch)
        secondary.addTab(to: scratchWS, name: "ScratchTab")
        secondary.persistSessionAndScrollbacksSync()
        await secondary.flushPersistence()

        let persistedAfterSecondary = SQLiteSessionStore.loadSnapshotSync(from: dbURL)
        #expect(persistedAfterSecondary == persistedBeforeSecondary)
    }

    @Test func updateConfigPropagatesLiveToAllOpenWindowsAndPersists() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let coordinator = AppWindowCoordinator(
            userDefaults: makeIsolatedDefaults(),
            configURL: root.appendingPathComponent("config.toml"),
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: root.appendingPathComponent("conch.sqlite"),
            startWatchingWorkspaces: false
        )

        let primary = coordinator.makeWindowState(windowID: UUID())
        let secondary = coordinator.makeWindowState(windowID: UUID())

        var updated = coordinator.config
        updated.theme = .catppuccinMocha
        updated.fontFamily = "JetBrains Mono"
        updated.fontSize = 15
        updated.externalEditor = "zed"
        updated.notificationsEnabled = false
        coordinator.updateConfig(updated)

        #expect(coordinator.config.theme == .catppuccinMocha)
        #expect(primary.config.theme == .catppuccinMocha)
        #expect(secondary.config.theme == .catppuccinMocha)
        #expect(primary.config.fontFamily == "JetBrains Mono")
        #expect(secondary.config.fontFamily == "JetBrains Mono")
        #expect(primary.config.fontSize == 15)
        #expect(secondary.config.fontSize == 15)
        #expect(secondary.config.externalEditor == "zed")
        #expect(primary.config.notificationsEnabled == false)

        await coordinator.flushConfigPersistence()
        let diskLoaded = ConchConfig.load(from: root.appendingPathComponent("config.toml"))
        #expect(diskLoaded.theme == .catppuccinMocha)
        #expect(diskLoaded.fontFamily == "JetBrains Mono")
        #expect(diskLoaded.externalEditor == "zed")
    }

    @Test func windowCloseLifecycleNeverPromotesSecondaryAndRestoresPrimaryAfterAllClosed()
        async throws
    {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let wsSaved = root.appendingPathComponent("saved-project", isDirectory: true)
        let wsScratch = root.appendingPathComponent("scratch-project", isDirectory: true)
        try FileManager.default.createDirectory(at: wsSaved, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: wsScratch, withIntermediateDirectories: true)

        let dbURL = root.appendingPathComponent("conch.sqlite")
        let coordinator = AppWindowCoordinator(
            userDefaults: makeIsolatedDefaults(),
            configURL: root.appendingPathComponent("config.toml"),
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: dbURL,
            startWatchingWorkspaces: false
        )

        let primaryID = UUID()
        let primary = coordinator.makeWindowState(windowID: primaryID)
        if let first = primary.workspaces.first {
            primary.removeWorkspace(id: first.id)
        }
        let savedWS = primary.addWorkspace(url: wsSaved)
        primary.addTab(to: savedWS, name: "Server")
        await primary.flushPersistence()

        let secondaryID = UUID()
        let secondary = coordinator.makeWindowState(windowID: secondaryID)
        secondary.addWorkspace(url: wsScratch)

        // Closing secondary leaves primary intact and active.
        coordinator.handleWindowWillClose(windowID: secondaryID)
        #expect(coordinator.openWindowCount == 1)
        #expect(coordinator.hasPrimaryWindow == true)

        // Open another secondary, then close primary: secondary is NOT promoted and does not wipe SQLite.
        let secondary2ID = UUID()
        let secondary2 = coordinator.makeWindowState(windowID: secondary2ID)
        secondary2.addWorkspace(url: wsScratch)

        coordinator.handleWindowWillClose(windowID: primaryID)
        #expect(coordinator.openWindowCount == 1)
        #expect(coordinator.hasPrimaryWindow == false)
        #expect(secondary2.persistsSession == false)

        // Close last remaining secondary window; reopening now creates a primary window restoring SQLite.
        coordinator.handleWindowWillClose(windowID: secondary2ID)
        #expect(coordinator.openWindowCount == 0)

        let reopenedID = UUID()
        let reopened = coordinator.makeWindowState(windowID: reopenedID)
        #expect(reopened.persistsSession == true)
        #expect(coordinator.session(for: reopenedID)?.isPrimary == true)
        #expect(reopened.workspaces.map(\.rootURL.standardizedFileURL) == [wsSaved.standardizedFileURL])
        #expect(reopened.workspaces.first?.tabs.map(\.name) == ["Shell", "Server"])
    }

    @Test func focusTabAcrossWindowsRoutesToExactOwningWindow() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let wsOne = root.appendingPathComponent("one", isDirectory: true)
        let wsTwo = root.appendingPathComponent("two", isDirectory: true)
        try FileManager.default.createDirectory(at: wsOne, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: wsTwo, withIntermediateDirectories: true)

        let coordinator = AppWindowCoordinator(
            userDefaults: makeIsolatedDefaults(),
            configURL: root.appendingPathComponent("config.toml"),
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: root.appendingPathComponent("conch.sqlite"),
            startWatchingWorkspaces: false
        )

        let primaryID = UUID()
        let primary = coordinator.makeWindowState(windowID: primaryID)
        let pWS = primary.addWorkspace(url: wsOne)
        let pTab1 = try #require(pWS.tabs.first)
        let pTab2 = primary.addTab(to: pWS, name: "Build")
        primary.selectTab(id: pTab1.id, in: pWS)

        let secondaryID = UUID()
        let secondary = coordinator.makeWindowState(windowID: secondaryID)
        let sWS = secondary.addWorkspace(url: wsTwo)
        let sTab1 = try #require(sWS.tabs.first)
        let sTab2 = secondary.addTab(to: sWS, name: "Agent")
        secondary.selectTab(id: sTab1.id, in: sWS)
        secondary.isQuickSwitcherOpen = true

        // Route to secondary window's tab.
        let routedToSecondary = coordinator.focusTabAcrossWindows(
            workspaceID: sWS.id,
            tabID: sTab2.id
        )
        #expect(routedToSecondary == secondaryID)
        #expect(secondary.activeWorkspaceID == sWS.id)
        #expect(secondary.activeWorkspace?.activeTabID == sTab2.id)
        #expect(secondary.isQuickSwitcherOpen == false)
        #expect(coordinator.lastActiveWindowID == secondaryID)

        // Route back to primary window's tab.
        let routedToPrimary = coordinator.focusTabAcrossWindows(
            workspaceID: pWS.id,
            tabID: pTab2.id
        )
        #expect(routedToPrimary == primaryID)
        #expect(primary.activeWorkspaceID == pWS.id)
        #expect(primary.activeWorkspace?.activeTabID == pTab2.id)
        #expect(coordinator.lastActiveWindowID == primaryID)

        // Unknown IDs safely return nil.
        #expect(coordinator.focusTabAcrossWindows(workspaceID: UUID(), tabID: UUID()) == nil)
    }

    @Test func commandWClosePolicyDistinguishesTabsSecondaryAndPrimaryWindows() {
        // Multiple tabs always close the active tab regardless of window role.
        #expect(
            WindowCloseShortcutPolicy.resolveCommandW(
                persistsSession: true,
                workspaceCount: 1,
                activeWorkspaceTabCount: 2
            ) == .closeTab
        )
        #expect(
            WindowCloseShortcutPolicy.resolveCommandW(
                persistsSession: false,
                workspaceCount: 1,
                activeWorkspaceTabCount: 3
            ) == .closeTab
        )

        // Secondary window on its sole workspace's last tab closes the window.
        #expect(
            WindowCloseShortcutPolicy.resolveCommandW(
                persistsSession: false,
                workspaceCount: 1,
                activeWorkspaceTabCount: 1
            ) == .closeWindow
        )

        // Primary window on its last tab stays open.
        #expect(
            WindowCloseShortcutPolicy.resolveCommandW(
                persistsSession: true,
                workspaceCount: 1,
                activeWorkspaceTabCount: 1
            ) == .keepOpen
        )

        // Secondary window with multiple workspaces keeps open when on one workspace's last tab.
        #expect(
            WindowCloseShortcutPolicy.resolveCommandW(
                persistsSession: false,
                workspaceCount: 2,
                activeWorkspaceTabCount: 1
            ) == .keepOpen
        )
    }

    @Test func secondaryWindowNeverMutatesSQLiteOrPendingCommands() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let wsPrimary = root.appendingPathComponent("primary-ws", isDirectory: true)
        let wsScratch = root.appendingPathComponent("scratch-ws", isDirectory: true)
        try FileManager.default.createDirectory(at: wsPrimary, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: wsScratch, withIntermediateDirectories: true)

        let dbURL = root.appendingPathComponent("conch.sqlite")
        let coordinator = AppWindowCoordinator(
            userDefaults: makeIsolatedDefaults(),
            configURL: root.appendingPathComponent("config.toml"),
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: dbURL,
            startWatchingWorkspaces: false
        )

        let primary = coordinator.makeWindowState(windowID: UUID())
        if let first = primary.workspaces.first {
            primary.removeWorkspace(id: first.id)
        }
        let savedWS = primary.addWorkspace(url: wsPrimary)
        await primary.flushPersistence()
        let beforeSnapshot = SQLiteSessionStore.loadSnapshotSync(from: dbURL)

        let secondary = coordinator.makeWindowState(windowID: UUID())
        #expect(secondary.persistsSession == false)
        let scratchWS = secondary.addWorkspace(url: wsScratch)
        let scratchTab = secondary.addTab(to: scratchWS, name: "Scratch")
        secondary.selectTab(id: scratchTab.id, in: scratchWS)
        secondary.persistSessionAndScrollbacksSync()
        await secondary.flushPersistence()

        #expect(coordinator.sessionStore.pendingCommandCount == 0)
        let afterSnapshot = SQLiteSessionStore.loadSnapshotSync(from: dbURL)
        #expect(afterSnapshot == beforeSnapshot)
        #expect(afterSnapshot.workspaces.map(\.id) == [savedWS.id])
    }

    @Test func windowLifecycleObserverCleansUpOnWindowCloseAndReopen() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let coordinator = AppWindowCoordinator(
            userDefaults: makeIsolatedDefaults(),
            configURL: root.appendingPathComponent("config.toml"),
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: root.appendingPathComponent("conch.sqlite"),
            startWatchingWorkspaces: false
        )

        let windowID = UUID()
        _ = coordinator.makeWindowState(windowID: windowID)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        let observer = WindowLifecycleObserver.ObserverView(
            windowID: windowID,
            coordinator: coordinator
        )
        window.contentView?.addSubview(observer)
        observer.syncWindowIfNeeded()

        #expect(coordinator.window(for: windowID) === window)
        #expect(coordinator.openWindowCount == 1)

        // Closing the NSWindow posts NSWindow.willCloseNotification synchronously on main.
        window.close()
        #expect(coordinator.openWindowCount == 0)
        #expect(coordinator.window(for: windowID) == nil)

        // Reopening after all windows closed starts a fresh primary session cleanly.
        let reopenedID = UUID()
        let reopenedState = coordinator.makeWindowState(windowID: reopenedID)
        #expect(reopenedState.persistsSession == true)
        #expect(coordinator.openWindowCount == 1)
    }

    @Test func applyReloadedConfigBroadcastsAcrossWindowsWithoutRewritingDisk() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let configURL = root.appendingPathComponent("config.toml")
        let coordinator = AppWindowCoordinator(
            userDefaults: makeIsolatedDefaults(),
            configURL: configURL,
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: root.appendingPathComponent("conch.sqlite"),
            startWatchingWorkspaces: false
        )

        let primary = coordinator.makeWindowState(windowID: UUID())
        let secondary = coordinator.makeWindowState(windowID: UUID())

        // Simulate an external editor modifying config.toml with custom comments.
        let externalTOML = """
            # User comment that must not be overwritten
            theme = "tokyo-night"
            font_family = "Menlo"
            font_size = 16
            """
        try externalTOML.write(to: configURL, atomically: true, encoding: .utf8)

        let reloaded = ConchConfig.load(from: configURL)
        coordinator.applyReloadedConfig(reloaded)

        #expect(coordinator.config.theme == .tokyoNight)
        #expect(primary.config.theme == .tokyoNight)
        #expect(secondary.config.theme == .tokyoNight)
        #expect(primary.config.fontSize == 16)
        #expect(secondary.config.fontSize == 16)

        await coordinator.flushConfigPersistence()
        let diskContentAfter = try String(contentsOf: configURL, encoding: .utf8)
        #expect(diskContentAfter == externalTOML)
    }

    @Test func focusTabAcrossWindowsIgnoresUnknownTargetWithoutTouchingActiveWindow() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let coordinator = AppWindowCoordinator(
            userDefaults: makeIsolatedDefaults(),
            configURL: root.appendingPathComponent("config.toml"),
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: root.appendingPathComponent("conch.sqlite"),
            startWatchingWorkspaces: false
        )

        let primaryID = UUID()
        let primary = coordinator.makeWindowState(windowID: primaryID)
        let secondaryID = UUID()
        let secondary = coordinator.makeWindowState(windowID: secondaryID)
        coordinator.markWindowActive(secondaryID)

        let initialPrimaryTab = primary.activeWorkspace?.activeTabID
        let initialSecondaryTab = secondary.activeWorkspace?.activeTabID

        let matched = coordinator.focusTabAcrossWindows(workspaceID: UUID(), tabID: UUID())
        #expect(matched == nil)
        #expect(coordinator.lastActiveWindowID == secondaryID)
        #expect(primary.activeWorkspace?.activeTabID == initialPrimaryTab)
        #expect(secondary.activeWorkspace?.activeTabID == initialSecondaryTab)
    }

    @Test func commandWClosePolicyPrioritizesPanesTabsAndScratchWindows() {
        #expect(
            WindowCloseShortcutPolicy.resolveCommandW(
                persistsSession: true,
                workspaceCount: 1,
                activeWorkspaceTabCount: 1,
                activeTabPaneCount: 2
            ) == .closePane
        )
        #expect(
            WindowCloseShortcutPolicy.resolveCommandW(
                persistsSession: false,
                workspaceCount: 1,
                activeWorkspaceTabCount: 2,
                activeTabPaneCount: 1
            ) == .closeTab
        )
        #expect(
            WindowCloseShortcutPolicy.resolveCommandW(
                persistsSession: false,
                workspaceCount: 0,
                activeWorkspaceTabCount: 0,
                activeTabPaneCount: 0
            ) == .closeWindow
        )
        #expect(
            WindowCloseShortcutPolicy.resolveCommandW(
                persistsSession: true,
                workspaceCount: 0,
                activeWorkspaceTabCount: 0,
                activeTabPaneCount: 0
            ) == .keepOpen
        )
    }

    @Test func openExternalFoldersBuffersBeforeFirstWindowAndDeduplicates() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let folderA = root.appendingPathComponent("alpha", isDirectory: true)
        let folderB = root.appendingPathComponent("beta", isDirectory: true)
        let notADir = root.appendingPathComponent("file.txt", isDirectory: false)
        try FileManager.default.createDirectory(at: folderA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folderB, withIntermediateDirectories: true)
        try Data("hello".utf8).write(to: notADir)

        let coordinator = AppWindowCoordinator(
            userDefaults: makeIsolatedDefaults(),
            configURL: root.appendingPathComponent("config.toml"),
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: root.appendingPathComponent("conch.sqlite"),
            startWatchingWorkspaces: false
        )

        // Buffer before any window session exists (ignoring non-directory URLs).
        coordinator.openExternalFolders([folderA, notADir, folderA])
        #expect(coordinator.openWindowCount == 0)

        let primaryID = UUID()
        let primary = coordinator.makeWindowState(windowID: primaryID)
        #expect(primary.workspaces.contains { $0.rootURL.standardizedFileURL == folderA.standardizedFileURL })
        #expect(primary.activeWorkspace?.rootURL.standardizedFileURL == folderA.standardizedFileURL)

        // Opening an already-open folder focuses it without duplicating; opening a new folder adds it.
        let countBefore = primary.workspaces.count
        coordinator.openExternalFolders([folderB, folderA])
        #expect(primary.workspaces.count == countBefore + 1)
        #expect(primary.activeWorkspace?.rootURL.standardizedFileURL == folderA.standardizedFileURL)
    }

    @Test func configWarningsSyncDismissAndReappearOnChangeOrClearOnSave() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let configURL = root.appendingPathComponent("config.toml")
        let coordinator = AppWindowCoordinator(
            userDefaults: makeIsolatedDefaults(),
            configURL: configURL,
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: root.appendingPathComponent("conch.sqlite"),
            startWatchingWorkspaces: false
        )

        #expect(coordinator.configWarnings.isEmpty)
        #expect(coordinator.visibleConfigWarnings.isEmpty)

        let warningA = [
            ConfigDiagnostic(line: 3, message: "Unknown key 'foo'", rawLine: "foo = 1")
        ]
        coordinator.applyReloadedConfig(coordinator.config, warnings: warningA)
        #expect(coordinator.configWarnings == warningA)
        #expect(coordinator.visibleConfigWarnings == warningA)

        // Dismissing hides the current warning fingerprint.
        coordinator.dismissConfigWarnings()
        #expect(coordinator.configWarnings == warningA)
        #expect(coordinator.visibleConfigWarnings.isEmpty)

        // Re-applying identical warnings stays dismissed.
        coordinator.applyReloadedConfig(coordinator.config, warnings: warningA)
        #expect(coordinator.visibleConfigWarnings.isEmpty)

        // A different warning fingerprint automatically re-appears.
        let warningB = [
            ConfigDiagnostic(line: 5, message: "Malformed line", rawLine: "broken")
        ]
        coordinator.applyReloadedConfig(coordinator.config, warnings: warningB)
        #expect(coordinator.visibleConfigWarnings == warningB)

        // Saving a valid config via updateConfig clears warnings and dismissal state.
        var updated = coordinator.config
        updated.fontSize = 14
        coordinator.updateConfig(updated)
        await coordinator.flushConfigPersistence()
        #expect(coordinator.configWarnings.isEmpty)
        #expect(coordinator.visibleConfigWarnings.isEmpty)
        #expect(coordinator.dismissedWarningsFingerprint == nil)
    }

    @Test func liveFontSizeZoomClampsBroadcastsAcrossWindowsAndResetsToFallback() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let configURL = root.appendingPathComponent("config.toml")
        let coordinator = AppWindowCoordinator(
            userDefaults: makeIsolatedDefaults(),
            configURL: configURL,
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: root.appendingPathComponent("conch.sqlite"),
            startWatchingWorkspaces: false
        )

        let primary = coordinator.makeWindowState(windowID: UUID())
        let secondary = coordinator.makeWindowState(windowID: UUID())

        #expect(coordinator.config.fontSize == ConchConfig.fallbackFontSize)
        coordinator.adjustFontSize(by: 1.0)
        #expect(coordinator.config.fontSize == 14.0)
        #expect(primary.config.fontSize == 14.0)
        #expect(secondary.config.fontSize == 14.0)

        // Clamp upper bound (32.0).
        coordinator.adjustFontSize(by: 50.0)
        #expect(coordinator.config.fontSize == ConchConfig.fontSizeRange.upperBound)
        #expect(primary.config.fontSize == ConchConfig.fontSizeRange.upperBound)
        #expect(secondary.config.fontSize == ConchConfig.fontSizeRange.upperBound)

        // Clamp lower bound (9.0).
        coordinator.adjustFontSize(by: -100.0)
        #expect(coordinator.config.fontSize == ConchConfig.fontSizeRange.lowerBound)
        #expect(primary.config.fontSize == ConchConfig.fontSizeRange.lowerBound)
        #expect(secondary.config.fontSize == ConchConfig.fontSizeRange.lowerBound)

        // Reset to fallback (13.0) and verify persistence.
        coordinator.resetFontSize()
        await coordinator.flushConfigPersistence()
        #expect(coordinator.config.fontSize == ConchConfig.fallbackFontSize)
        #expect(primary.config.fontSize == ConchConfig.fallbackFontSize)
        #expect(secondary.config.fontSize == ConchConfig.fallbackFontSize)
        #expect(ConchConfig.load(from: configURL).fontSize == ConchConfig.fallbackFontSize)
    }

    @Test func reloadConfigFromDiskBroadcastsResurfacesDismissedWarningsAndDoesNotRewriteFile()
        async throws
    {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let configURL = root.appendingPathComponent("config.toml")
        let coordinator = AppWindowCoordinator(
            userDefaults: makeIsolatedDefaults(),
            configURL: configURL,
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: root.appendingPathComponent("conch.sqlite"),
            startWatchingWorkspaces: false
        )
        let primary = coordinator.makeWindowState(windowID: UUID())
        let secondary = coordinator.makeWindowState(windowID: UUID())

        // Write an external edit containing a valid change AND a parse warning.
        let editedTOML = """
            # External user comment that reload must never overwrite
            font_size = 16
            theme = "tokyo-night"
            bogus_setting = 123
            """
        try editedTOML.write(to: configURL, atomically: true, encoding: .utf8)

        coordinator.reloadConfigFromDisk()
        #expect(coordinator.config.fontSize == 16)
        #expect(coordinator.config.theme == .tokyoNight)
        #expect(primary.config.fontSize == 16)
        #expect(secondary.config.theme == .tokyoNight)
        #expect(coordinator.visibleConfigWarnings.count == 1)

        // Dismiss warnings, then explicitly reload again: banner must reappear.
        coordinator.dismissConfigWarnings()
        #expect(coordinator.visibleConfigWarnings.isEmpty)

        coordinator.reloadConfigFromDisk()
        #expect(coordinator.dismissedWarningsFingerprint == nil)
        #expect(coordinator.visibleConfigWarnings.count == 1)

        // Verify config.toml was NOT overwritten by reloadConfigFromDisk().
        let onDisk = try String(contentsOf: configURL, encoding: .utf8)
        #expect(onDisk == editedTOML)

        // Fixing the file and reloading clears warnings automatically.
        let cleanTOML = """
            font_size = 15
            theme = "conch-pearl"
            """
        try cleanTOML.write(to: configURL, atomically: true, encoding: .utf8)
        coordinator.reloadConfigFromDisk()
        #expect(coordinator.config.fontSize == 15)
        #expect(coordinator.config.theme == .conchPearl)
        #expect(primary.config.theme == .conchPearl)
        #expect(secondary.config.theme == .conchPearl)
        #expect(coordinator.visibleConfigWarnings.isEmpty)
    }

    @Test func noOpUpdateConfigPreservesConfigWarningsWhileRealEditClearsThem() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let configURL = root.appendingPathComponent("config.toml")
        let coordinator = AppWindowCoordinator(
            userDefaults: makeIsolatedDefaults(),
            configURL: configURL,
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: root.appendingPathComponent("conch.sqlite"),
            startWatchingWorkspaces: false
        )

        let warnings = [
            ConfigDiagnostic(line: 4, message: "Unknown key 'oops'", rawLine: "oops = true")
        ]
        coordinator.applyReloadedConfig(coordinator.config, warnings: warnings)
        #expect(coordinator.configWarnings == warnings)
        #expect(coordinator.visibleConfigWarnings == warnings)

        // No-op commit (e.g. closing Settings without edits or clicking Open) must preserve warnings.
        coordinator.updateConfig(coordinator.config)
        await coordinator.flushConfigPersistence()
        #expect(coordinator.configWarnings == warnings)
        #expect(coordinator.visibleConfigWarnings == warnings)

        // A real edit clears warnings and dismissal state.
        var edited = coordinator.config
        edited.fontSize = coordinator.config.fontSize + 1
        coordinator.updateConfig(edited)
        await coordinator.flushConfigPersistence()
        #expect(coordinator.configWarnings.isEmpty)
        #expect(coordinator.visibleConfigWarnings.isEmpty)
        #expect(coordinator.dismissedWarningsFingerprint == nil)
    }
}
