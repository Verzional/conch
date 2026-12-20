import Foundation
import Testing

@testable import Conch

struct TerminalSearchTests {
    // MARK: - TerminalSearchState

    @Test func counterLabelFormattingAndTransitions() {
        var state = TerminalSearchState()
        #expect(!state.hasQuery)
        #expect(!state.isNoMatch)
        #expect(!state.hasNavigableMatches)
        #expect(state.counterLabel == nil)

        // Setting a query clears previous counts until Ghostty reports back, while keeping
        // navigation arrows enabled whenever totalMatches != 0.
        state.updateQuery("error")
        #expect(state.query == "error")
        #expect(state.hasQuery)
        #expect(state.counterLabel == nil)
        #expect(!state.isNoMatch)
        #expect(state.hasNavigableMatches)

        // Ghostty reports total first, then 0-based selected index.
        state.applyTotal(14)
        #expect(state.counterLabel == "- / 14")
        #expect(state.hasNavigableMatches)
        #expect(!state.isNoMatch)

        state.applySelected(0)
        #expect(state.counterLabel == "1 / 14")

        state.applySelected(2)
        #expect(state.counterLabel == "3 / 14")

        // Clamps out-of-range selected index safely.
        state.applySelected(99)
        #expect(state.counterLabel == "14 / 14")

        // Zero matches shows 0 / 0 and flags no-match state.
        state.applyTotal(0)
        #expect(state.counterLabel == "0 / 0")
        #expect(state.isNoMatch)
        #expect(!state.hasNavigableMatches)
        #expect(state.selectedMatchIndex == nil)

        // Editing the query strips newlines and clears stale counts immediately.
        state.updateQuery("warn\r\ning\n")
        #expect(state.query == "warning")
        #expect(state.totalMatches == nil)
        #expect(state.selectedMatchIndex == nil)
        #expect(state.counterLabel == nil)

        // Clearing query hides counter and ignores late counts.
        state.updateQuery("")
        state.applyTotal(5)
        state.applySelected(1)
        #expect(state.counterLabel == nil)
        #expect(state.totalMatches == nil)
        #expect(state.selectedMatchIndex == nil)
    }

    @Test func resetClearsQueryAndCounts() {
        var state = TerminalSearchState(query: "needle", totalMatches: 4, selectedMatchIndex: 1)
        #expect(state.counterLabel == "2 / 4")

        state.reset()
        #expect(state == TerminalSearchState())
        #expect(state.counterLabel == nil)
    }

    @Test func visualDirectionMapsToGhosttyBottomToTopSearchActions() {
        // Ghostty orders matches newest-to-oldest (bottom-to-top), so Down = previous, Up = next.
        #expect(TerminalSearchDirection.down.ghosttyBindingAction == "navigate_search:previous")
        #expect(TerminalSearchDirection.up.ghosttyBindingAction == "navigate_search:next")
    }

    // MARK: - AppState Search Overlay Coordination

    @MainActor
    private func makeIsolatedAppState() throws -> (
        appState: AppState, root: URL, defaults: UserDefaults, suiteName: String
    ) {
        let root = try TestFixtures.makeTempDirectory(prefix: "conch-search-tests")
        let (defaults, suiteName) = TestFixtures.makeIsolatedUserDefaults(
            prefix: "com.conch.tests.search"
        )

        let appState = AppState(
            userDefaults: defaults,
            configURL: root.appendingPathComponent("config.toml"),
            detectFirstRun: { .none },
            dockedModeFileURL: nil,
            databaseURL: root.appendingPathComponent("conch.sqlite"),
            loadPersistedWorkspaces: false,
            startWatchingWorkspaces: false
        )
        return (appState, root, defaults, suiteName)
    }

    @MainActor
    @Test func searchOverlayIsMutuallyExclusiveWithOtherOverlays() throws {
        let (appState, root, defaults, suiteName) = try makeIsolatedAppState()
        defer {
            try? FileManager.default.removeItem(at: root)
            defaults.removePersistentDomain(forName: suiteName)
        }

        let wsDir = root.appendingPathComponent("repo", isDirectory: true)
        try FileManager.default.createDirectory(at: wsDir, withIntermediateDirectories: true)
        appState.addWorkspace(url: wsDir)

        appState.isQuickSwitcherOpen = true
        appState.openTerminalSearch()
        #expect(appState.isTerminalSearchOpen)
        #expect(!appState.isQuickSwitcherOpen)
        #expect(appState.searchCommandRequest?.action == .open)

        // Opening unstaged popover dismisses search.
        appState.isUnstagedPopoverOpen = true
        #expect(!appState.isTerminalSearchOpen)
        #expect(appState.isUnstagedPopoverOpen)

        // Opening search dismisses unstaged popover.
        appState.openTerminalSearch()
        #expect(appState.isTerminalSearchOpen)
        #expect(!appState.isUnstagedPopoverOpen)

        // Opening quick switcher dismisses search.
        appState.isQuickSwitcherOpen = true
        #expect(!appState.isTerminalSearchOpen)
        #expect(appState.isQuickSwitcherOpen)
    }

    @MainActor
    @Test func searchNavigationCommandsOnlyFireWhileOpen() throws {
        let (appState, root, defaults, suiteName) = try makeIsolatedAppState()
        defer {
            try? FileManager.default.removeItem(at: root)
            defaults.removePersistentDomain(forName: suiteName)
        }

        let wsDir = root.appendingPathComponent("repo", isDirectory: true)
        try FileManager.default.createDirectory(at: wsDir, withIntermediateDirectories: true)
        appState.addWorkspace(url: wsDir)

        // Closed: ⌘G / ⌘⇧G are no-ops.
        appState.findNextInTerminal()
        appState.findPreviousInTerminal()
        #expect(appState.searchCommandRequest == nil)

        appState.openTerminalSearch()
        let openID = try #require(appState.searchCommandRequest?.id)
        #expect(appState.searchCommandRequest?.action == .open)

        // Re-pressing ⌘F while open emits a fresh `.open` request to re-focus & select text.
        appState.openTerminalSearch()
        #expect(appState.searchCommandRequest?.action == .open)
        #expect(appState.searchCommandRequest?.id != openID)

        appState.findNextInTerminal()
        #expect(appState.searchCommandRequest?.action == .next)

        appState.findPreviousInTerminal()
        #expect(appState.searchCommandRequest?.action == .previous)

        appState.closeTerminalSearch()
        #expect(!appState.isTerminalSearchOpen)
        let lastID = appState.searchCommandRequest?.id
        appState.findNextInTerminal()
        #expect(appState.searchCommandRequest?.id == lastID)
    }

    @MainActor
    @Test func searchDismissesOnWorkspaceAndTabSwitch() throws {
        let (appState, root, defaults, suiteName) = try makeIsolatedAppState()
        defer {
            try? FileManager.default.removeItem(at: root)
            defaults.removePersistentDomain(forName: suiteName)
        }

        let ws1Dir = root.appendingPathComponent("repo-a", isDirectory: true)
        let ws2Dir = root.appendingPathComponent("repo-b", isDirectory: true)
        try FileManager.default.createDirectory(at: ws1Dir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: ws2Dir, withIntermediateDirectories: true)

        let ws1 = appState.addWorkspace(url: ws1Dir)
        let ws2 = appState.addWorkspace(url: ws2Dir)
        appState.activeWorkspaceID = ws1.id
        let tab2 = appState.addTab(to: ws1)
        let tab1 = try #require(ws1.tabs.first)

        // Switching tabs dismisses search.
        appState.openTerminalSearch()
        #expect(appState.isTerminalSearchOpen)
        appState.selectTab(id: tab1.id, in: ws1)
        #expect(!appState.isTerminalSearchOpen)

        // Cycling tabs via offset dismisses search.
        appState.openTerminalSearch()
        #expect(appState.isTerminalSearchOpen)
        appState.selectTabInActiveWorkspace(offset: 1)
        #expect(!appState.isTerminalSearchOpen)
        #expect(ws1.activeTabID == tab2.id)

        // Adding a tab dismisses search.
        appState.openTerminalSearch()
        let tab3 = appState.addTab(to: ws1)
        #expect(!appState.isTerminalSearchOpen)
        #expect(ws1.activeTabID == tab3.id)

        // Closing active tab dismisses search.
        appState.openTerminalSearch()
        appState.closeTab(id: tab3.id, in: ws1)
        #expect(!appState.isTerminalSearchOpen)

        // Switching workspaces dismisses search.
        appState.openTerminalSearch()
        #expect(appState.isTerminalSearchOpen)
        appState.activeWorkspaceID = ws2.id
        #expect(!appState.isTerminalSearchOpen)
    }
}
