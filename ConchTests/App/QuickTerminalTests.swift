import AppKit
import Foundation
import Testing

@testable import Conch

@MainActor
struct QuickTerminalTests {
    @Test func panelAndHiddenFramesRespectPositionSizeClampingMinHeightAndMultiDisplayOrigins() {
        // Standard 1512 x 945 visible frame (below menu bar).
        let primaryVisible = CGRect(x: 0, y: 0, width: 1512, height: 945)

        let topDefault = QuickTerminalLayout.panelFrame(
            for: primaryVisible,
            position: .top,
            sizeFraction: 0.40
        )
        #expect(topDefault.minX == 0)
        #expect(topDefault.width == 1512)
        #expect(topDefault.height == 378)
        #expect(topDefault.maxY == primaryVisible.maxY)

        let topHidden = QuickTerminalLayout.hiddenFrame(from: topDefault, position: .top)
        #expect(topHidden.minX == topDefault.minX)
        #expect(topHidden.minY == topDefault.maxY)
        #expect(topHidden.size == topDefault.size)

        let bottom75 = QuickTerminalLayout.panelFrame(
            for: primaryVisible,
            position: .bottom,
            sizeFraction: 0.75
        )
        #expect(bottom75.minX == 0)
        #expect(bottom75.minY == 0)
        #expect(bottom75.width == 1512)
        #expect(bottom75.height == 709)

        let bottomHidden = QuickTerminalLayout.hiddenFrame(from: bottom75, position: .bottom)
        #expect(bottomHidden.minX == bottom75.minX)
        #expect(bottomHidden.maxY == bottom75.minY)
        #expect(bottomHidden.size == bottom75.size)

        // Out-of-range size fractions clamp to 0.25...0.75.
        let clampedHigh = QuickTerminalLayout.panelFrame(
            for: primaryVisible,
            position: .top,
            sizeFraction: 0.99
        )
        #expect(clampedHigh.height == 709)

        // Short display enforces 220pt minimum height.
        let shortDisplay = CGRect(x: 0, y: 0, width: 1280, height: 600)
        let minHeightFrame = QuickTerminalLayout.panelFrame(
            for: shortDisplay,
            position: .top,
            sizeFraction: 0.25
        )
        #expect(minHeightFrame.height == 220)
        #expect(minHeightFrame.maxY == 600)

        // Secondary display with non-zero negative/positive origin.
        let externalDisplay = CGRect(x: -1920, y: 120, width: 1920, height: 1055)
        let externalBottom = QuickTerminalLayout.panelFrame(
            for: externalDisplay,
            position: .bottom,
            sizeFraction: 0.30
        )
        #expect(externalBottom.minX == -1920)
        #expect(externalBottom.minY == 120)
        #expect(externalBottom.width == 1920)
        #expect(externalBottom.height == 317)
        let externalHidden = QuickTerminalLayout.hiddenFrame(
            from: externalBottom,
            position: .bottom
        )
        #expect(externalHidden.minX == -1920)
        #expect(externalHidden.maxY == 120)
    }

    @Test func windowClassifierIdentifiesQuickTerminalDistinctFromSettingsAndRegularWindows() {
        #expect(
            WindowClassifier.isQuickTerminalWindow(
                identifier: WindowClassifier.quickTerminalWindowIdentifier
            ) == true
        )
        #expect(WindowClassifier.isQuickTerminalWindow(identifier: "main") == false)
        #expect(WindowClassifier.isQuickTerminalWindow(identifier: nil) == false)

        let panel = QuickTerminalPanel(contentRect: CGRect(x: 0, y: 0, width: 800, height: 320))
        #expect(WindowClassifier.isQuickTerminalWindow(panel) == true)
        #expect(WindowClassifier.isSettingsWindow(panel) == false)
        #expect(panel.canBecomeKey == true)
        #expect(panel.canBecomeMain == false)
        #expect(panel.isOpaque == false)
        #expect(panel.backgroundColor == .clear)
        #expect(panel.hasShadow == true)
        #expect(panel.level == .floating)
        #expect(panel.collectionBehavior.contains(.canJoinAllSpaces))
        #expect(panel.collectionBehavior.contains(.fullScreenAuxiliary))
        #expect(panel.collectionBehavior.contains(.ignoresCycle))
    }

    @Test func coordinatorSyncsConfigAndThemesIntoQuickTerminalWithoutWritingSQLite() async throws {
        let root = try TestFixtures.makeTempDirectory(prefix: "conch-quick-terminal")
        defer { try? FileManager.default.removeItem(at: root) }

        let dbURL = root.appendingPathComponent("conch.sqlite")
        let configURL = root.appendingPathComponent("config.toml")
        let (defaults, suiteName) = TestFixtures.makeIsolatedUserDefaults(
            prefix: "com.conch.tests.quick-terminal"
        )
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var registeredCombos: [GlobalHotKeyRegistration] = []
        let mockHotKey = GlobalHotKeyController(
            registerHook: { registration, _ in
                registeredCombos.append(registration)
                return (noErr, OpaquePointer(bitPattern: registeredCombos.count))
            },
            unregisterHook: { _ in noErr },
            installHandlerHook: { _ in (noErr, OpaquePointer(bitPattern: 99)) },
            removeHandlerHook: { _ in noErr }
        )

        let coordinator = AppWindowCoordinator(
            userDefaults: defaults,
            configURL: configURL,
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: dbURL,
            startWatchingWorkspaces: false,
            globalHotKeyController: mockHotKey,
            registerGlobalHotKey: true
        )

        // Cold launch: Quick Terminal AppState is lazily nil and hotkey is unbound by default.
        #expect(coordinator.quickTerminalController.appState == nil)
        #expect(coordinator.config.quickTerminalHotkey == nil)
        #expect(registeredCombos.isEmpty)

        // Persist a primary session first so we can verify Quick Terminal never mutates SQLite.
        let primary = coordinator.makeWindowState(windowID: UUID())
        let projectDir = root.appendingPathComponent("project", isDirectory: true)
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
        _ = primary.addWorkspace(url: projectDir)
        await primary.flushPersistence()
        let snapshotBefore = SQLiteSessionStore.loadSnapshotSync(from: dbURL)

        // Lazily initialize Quick Terminal's scratch AppState.
        let quickState = try #require(coordinator.quickTerminalController.ensureAppState())
        #expect(quickState.persistsSession == false)
        #expect(quickState.isSidebarVisible == false)
        #expect(quickState.workspaces.count == 1)
        #expect(
            quickState.workspaces.first?.rootURL.standardizedFileURL
                == FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        )

        // Updating config syncs theme, Quick Terminal knobs, and registers the Carbon hotkey.
        let quickCombo = try #require(KeyCombo.parse("ctrl+`"))
        var updated = coordinator.config
        updated.theme = .tokyoNight
        updated.quickTerminalHotkey = quickCombo
        updated.quickTerminalPosition = .bottom
        updated.quickTerminalSize = 0.55
        updated.quickTerminalAutoHide = false
        coordinator.updateConfig(updated)

        #expect(quickState.config.theme == .tokyoNight)
        #expect(quickState.config.quickTerminalPosition == .bottom)
        #expect(quickState.config.quickTerminalSize == 0.55)
        #expect(quickState.config.quickTerminalAutoHide == false)
        #expect(registeredCombos == [GlobalHotKeyRegistration(keyCode: 50, modifiers: 4096)])

        // Mutating Quick Terminal tabs & flushing must never overwrite conch.sqlite.
        if let ws = quickState.activeWorkspace {
            quickState.addTab(to: ws, name: "Scratch")
        }
        quickState.persistSessionAndScrollbacksSync()
        await quickState.flushPersistence()

        let snapshotAfter = SQLiteSessionStore.loadSnapshotSync(from: dbURL)
        #expect(snapshotAfter == snapshotBefore)

        // Routing: when Quick Terminal panel is keyWindow, activeAppState resolves to quickState.
        let fakePanel = QuickTerminalPanel(contentRect: CGRect(x: 0, y: 0, width: 600, height: 300))
        #expect(
            coordinator.activeAppState(focused: primary, keyWindow: fakePanel) === quickState
        )
    }

    @Test func dragSizeFractionClampsRangeAndMinHeightAcrossPositionsAndDisplays() {
        let standard = CGRect(x: 0, y: 0, width: 1512, height: 1000)

        // Top drawer: height = visibleFrame.maxY - screenY.
        #expect(
            QuickTerminalLayout.sizeFraction(forDragY: 500, in: standard, position: .top) == 0.50
        )
        #expect(
            QuickTerminalLayout.sizeFraction(forDragY: 950, in: standard, position: .top) == 0.25
        )
        #expect(
            QuickTerminalLayout.sizeFraction(forDragY: 50, in: standard, position: .top) == 0.75
        )

        // Bottom drawer on non-zero-origin external display: height = screenY - visibleFrame.minY.
        let external = CGRect(x: -1920, y: 120, width: 1920, height: 1000)
        #expect(
            QuickTerminalLayout.sizeFraction(forDragY: 520, in: external, position: .bottom) == 0.40
        )
        #expect(
            QuickTerminalLayout.sizeFraction(forDragY: 140, in: external, position: .bottom) == 0.25
        )
        #expect(
            QuickTerminalLayout.sizeFraction(forDragY: 1050, in: external, position: .bottom)
                == 0.75
        )

        // Short display: minimum 220pt height overrides 0.25 floor (220 / 600 = 0.366... -> 0.37).
        let shortDisplay = CGRect(x: 0, y: 0, width: 1280, height: 600)
        #expect(
            QuickTerminalLayout.sizeFraction(forDragY: 560, in: shortDisplay, position: .top)
                == 0.37
        )
        #expect(
            QuickTerminalLayout.sizeFraction(forDragY: 40, in: shortDisplay, position: .bottom)
                == 0.37
        )
    }

    @Test func normalHidePreservesSessionWhileClosingOrExitingSoleTabResetsForFreshShell() throws {
        let root = try TestFixtures.makeTempDirectory(prefix: "conch-quick-terminal-lifecycle")
        defer { try? FileManager.default.removeItem(at: root) }

        let (defaults, suiteName) = TestFixtures.makeIsolatedUserDefaults(
            prefix: "com.conch.tests.quick-terminal.lifecycle"
        )
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let coordinator = AppWindowCoordinator(
            userDefaults: defaults,
            configURL: root.appendingPathComponent("config.toml"),
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: root.appendingPathComponent("conch.sqlite"),
            startWatchingWorkspaces: false,
            registerGlobalHotKey: false
        )

        let controller = coordinator.quickTerminalController
        let initialState = try #require(controller.ensureAppState())
        let initialWorkspace = try #require(initialState.activeWorkspace)
        let initialTabID = try #require(initialWorkspace.activeTab?.id)

        // Normal hide never discards the live session or tab ID.
        controller.hide()
        #expect(controller.appState === initialState)
        #expect(controller.appState?.activeWorkspace?.activeTab?.id == initialTabID)

        // Multi-pane split: closing/exiting one pane keeps the tab and session alive.
        initialState.splitFocusedPane(axis: .horizontal)
        let splitTab = try #require(initialWorkspace.activeTab)
        #expect(splitTab.allPanes.count == 2)
        let secondPaneID = splitTab.focusedPaneID
        controller.handleSurfaceClosed(paneID: secondPaneID, tabID: splitTab.id, processAlive: false)
        #expect(controller.appState === initialState)
        #expect(splitTab.allPanes.count == 1)

        // Multi-tab: closing one tab via ⌘W or exit keeps the remaining tab alive.
        let secondTab = initialState.addTab(to: initialWorkspace, name: "Extra")
        #expect(initialWorkspace.tabs.count == 2)
        controller.requestCloseCommandW()
        #expect(controller.appState === initialState)
        #expect(initialWorkspace.tabs.count == 1)
        #expect(initialWorkspace.activeTab?.id == initialTabID)
        _ = secondTab

        // Sole pane of sole tab: ⌘W hides and tears down the scratch session.
        controller.requestCloseCommandW()
        #expect(!controller.isVisible)
        #expect(controller.appState == nil)
        #expect(controller.panel == nil)

        // Next open lazily creates a brand-new scratch session with a new tab UUID.
        let freshState = try #require(controller.ensureAppState())
        let freshTab = try #require(freshState.activeWorkspace?.activeTab)
        #expect(freshState !== initialState)
        #expect(freshTab.id != initialTabID)

        // Natural shell exit on the sole tab also hides and resets the session.
        controller.handleSurfaceClosed(
            paneID: freshTab.focusedPaneID,
            tabID: freshTab.id,
            processAlive: false
        )
        #expect(!controller.isVisible)
        #expect(controller.appState == nil)

        let respawnedState = try #require(controller.ensureAppState())
        let respawnedTabID = try #require(respawnedState.activeWorkspace?.activeTab?.id)
        #expect(respawnedTabID != freshTab.id)
    }
}
