import CoreGraphics
import Foundation
import Testing

@testable import Conch

@MainActor
struct ClosedSessionHistoryTests {
    @Test func boundedStackRespectsCapacityAndWorkspacePruning() {
        var stack = ClosedSessionStack(capacity: 10)
        #expect(stack.isEmpty)
        #expect(stack.count == 0)

        let wsA = UUID()
        let wsB = UUID()

        for index in 0..<12 {
            let snapshot = ClosedTabSnapshot(
                workspaceID: index.isMultiple(of: 2) ? wsA : wsB,
                insertionIndex: index,
                name: "Tab \(index)",
                kind: .shell,
                iconSymbol: nil,
                splitLayout: .leaf(paneID: UUID(), lastWorkingDirectory: nil),
                focusedPaneID: nil,
                paneWorkingDirectories: [:],
                paneScrollbacks: [:]
            )
            stack.push(.tab(snapshot))
        }

        // Oldest 2 entries (0 and 1) dropped when pushing 12 items into capacity 10.
        #expect(stack.count == 10)
        if case .tab(let top) = stack.pop() {
            #expect(top.name == "Tab 11")
        } else {
            Issue.record("Expected top tab snapshot")
        }

        // Removing wsA prunes all remaining even-indexed entries (2, 4, 6, 8, 10).
        stack.removeAll(forWorkspaceID: wsA)
        #expect(stack.count == 4)
        var remainingNames: [String] = []
        while let entry = stack.pop() {
            if case .tab(let snap) = entry {
                remainingNames.append(snap.name)
            }
        }
        #expect(remainingNames == ["Tab 9", "Tab 7", "Tab 5", "Tab 3"])
        #expect(stack.isEmpty)
    }

    @Test func parentSplitInfoAndPlaceNewFirstRestoreLeftRightTopBottomAtExactRatio() throws {
        let paneA = TerminalPane()
        let paneB = TerminalPane()
        let paneC = TerminalPane()

        // Horizontal: A (0.32) | B (0.68)
        let horizontal = TerminalSplitNode.leaf(paneA).splitting(
            paneID: paneA.id, axis: .horizontal, newPane: paneB, ratio: 0.32
        )

        let infoA = try #require(horizontal.parentSplitInfo(for: paneA.id))
        #expect(
            infoA
                == ParentSplitInfo(
                    siblingPaneID: paneB.id, axis: .horizontal, ratio: 0.32, isFirstChild: true
                )
        )

        let infoB = try #require(horizontal.parentSplitInfo(for: paneB.id))
        #expect(
            infoB
                == ParentSplitInfo(
                    siblingPaneID: paneA.id, axis: .horizontal, ratio: 0.32, isFirstChild: false
                )
        )

        // Removing left pane A leaves B; restoring with placeNewFirst: true puts A2 on the left at 0.32.
        let collapsed = try #require(horizontal.removing(paneID: paneA.id))
        let restoredA = TerminalPane()
        let rebuiltLeft = collapsed.splitting(
            paneID: infoA.siblingPaneID,
            axis: infoA.axis,
            newPane: restoredA,
            ratio: infoA.ratio,
            placeNewFirst: infoA.isFirstChild
        )
        #expect(rebuiltLeft.allPanes.map(\.id) == [restoredA.id, paneB.id])
        if case .split(_, let axis, let ratio, let first, let second) = rebuiltLeft {
            #expect(axis == .horizontal)
            #expect(abs(ratio - 0.32) < 1e-6)
            #expect(first.id == restoredA.id)
            #expect(second.id == paneB.id)
        } else {
            Issue.record("Expected horizontal split node")
        }

        // Nested sibling subtree: A | (B / C) — closing A yields a surviving leaf inside (B / C).
        let nested = horizontal.splitting(
            paneID: paneB.id, axis: .vertical, newPane: paneC, ratio: 0.6
        )
        let nestedInfoA = try #require(nested.parentSplitInfo(for: paneA.id))
        #expect(nestedInfoA.siblingPaneID == paneB.id)
        #expect(nestedInfoA.axis == .horizontal)
        #expect(nestedInfoA.isFirstChild == true)

        let infoC = try #require(nested.parentSplitInfo(for: paneC.id))
        #expect(
            infoC
                == ParentSplitInfo(
                    siblingPaneID: paneB.id, axis: .vertical, ratio: 0.6, isFirstChild: false
                )
        )
    }

    @Test func reopenClosedSplitPaneRestoresSideRatioCWDWithoutRecreatingSibling() throws {
        let tempDir = try TestFixtures.makeTempDirectory(prefix: "conch-undo-pane")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let subDir = tempDir.appendingPathComponent("pkg", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        let (defaults, suiteName) = TestFixtures.makeIsolatedUserDefaults(prefix: "conch.test.undo.pane")
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let appState = AppState(
            userDefaults: defaults,
            configURL: tempDir.appendingPathComponent("config.toml"),
            dockedModeFileURL: nil,
            databaseURL: tempDir.appendingPathComponent("session.sqlite"),
            loadPersistedWorkspaces: false,
            startWatchingWorkspaces: false,
            persistsSession: false,
            initialConfig: .default,
            initialWorkspaceURL: tempDir
        )

        let workspace = try #require(appState.activeWorkspace)
        let tab = try #require(workspace.activeTab)
        let leftPane = tab.focusedPane
        appState.updatePaneWorkingDirectory(subDir, for: leftPane, in: workspace)
        leftPane.restoredScrollback = "older scrollback"
        leftPane.cachedScrollback = "live cached scrollback"
        leftPane.commandHistory = ["git status", "swift test"]

        appState.splitFocusedPane(axis: .horizontal)
        let rightPane = tab.focusedPane
        if case .split(let splitID, _, _, _, _) = tab.rootNode {
            appState.updateSplitRatio(splitID: splitID, ratio: 0.35, in: tab, persist: false)
        }

        // Focus left pane and close it.
        appState.focusPane(id: leftPane.id, in: tab, workspace: workspace)
        #expect(!appState.canReopenClosedItem)
        appState.closeFocusedPane()

        #expect(appState.canReopenClosedItem)
        #expect(!tab.isSplit)
        #expect(tab.allPanes.count == 1)
        #expect(tab.allPanes[0] === rightPane)

        // Undo restores the closed left pane back on the left at 0.35 while keeping `rightPane` intact.
        let didRestore = appState.reopenLastClosedItem()
        #expect(didRestore)
        #expect(!appState.canReopenClosedItem)
        #expect(tab.isSplit)
        #expect(tab.allPanes.count == 2)
        #expect(tab.allPanes[1] === rightPane)

        let restoredLeft = tab.allPanes[0]
        #expect(restoredLeft.id != leftPane.id)
        #expect(tab.focusedPaneID == restoredLeft.id)
        #expect(restoredLeft.lastWorkingDirectory?.standardizedFileURL == subDir.standardizedFileURL)
        #expect(restoredLeft.cachedScrollback == "live cached scrollback")
        #expect(restoredLeft.commandHistory == ["git status", "swift test"])
        #expect(restoredLeft.hasConfiguredSurface)
        if case .split(_, let axis, let ratio, _, _) = tab.rootNode {
            #expect(axis == .horizontal)
            #expect(abs(ratio - 0.35) < 1e-6)
        } else {
            Issue.record("Expected restored horizontal split")
        }
    }

    @Test func reopenClosedMultiPaneTabRestoresAtOriginalIndexWithFreshIDsAndFallback() throws {
        let tempDir = try TestFixtures.makeTempDirectory(prefix: "conch-undo-tab")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let subA = tempDir.appendingPathComponent("a", isDirectory: true)
        let subB = tempDir.appendingPathComponent("b", isDirectory: true)
        try FileManager.default.createDirectory(at: subA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: subB, withIntermediateDirectories: true)

        let (defaults, suiteName) = TestFixtures.makeIsolatedUserDefaults(prefix: "conch.test.undo.tab")
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let appState = AppState(
            userDefaults: defaults,
            configURL: tempDir.appendingPathComponent("config.toml"),
            dockedModeFileURL: nil,
            databaseURL: tempDir.appendingPathComponent("session.sqlite"),
            loadPersistedWorkspaces: false,
            startWatchingWorkspaces: false,
            persistsSession: false,
            initialConfig: .default,
            initialWorkspaceURL: tempDir
        )

        let workspace = try #require(appState.activeWorkspace)
        let tab0 = try #require(workspace.activeTab)
        let tab1 = appState.addTab(to: workspace, name: "Middle")
        let tab2 = appState.addTab(to: workspace, name: "Last")
        appState.selectTab(id: tab1.id, in: workspace)

        let origPaneA = tab1.focusedPane
        appState.updatePaneWorkingDirectory(subA, for: origPaneA, in: workspace)
        origPaneA.cachedScrollback = "pane-a-scrollback"
        origPaneA.commandHistory = ["echo a1", "echo a2"]
        appState.splitFocusedPane(axis: .vertical)
        let origPaneB = tab1.focusedPane
        appState.updatePaneWorkingDirectory(subB, for: origPaneB, in: workspace)
        origPaneB.restoredScrollback = "pane-b-restored"
        origPaneB.commandHistory = ["echo b1"]

        // Close middle tab (index 1).
        appState.closeTab(id: tab1.id, in: workspace)
        #expect(workspace.tabs.map(\.id) == [tab0.id, tab2.id])
        #expect(appState.canReopenClosedItem)

        // Reopen restores at index 1 with fresh UUIDs and intact split + CWDs + history + scrollback.
        #expect(appState.reopenLastClosedItem())
        #expect(workspace.tabs.count == 3)
        let restored = workspace.tabs[1]
        #expect(restored.id != tab1.id)
        #expect(restored.name == "Middle")
        #expect(workspace.activeTabID == restored.id)
        #expect(restored.isSplit)
        #expect(restored.allPanes.count == 2)
        #expect(restored.allPanes[0].id != origPaneA.id)
        #expect(restored.allPanes[1].id != origPaneB.id)
        #expect(restored.allPanes[0].lastWorkingDirectory?.standardizedFileURL == subA.standardizedFileURL)
        #expect(restored.allPanes[1].lastWorkingDirectory?.standardizedFileURL == subB.standardizedFileURL)
        #expect(restored.allPanes[0].cachedScrollback == "pane-a-scrollback")
        #expect(restored.allPanes[0].commandHistory == ["echo a1", "echo a2"])
        #expect(restored.allPanes[1].cachedScrollback == "pane-b-restored")
        #expect(restored.allPanes[1].commandHistory == ["echo b1"])
        #expect(restored.focusedPaneID == restored.allPanes[1].id)
        #expect(restored.allPanes.allSatisfy { $0.hasConfiguredSurface })

        // Close a split pane inside `restored`, then close `restored` itself, then reopen twice:
        // First reopen restores the tab; second reopen falls back to opening the earlier closed pane as a new tab.
        appState.closeFocusedPane()
        appState.closeTab(id: restored.id, in: workspace)
        #expect(workspace.tabs.count == 2)

        #expect(appState.reopenLastClosedItem())
        #expect(workspace.tabs.count == 3)
        #expect(appState.reopenLastClosedItem())
        #expect(workspace.tabs.count == 4)
        #expect(!appState.canReopenClosedItem)

        // Removing workspace prunes its undo history cleanly.
        appState.closeTab(id: workspace.tabs[3].id, in: workspace)
        #expect(appState.canReopenClosedItem)
        appState.removeWorkspace(id: workspace.id)
        #expect(!appState.canReopenClosedItem)
        #expect(!appState.reopenLastClosedItem())
    }

    @Test func backgroundScrollbackPatchingUpdatesQueuedEntriesAndIsNoOpAfterPopOrPrune() {
        var stack = ClosedSessionStack(capacity: 10)
        let wsID = UUID()
        let paneEntryID = UUID()
        let tabEntryID = UUID()
        let tabPaneID = UUID()

        stack.push(
            .pane(
                ClosedPaneSnapshot(
                    id: paneEntryID,
                    workspaceID: wsID,
                    tabID: UUID(),
                    siblingPaneID: UUID(),
                    axis: .horizontal,
                    ratio: 0.5,
                    wasFirstChild: false,
                    kind: .shell,
                    workingDirectory: nil,
                    initialCommand: nil,
                    restoredScrollback: "stale",
                    commandHistory: ["ls"]
                )
            )
        )
        stack.push(
            .tab(
                ClosedTabSnapshot(
                    id: tabEntryID,
                    workspaceID: wsID,
                    insertionIndex: 0,
                    name: "Shell",
                    kind: .shell,
                    iconSymbol: nil,
                    splitLayout: .leaf(paneID: tabPaneID, lastWorkingDirectory: nil),
                    focusedPaneID: tabPaneID,
                    paneWorkingDirectories: [:],
                    paneScrollbacks: [:],
                    paneCommandHistories: [tabPaneID: ["pwd"]]
                )
            )
        )

        let didPatchPane = stack.updatePaneScrollback("fresh-pane-output", forEntryID: paneEntryID)
        #expect(didPatchPane)
        let didPatchTab = stack.updateTabPaneScrollback(
            "fresh-tab-output",
            paneID: tabPaneID,
            forEntryID: tabEntryID
        )
        #expect(didPatchTab)

        // Popping tab entry returns patched scrollback; patching it afterwards is a safe no-op.
        if case .tab(let poppedTab) = stack.pop() {
            #expect(poppedTab.paneScrollbacks[tabPaneID] == "fresh-tab-output")
            #expect(poppedTab.paneCommandHistories[tabPaneID] == ["pwd"])
        } else {
            Issue.record("Expected popped tab snapshot")
        }
        let didPatchPoppedTab = stack.updateTabPaneScrollback(
            "late-update",
            paneID: tabPaneID,
            forEntryID: tabEntryID
        )
        #expect(!didPatchPoppedTab)

        // Pruning workspace removes remaining pane entry; patching it afterwards is a safe no-op.
        stack.removeAll(forWorkspaceID: wsID)
        #expect(stack.isEmpty)
        let didPatchPrunedPane = stack.updatePaneScrollback("late-pane-update", forEntryID: paneEntryID)
        #expect(!didPatchPrunedPane)
    }

    @Test func closeDirtyTabCapturesLiveScrollbackOffMainAndRestoresOnReopen() async throws {
        let tempDir = try TestFixtures.makeTempDirectory(prefix: "conch-undo-async")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let (defaults, suiteName) = TestFixtures.makeIsolatedUserDefaults(prefix: "conch.test.undo.async")
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let appState = AppState(
            userDefaults: defaults,
            configURL: tempDir.appendingPathComponent("config.toml"),
            dockedModeFileURL: nil,
            databaseURL: tempDir.appendingPathComponent("session.sqlite"),
            loadPersistedWorkspaces: false,
            startWatchingWorkspaces: false,
            persistsSession: false,
            initialConfig: .default,
            initialWorkspaceURL: tempDir
        )

        let workspace = try #require(appState.activeWorkspace)
        let closingTab = appState.addTab(to: workspace, name: "Dirty")
        let pane = closingTab.focusedPane
        pane.hasCompletedInitialBoot = true
        pane.hasUserCommandActivity = true
        pane.markScrollbackDirty()
        pane.commandHistory = ["echo hello"]

        let screenDumpURL = tempDir.appendingPathComponent("screen-dump.txt")
        try "hello from live screen\n".write(to: screenDumpURL, atomically: true, encoding: .utf8)
        pane.captureScrollbackFilesForUndo = {
            .files(ScrollbackFilePaths(scrollbackPath: nil, screenPath: screenDumpURL.path))
        }

        appState.closeTab(id: closingTab.id, in: workspace)

        // Wait for the detached background reader to sanitize and delete the temp file.
        let deadline = ContinuousClock.now + .seconds(2)
        while FileManager.default.fileExists(atPath: screenDumpURL.path),
            ContinuousClock.now < deadline
        {
            try await Task.sleep(for: .milliseconds(10))
        }
        // Yield briefly so the MainActor patch after file deletion completes.
        try await Task.sleep(for: .milliseconds(50))

        #expect(!FileManager.default.fileExists(atPath: screenDumpURL.path))
        #expect(appState.reopenLastClosedItem())
        let restored = try #require(workspace.activeTab)
        #expect(restored.focusedPane.cachedScrollback?.contains("hello from live screen") == true)
        #expect(restored.focusedPane.commandHistory == ["echo hello"])
    }
}
